//
//  Queue.swift
//  Moover
//
//  Created by Damiano Galassi on 27/01/2019.
//

import Foundation
import IOKit

final class Queue {

    static let Working = NSNotification.Name(rawValue: "QueueWorkingNotification")
    static let Completed = NSNotification.Name(rawValue: "QueueCompletedNotification")
    static let Failed = NSNotification.Name(rawValue: "QueueFailedNotification")
    static let Cancelled = NSNotification.Name(rawValue: "QueueCancelledNotification")

    private let workQueue: DispatchQueue
    private let arrayQueue: DispatchQueue

    private var sleepAssertion: IOPMAssertionID = IOPMAssertionID(0)
    private var sleepAssertionSuccess: IOReturn = kIOReturnInvalid

    private var items: [QueueItem]

    private var cancelled: Bool
    private var currentItem: QueueItem?

    private let url: URL

    private let logger = Logger.shared

    var overwriteConfirmationHandler: ((URL, URL) -> Bool)?
    var metadataConfirmationHandler: ((URL, String) -> Bool)?
    var homeVideoConfirmationHandler: ((URL) -> Bool)?
    private var skippedItems: Set<ObjectIdentifier> = []

    struct RunSummary {
        var completed: UInt = 0
        var failed: UInt = 0
        var skipped: UInt = 0
        var cancelled: UInt = 0
        var stopped = false
        var handoffFailures = 0

        var scriptResult: String {
            "Completed: \(completed); Failed: \(failed); Skipped: \(skipped); Cancelled: \(cancelled); Stopped: \(stopped ? "yes" : "no"); TV handoff failures: \(handoffFailures)"
        }
    }

    private var unattendedInternal = false
    var isUnattended: Bool { arrayQueue.sync { unattendedInternal } }

    private var runIDInternal: UUID?
    var runID: UUID? { arrayQueue.sync { runIDInternal } }

    enum Status {
        case unknown
        case working
        case completed
    }

    init(url queueURL: URL) {
        url = queueURL
        statusInternal = .unknown
        cancelled = false

        workQueue = DispatchQueue(label: "org.moover.WorkQueue")
        arrayQueue = DispatchQueue(label: "org.moover.SaveQueue")

        do {
            let data = try Data(contentsOf: url)
            let unarchiver = try NSKeyedUnarchiver(forReadingFrom: data)
            if let decodedItems = try unarchiver.decodeTopLevelObject(of: [NSArray.classForCoder(), NSMutableArray.classForCoder(), QueueItem.classForCoder()], forKey: NSKeyedArchiveRootObjectKey) as? [QueueItem] {
                items = decodedItems
            } else {
                items = []
            }
            unarchiver.finishDecoding()
        } catch {
            self.logger.writeError(toLog: error)
            items = []
        }

        // Queue activity is not restored across launches. Reset transient and
        // previous failure states so the status column starts at Idle.
        items.filter { $0.status != .completed }.forEach { $0.status = .ready }
    }

    func saveToDisk() throws {
        try arrayQueue.sync {
            let archiver = NSKeyedArchiver(requiringSecureCoding: true)
            archiver.encode(items, forKey: NSKeyedArchiveRootObjectKey)
            archiver.finishEncoding()

            try archiver.encodedData.write(to: url, options: [.atomic])
        }
    }

    private enum ProcessResult {
        case completed
        case failed
        case cancelled
        case skipped
    }

    private func process(_ item: QueueItem) -> ProcessResult {
        return autoreleasepool { () -> ProcessResult in
            self.arrayQueue.sync {
                self.currentItem = item
            }

            item.status = .working
            item.delegate = self
            item.unattendedProcessing = isUnattended

            defer {
                item.delegate = nil
                item.unattendedProcessing = false
                self.arrayQueue.sync {
                    self.currentItem = nil
                }
            }

            self.handleSBStatusWorking(progress: 0, index: self.index(of: item))
            do {
                try item.process(confirmHomeVideo: { sourceURL in
                    self.confirmHomeVideo(sourceURL: sourceURL)
                }, confirmMetadata: { sourceURL, explanation in
                    self.confirmMetadata(sourceURL: sourceURL, explanation: explanation)
                }, confirmOverwrite: { sourceURL, destinationURL in
                    self.confirmOverwrite(sourceURL: sourceURL, destinationURL: destinationURL)
                })

                var cancelled = false
                self.arrayQueue.sync {
                    cancelled = self.cancelled
                }

                if cancelled {
                    item.status = .cancelled
                    self.handleSBStatusCancelled()
                    return .cancelled
                } else {
                    item.status = .completed
                    self.handleSBStatusWorking(progress: 100, index: self.index(of: item))
                    return .completed
                }
            } catch {
                let shouldSkip: Bool
                if let processError = error as? QueueItem.ProcessError {
                    switch processError {
                    case .processingDeclined: shouldSkip = true
                    case .overwriteDeclined: shouldSkip = isUnattended
                    default: shouldSkip = false
                    }
                } else { shouldSkip = false }
                if shouldSkip {
                    item.status = .ready
                    self.arrayQueue.sync { _ = self.skippedItems.insert(ObjectIdentifier(item)) }
                    self.handleSBStatusWorking(progress: 0, index: self.index(of: item))
                    return .skipped
                }
                self.logger.writeError(toLog: error)
                item.recordFailure(error)
                let overwriteWasDeclined: Bool
                if let processError = error as? QueueItem.ProcessError,
                   case .overwriteDeclined = processError {
                    overwriteWasDeclined = true
                } else {
                    overwriteWasDeclined = false
                }
                if !overwriteWasDeclined {
                    self.handleSBStatusFailed(error: error)
                }

                var cancelled = false
                self.arrayQueue.sync {
                    cancelled = self.cancelled
                }

                if cancelled {
                    self.handleSBStatusCancelled()
                    return .cancelled
                } else {
                    return .failed
                }
            }
        }
    }

    /// Starts the queue.
    func start(unattended: Bool = false) {
        var shouldStart = false
        arrayQueue.sync {
            if self.statusInternal == .working, unattended {
                self.unattendedInternal = true
                self.currentItem?.unattendedProcessing = true
            }
            if self.statusInternal != .working {
                self.unattendedInternal = unattended
                shouldStart = true
                self.statusInternal = .working
                self.cancelled = false
                self.runIDInternal = UUID()
                self.skippedItems.removeAll()
            }
        }
        if shouldStart == false {
            return
        }

        guard let runID else { return }
        workQueue.async {
            self.disableSleep()

            var summary = RunSummary()
            var handoffAttempts = 0
            var handoffFailures: [URL] = []

            while(true) {
                try? self.saveToDisk()

                if let currentItem = self.firstItemInQueue {
                    let result = self.process(currentItem)
                    if currentItem.tvHandoffAttempted { handoffAttempts += 1 }
                    if currentItem.tvHandoffFailed { handoffFailures.append(currentItem.destURL) }
                    if .completed == result {
                        summary.completed += 1
                        self.logger.write(toLog: currentItem.fileURL.lastPathComponent + " completed")
                    } else if .failed == result {
                        summary.failed += 1
                        self.logger.write(toLog: currentItem.fileURL.lastPathComponent + " failed")
                    } else if .skipped == result {
                        summary.skipped += 1
                        self.logger.write(toLog: currentItem.fileURL.lastPathComponent + " skipped")
                    } else if .cancelled == result {
                        summary.cancelled += 1
                        self.logger.write(toLog: currentItem.fileURL.lastPathComponent + " cancelled")
                        // The normal checkpoint is at the top of the next loop,
                        // which cancellation skips. Preserve the retained model.
                        do { try self.saveToDisk() }
                        catch { self.logger.writeError(toLog: error) }
                        break
                    }
                } else {
                    break
                }
            }
            self.enableSleep()
            var unattendedRun = false
            self.arrayQueue.sync {
                unattendedRun = self.unattendedInternal
                summary.stopped = self.cancelled
                self.statusInternal = .completed
            }
            summary.handoffFailures = handoffFailures.count
            self.handleSBStatusCompleted(summary: summary, runID: runID, unattended: unattendedRun, handoffAttempts: handoffAttempts, handoffFailures: handoffFailures)
        }
    }

    /// Stops the queue and abort the current work.
    func stop() {
        arrayQueue.sync {
            currentItem?.cancel()
            cancelled = true
        }
    }

    private var statusInternal: Status

    var status: Status {
        get {
            return arrayQueue.sync { self.statusInternal }
        }
    }

    var automationState: (status: Status, stopped: Bool) {
        arrayQueue.sync { (statusInternal, cancelled) }
    }

    var count: Int {
        get {
            return arrayQueue.sync { items.count }
        }
    }

    var readyCount: Int {
        get {
            return arrayQueue.sync { items.filter { $0.status == .ready }.count }
        }
    }

    private var firstItemInQueue: QueueItem? {
        get {
            return arrayQueue.sync {
                guard !cancelled else { return nil }
                let first = items.first(where: { $0.status == .ready && !$0.lookupPreparationPending && !skippedItems.contains(ObjectIdentifier($0)) })
                first?.status = .working
                return first
            }
        }
    }

    //MARK: Item management

    func append(_ item: QueueItem) {
        arrayQueue.sync {
            items.append(item)
        }
    }

    func item(at index: Int) -> QueueItem {
        return arrayQueue.sync { items[index] }
    }

    func items(at indexes: IndexSet) -> [QueueItem] {
        return arrayQueue.sync { indexes.map { items[$0] } }
    }

    func index(of item: QueueItem) -> Int {
        return arrayQueue.sync { items.firstIndex(of: item) ?? -1 }
    }

    func indexesOfItems(with status: QueueItem.Status) -> IndexSet {
        return arrayQueue.sync { IndexSet(items.enumerated().filter { $0.element.status == status } .map { $0.offset }) }
    }

    func insert(_ item: QueueItem, at index: Int) {
        arrayQueue.sync { items.insert(item, at: index) }
    }

    func remove(at indexes: IndexSet) {
        arrayQueue.sync { items = IndexSet(items.indices).subtracting(indexes).map { items[$0] } }
    }

    func swapAt(_ i: Int, _ j: Int) {
        arrayQueue.sync { items.swapAt(i, j) }
    }

    func remove(_ item: QueueItem) {
        arrayQueue.sync {
            if let index = items.firstIndex(of: item) {
                items.remove(at: index)
            }
        }
    }

    func removeCompletedItems() -> IndexSet {
        return arrayQueue.sync {
            let indexes = IndexSet(items.enumerated().filter { $0.element.status == .completed } .map { $0.offset })
            items = IndexSet(items.indices).subtracting(indexes).map { items[$0] }
            return indexes
        }
    }

    //MARK: Sleep

    private func disableSleep() {
        sleepAssertionSuccess = IOPMAssertionCreateWithName(kIOPMAssertPreventUserIdleSystemSleep as CFString,
                                                            IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                            "Moover" as CFString,
                                                            &sleepAssertion)
    }

    private func enableSleep() {
        if sleepAssertionSuccess == kIOReturnSuccess {
            IOPMAssertionRelease(sleepAssertion)
            sleepAssertionSuccess = kIOReturnInvalid
            sleepAssertion = IOPMAssertionID(0)
        }
    }

    private func confirmMetadata(sourceURL: URL, explanation: String) -> Bool {
        guard !isUnattended else { return false }
        guard let handler = metadataConfirmationHandler else { return false }
        if Thread.isMainThread { return handler(sourceURL, explanation) }
        return DispatchQueue.main.sync { handler(sourceURL, explanation) }
    }

    private func confirmHomeVideo(sourceURL: URL) -> Bool {
        guard !isUnattended else { return false }
        guard let handler = homeVideoConfirmationHandler else { return false }
        if Thread.isMainThread { return handler(sourceURL) }
        return DispatchQueue.main.sync { handler(sourceURL) }
    }

    private func confirmOverwrite(sourceURL: URL, destinationURL: URL) -> Bool {
        guard !isUnattended else { return false }
        guard let handler = overwriteConfirmationHandler else { return false }
        if Thread.isMainThread {
            return handler(sourceURL, destinationURL)
        }
        return DispatchQueue.main.sync {
            handler(sourceURL, destinationURL)
        }
    }

    // MARK: Notifications

    func updateProgress(_ progress: Double) {
        handleSBStatusWorking(progress: progress, index: -1)
    }

    /// Processes SBQueueStatusWorking state information. Current implementation just
    /// sends SBQueueWorkingNotification.
    private func handleSBStatusWorking(progress: Double, index: Int) {
        let itemDescription = currentItem?.localizedWorkingDescription ?? NSLocalizedString("Working", comment: "Queue Working.")
        let info: String
        if let filename = currentItem?.fileURL.lastPathComponent {
            info = String.localizedStringWithFormat(
                NSLocalizedString("%@ — %@.", comment: "Queue working status with current filename."),
                itemDescription,
                filename
            )
        } else {
            info = String.localizedStringWithFormat(NSLocalizedString("%@.", comment: ""), itemDescription)
        }

        NotificationCenter.default.post(name: Queue.Working, object: self, userInfo: ["ProgressString": info, "Progress": progress, "ItemIndex": index])
    }

    /// Processes SBQueueStatusCompleted state information. Current implementation just
    /// sends SBQueueCompletedNotification.
    private func handleSBStatusCompleted(summary: RunSummary, runID: UUID, unattended: Bool, handoffAttempts: Int, handoffFailures: [URL]) {
        NotificationCenter.default.post(name: Queue.Completed, object: self, userInfo: [
            "CompletedCount": summary.completed, "FailedCount": summary.failed,
            "SkippedCount": summary.skipped, "CancelledCount": summary.cancelled,
            "Stopped": summary.stopped, "Unattended": unattended, "RunID": runID, "ScriptResult": summary.scriptResult,
            "TVHandoffAttempts": handoffAttempts, "TVHandoffFailures": handoffFailures
        ])
    }

    /// Processes SBQueueStatusFailed state information. Current implementation just
    /// sends SBQueueFailedNotification.
    private func handleSBStatusFailed(error: Error) {
        NotificationCenter.default.post(name: Queue.Failed, object: self, userInfo: ["Error": error, "Unattended": isUnattended])
    }

    /// Processes SBQueueStatusCancelled state information. Current implementation just
    /// sends SBQueueCancelledNotification.
    private func handleSBStatusCancelled() {
        NotificationCenter.default.post(name: Queue.Cancelled, object: self)
    }

}
