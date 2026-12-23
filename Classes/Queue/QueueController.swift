//
//  QueueController.swift
//  Moover
//
//  Created by Damiano Galassi on 26/01/2019.
//

import Cocoa
import UserNotifications
import MP42Foundation

private final class WeakReference<Value: AnyObject> {
    weak var value: Value?

    init(_ value: Value) {
        self.value = value
    }
}

final class QueueController : NSWindowController, NSWindowDelegate, NSPopoverDelegate, ItemViewDelegate, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate, ExpandedTableViewDelegate, UNUserNotificationCenterDelegate, NSUserInterfaceValidations, ArtworkSelectorControllerDelegate {
    private enum MetadataLookupStatus {
        case waiting
        case parsing
        case usingAppleIntelligence
        case searching
        case complete
        case needsReview
    }

    static let shared = QueueController()

    private let queue: Queue
    private let prefs = QueuePreferences()
    private var outputPreferenceObservations: [NSKeyValueObservation] = []
    private var defaultsChangeObserver: NSObjectProtocol?
    private var itemPopover: NSPopover?
    private let toolbarDelegate = QueueToolbarDelegate()
    private let queueStatusHeaders = [
        "containerColumn": "File", "videoColumn": "Video", "audioColumn": "Audio",
        "detailsReadinessColumn": "Info", "artworkReadinessColumn": "Art",
        "textColumn": "Subs", "chapterLookupStatusColumn": "Chap"
    ]
    private var filenameIdentificationTasks: [ObjectIdentifier: Task<Void, Never>] = [:]
    private var filenameIdentificationGenerations: [ObjectIdentifier: UUID] = [:]
    private var metadataLookupStatuses: [ObjectIdentifier: MetadataLookupStatus] = [:]
    private var metadataLookupGenerations: [ObjectIdentifier: UUID] = [:]
    private var subtitleDownloadItems = Set<ObjectIdentifier>()
    private var subtitleDownloadTasks: [ObjectIdentifier: Task<Void, Never>] = [:]
    private var subtitleRefreshTasks: [ObjectIdentifier: Task<Void, Never>] = [:]
    private var subtitleLookupPanel: SubtitleLookupPanel?
    private var pendingSubtitleSettings: [ObjectIdentifier: QueueSubtitleSettings] = [:]
    private var lastSubtitleSettings: QueueSubtitleSettings?
    private var lastVideoForceHvc1 = Prefs.forceHvc1
    private var subtitleSettingsRefreshScheduled = false
    private var chapterPreparationItems = Set<ObjectIdentifier>()
    private var startRequestedAfterLookups = false
    private var tableReloadDeferredUntilEditingEnds = false
    private var unattendedStartRequested = false
    private var scriptedInsertionInProgress = false
    private var artworkSearchSheet: NSWindow?
    private var artworkSearchItem: QueueItem?
    private var artworkSearchOriginalStatus: QueueItem.Status?
    private var metadataEditorWindow: NSWindow?
    private var metadataEditorItem: QueueItem?
    private var metadataEditorOriginalStatus: QueueItem.Status?
    private var chapterEditorWindow: NSWindow?
    private var chapterEditorItem: QueueItem?
    private var chapterEditorOriginalStatus: QueueItem.Status?
    private var chapterEditorOriginalValues: [(Double, String)] = []
    private var chapterEditorCancelled = false
    private var metadataEditorCancelled = false


    private lazy var docImg: NSImage = {
        // Load a generic movie icon to display in the table view
        let img = {
            if #available(macOS 12, *) {
                return NSWorkspace.shared.icon(for: .quickTimeMovie)
            } else {
                return NSWorkspace.shared.icon(forFileType: "mov")
            }
        }()
        img.size = NSSize(width: 16, height: 16)
        return img
    }()

    @IBOutlet var table: ExpandedTableView!
    @IBOutlet var statusLabel: NSTextField!
    @IBOutlet var progressBar: NSProgressIndicator!

    override var windowNibName: NSNib.Name? {
        return "Queue"
    }

    private init() {
        itemPopover = nil
        if let url = prefs.queueURL {
            queue = Queue(url: url)
        } else {
            fatalError("Invalid queue url")
        }
        super.init(window: nil)
        queue.overwriteConfirmationHandler = { [weak self] sourceURL, destinationURL in
            self?.confirmOverwrite(sourceURL: sourceURL, destinationURL: destinationURL) ?? false
        }
        queue.metadataConfirmationHandler = { [weak self] sourceURL, explanation in
            self?.confirmMetadata(sourceURL: sourceURL, explanation: explanation) ?? false
        }
        queue.homeVideoConfirmationHandler = { [weak self] sourceURL in
            self?.confirmHomeVideo(sourceURL: sourceURL) ?? false
        }
        _ = window
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func windowDidLoad() {
        super.windowDidLoad()

        observeOutputSettings()

        window?.tabbingMode = .disallowed

        if #available(macOS 11, *) {
            window?.toolbarStyle = .unified
        }

        toolbarDelegate.target = self

        let toolbar = NSToolbar(identifier: "MooverQueueToolbar")
        toolbar.delegate = toolbarDelegate
        toolbar.allowsUserCustomization = true
        toolbar.autosavesConfiguration = true
        if #available(macOS 26, *) {
            toolbar.displayMode = .iconOnly
        } else {
            toolbar.displayMode = .iconAndLabel
        }
        self.window?.toolbar = toolbar

        // Put Settings before Add, with a separator so it remains distinct from the Add/Remove pair.
        if let settingsIndex = toolbar.items.firstIndex(where: { $0.itemIdentifier == .queueSettings }) {
            toolbar.removeItem(at: settingsIndex)
        }
        let addIndex = toolbar.items.firstIndex(where: { $0.itemIdentifier == .queueAdd }) ?? 0
        if addIndex > 0, toolbar.items[addIndex - 1].itemIdentifier == .space {
            toolbar.insertItem(withItemIdentifier: .queueSettings, at: addIndex - 1)
        } else {
            toolbar.insertItem(withItemIdentifier: .queueSettings, at: addIndex)
            toolbar.insertItem(withItemIdentifier: .space, at: addIndex + 1)
        }

        // Include Remove beside Add in toolbar configurations saved before it existed.
        if !toolbar.items.contains(where: { $0.itemIdentifier == .queueRemove }),
           let addIndex = toolbar.items.firstIndex(where: { $0.itemIdentifier == .queueAdd }) {
            toolbar.insertItem(withItemIdentifier: .queueRemove, at: addIndex + 1)
        }

        // Keep Start/Stop separate from the Add and Remove group in saved layouts too.
        if let startIndex = toolbar.items.firstIndex(where: { $0.itemIdentifier == .queueStartStop }) {
            toolbar.removeItem(at: startIndex)
        }
        var startIndex = toolbar.items.firstIndex(where: { $0.itemIdentifier == .queueRemove }).map { $0 + 1 } ?? toolbar.items.count
        if toolbar.items.indices.contains(startIndex),
           toolbar.items[startIndex].itemIdentifier != .space,
           toolbar.items[startIndex].itemIdentifier != .flexibleSpace {
            toolbar.insertItem(withItemIdentifier: .space, at: startIndex)
            startIndex += 1
        } else if toolbar.items.indices.contains(startIndex) {
            startIndex += 1
        }
        toolbar.insertItem(withItemIdentifier: .queueStartStop, at: startIndex)

        // Remove the former item settings button from saved toolbar layouts.
        for index in toolbar.items.indices.reversed() where toolbar.items[index].itemIdentifier == .queueItemSettings {
            toolbar.removeItem(at: index)
        }

        table.registerForDraggedTypes([NSPasteboard.PasteboardType.fileURL, .tableViewIndex])
        table.target = self
        table.doubleAction = #selector(handleQueueDoubleClick(_:))
        let headerTooltips = [
            "nameColumn": "Source filename.",
            "containerColumn": "Container format readiness.",
            "videoColumn": "Video format readiness.",
            "audioColumn": "Audio format readiness. Edit audio tracks in the full editor.",
            "textColumn": "Subtitle format and online lookup. Double click for subtitle choices and row settings.",
            "detailsReadinessColumn": "Metadata details readiness. Double click to edit this item's metadata settings.",
            "artworkReadinessColumn": "Artwork readiness. Double click to edit this item's metadata settings.",
            "chapterLookupStatusColumn": "Chapter status. Double click to edit chapters.",
            "formatColumn": "Media type: TV, Movie, or Video.",
            "mediaNameColumn": "TV show or movie name.",
            "yearColumn": "Release year from the filename identification results.",
            "seasonColumn": "Season number. Editable for TV shows.",
            "episodeColumn": "Episode number. Editable for TV shows.",
            "infoColumn": "Show item details and editing options."
        ]
        for column in table.tableColumns {
            column.headerToolTip = headerTooltips[column.identifier.rawValue]
            if let title = queueStatusHeaders[column.identifier.rawValue] {
                column.title = title
            }
        }
        applyQueueStatusColumnWidths()
        progressBar.isHidden = true

        if #available(macOS 11, *) {
            let center = UNUserNotificationCenter.current()
            center.delegate = self
            center.requestAuthorization(options: [.sound, .alert], completionHandler: {_,_ in })
        }

        let main = OperationQueue.main
        let nc = NotificationCenter.default

        nc.addObserver(forName: Queue.Working, object: queue, queue: main) {(note) in
            guard let info = note.userInfo,
                let status = info["ProgressString"] as? String,
                let progress = info["Progress"] as? Double,
                let index = info["ItemIndex"] as? Int
                else { return }

            self.statusLabel.stringValue = status
            self.progressBar.isIndeterminate = false
            self.progressBar.doubleValue = progress

            if index != NSNotFound {
                self.updateUI(indexes: IndexSet(integer: index))
            }
        }

        nc.addObserver(forName: Queue.Completed, object: queue, queue: main) { (note) in
            self.progressBar.isHidden = true
            self.progressBar.stopAnimation(self)
            self.progressBar.doubleValue = 0
            self.progressBar.isIndeterminate = true

            if let toolbar = self.window?.toolbar {
                self.toolbarDelegate.setState(working: false, toolbar: toolbar)
            }
            self.statusLabel.stringValue = NSLocalizedString("Done", comment: "Queue -> Done")

            self.updateUI()

            if self.prefs.showDoneNotification, let info = note.userInfo {
                let title = NSLocalizedString("Queue Done", comment: "")
                let informativeText = {
                    if let failedCount = info["FailedCount"] as? UInt, failedCount > 0,
                       let completedCount = info["CompletedCount"] as? UInt {
                        return "Completed: \(completedCount); Failed: \(failedCount)"
                    }
                    else if let completedCount = info["CompletedCount"] as? UInt {
                        return "Completed: \(completedCount)"
                    } else {
                        return ""
                    }
                }()

                if #available(macOS 11, *) {
                    let notification = UNMutableNotificationContent()
                    notification.title = title
                    notification.body  = informativeText
                    notification.sound = UNNotificationSound.default

                    let request = UNNotificationRequest(identifier: UUID().uuidString,
                                                        content: notification,
                                                        trigger: nil)
                    UNUserNotificationCenter.current().add(request) { _ in }
                } else {
                    let notification = NSUserNotification()
                    notification.title = title
                    notification.informativeText = informativeText
                    notification.soundName = NSUserNotificationDefaultSoundName
                    NSUserNotificationCenter.default.deliver(notification)
                }
            }

            if let runID = note.userInfo?["RunID"] as? UUID,
               let result = note.userInfo?["ScriptResult"] as? String {
                self.finishWaitingScripts(runID: runID, result: result)
            }

            if note.userInfo?["Unattended"] as? Bool != true,
               let failures = note.userInfo?["TVHandoffFailures"] as? [URL], !failures.isEmpty {
                let attempts = note.userInfo?["TVHandoffAttempts"] as? Int ?? failures.count
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = "TV app handoff incomplete"
                alert.informativeText = Self.tvHandoffFailureMessage(failures: failures, attempts: attempts)
                alert.addButton(withTitle: "OK")
                alert.runModal()
            }
        }

        nc.addObserver(forName: Queue.Failed, object: queue, queue: main) { (note) in
            guard let info = note.userInfo,
                let error = info["Error"] as? Error else { return }
            if info["Unattended"] as? Bool != true { self.presentError(error) }
        }

        // Start every restored row with neutral readiness indicators. Active rows
        // will reveal their current analysis after their startup scan completes.
        var clearedChapterLookupStatus = false
        for index in 0..<queue.count {
            let item = queue.item(at: index)
            if item.chapterLookupOutcome == .searching { item.chapterLookupOutcome = .notChecked }
            item.retryUnrecordedChapterLookupIfNeeded()
            if item.hasChapterData {
                item.hasChapterData = false
                clearedChapterLookupStatus = true
            }
            item.beginReadinessIndicatorCheck()
        }
        if clearedChapterLookupStatus {
            try? saveToDisk()
        }
        for index in 0..<queue.count {
            let item = queue.item(at: index)
            if item.status != .completed {
                scheduleFilenameIdentification(for: item, restoreSavedIdentity: true)
            }
        }
        updateUI()
        removeCompletedItems(self)

    }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        if let window {
            // Force AppKit to rebuild NSTableView's cached header geometry after showing.
            let originalFrame = window.frame
            var layoutFrame = originalFrame
            layoutFrame.size.width += 1
            window.setFrame(layoutFrame, display: false, animate: false)
            window.contentView?.layoutSubtreeIfNeeded()
            window.setFrame(originalFrame, display: true, animate: false)
        }
        scheduleQueueStatusColumnWidthUpdate()
    }

    private func applyQueueStatusColumnWidths() {
        let statusWidth = table.tableColumns.compactMap { column -> CGFloat? in
            guard let title = queueStatusHeaders[column.identifier.rawValue] else { return nil }
            let font = column.headerCell.font ?? NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
            return ceil(((title as NSString).size(withAttributes: [.font: font]).width + 12) * 1.0)
        }.max().map { max(34, $0) } ?? 34

        for column in table.tableColumns where queueStatusHeaders[column.identifier.rawValue] != nil {
            column.maxWidth = statusWidth
            column.minWidth = statusWidth
            column.width = statusWidth
        }
        table.tile()
        table.layoutSubtreeIfNeeded()

        if let headerView = table.headerView {
            headerView.layoutSubtreeIfNeeded()
            headerView.setNeedsDisplay(headerView.bounds)
            headerView.displayIfNeeded()
        }
        table.setNeedsDisplay(table.bounds)
        table.displayIfNeeded()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        guard let queueWindow = notification.object as? NSWindow,
              queueWindow === window else { return }
        scheduleQueueStatusColumnWidthUpdate()
    }

    func windowDidResize(_ notification: Notification) {
        guard let queueWindow = notification.object as? NSWindow,
              queueWindow === window else { return }
        scheduleQueueStatusColumnWidthUpdate()
    }

    private func scheduleQueueStatusColumnWidthUpdate() {
        // The saved window frame may trigger another table layout after it becomes key.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.window?.contentView?.layoutSubtreeIfNeeded()
            // Closing or rebuilding the window can disconnect its table outlet
            // before this deferred layout runs.
            guard let table = self.table else { return }
            table.layoutSubtreeIfNeeded()
            self.applyQueueStatusColumnWidths()
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender === metadataEditorWindow {
            // Commit an active field before sampling the editor's changes and
            // archiving the queue item in windowWillClose.
            return sender.makeFirstResponder(nil)
        }
        return true
    }

    func windowWillClose(_ notification: Notification) {
        guard let closedWindow = notification.object as? NSWindow else { return }
        if closedWindow === artworkSearchSheet {
            let item = artworkSearchItem
            let originalStatus = artworkSearchOriginalStatus
            artworkSearchSheet = nil
            artworkSearchItem = nil
            artworkSearchOriginalStatus = nil
            if let item, let originalStatus { item.status = originalStatus }
            let row = item.map { queue.index(of: $0) } ?? -1
            if row >= 0 { updateUI(indexes: IndexSet(integer: row)) }
            return
        }
        if closedWindow === chapterEditorWindow {
            let item = chapterEditorItem
            let originalStatus = chapterEditorOriginalStatus
            let originalValues = chapterEditorOriginalValues
            let cancelled = chapterEditorCancelled
            let editorTrack = chapterEditorWindow?.contentViewController?.children.first as? ChapterViewController
            let editorTrackValue = editorTrack?.track
            let currentValues = editorTrackValue?.chapters.map { (Double($0.timestamp), $0.title) } ?? []
            let chaptersChanged = !originalValues.elementsEqual(currentValues, by: { $0.0 == $1.0 && $0.1 == $1.1 })
            if !cancelled, chaptersChanged, let item, let file = item.mp4File, let editorTrackValue {
                let existingTracks = file.tracks.compactMap { $0 as? MP42ChapterTrack }
                file.removeTracks(existingTracks)
                if !editorTrackValue.chapters.isEmpty { file.addTrack(editorTrackValue) }
                item.chapterNameQuality = ChapterNameQuality.classify(chapters: editorTrackValue.chapters.map {
                    (title: $0.title, timestamp: $0.timestamp)
                })
            }
            chapterEditorWindow = nil
            chapterEditorItem = nil
            chapterEditorOriginalStatus = nil
            chapterEditorOriginalValues = []
            chapterEditorCancelled = false

            DispatchQueue.main.async { [weak self, weak item] in
                guard let self, let item else { return }
                if let originalStatus { item.status = originalStatus }
                if !cancelled && !originalValues.elementsEqual(currentValues, by: { $0.0 == $1.0 && $0.1 == $1.1 }) {
                    item.markChaptersAsManuallyEdited()
                }
                let row = self.queue.index(of: item)
                if row >= 0 { self.updateUI(indexes: IndexSet(integer: row)) }
                try? self.saveToDisk()
            }
            return
        }
        guard closedWindow === metadataEditorWindow else { return }
        let item = metadataEditorItem
        let originalStatus = metadataEditorOriginalStatus
        let cancelled = metadataEditorCancelled
        let metadataController = metadataEditorWindow?.contentViewController?.children.first as? MovieViewController
        let metadataWasChanged = !cancelled && (metadataController?.hasMetadataChanges ?? false)
        if !cancelled, let item, let editedMetadata = metadataController?.metadata, let file = item.mp4File {
            Self.replaceMetadata(file.metadata, with: editedMetadata)
        }
        metadataEditorWindow = nil
        metadataEditorItem = nil
        metadataEditorOriginalStatus = nil
        metadataEditorCancelled = false

        DispatchQueue.main.async { [weak self, weak item] in
            guard let self, let item else { return }
            if let originalStatus {
                item.status = originalStatus
            }
            if metadataWasChanged {
                let identity = ObjectIdentifier(item)
                self.metadataLookupGenerations[identity] = UUID()
                self.metadataLookupStatuses[identity] = .needsReview
                item.metadataLookupFinished = true
                item.markMetadataAsManuallyEdited()
            }
            let row = self.queue.index(of: item)
            if row >= 0 { self.updateUI(indexes: IndexSet(integer: row)) }
            try? self.saveToDisk()
        }
    }

    //MARK: User Interface Validation

    func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        switch item.action {
        case #selector(removeSelectedItems(_:)):
            if let row = table?.selectedRow, row != -1 {
                let item = queue.item(at: row)
                if item.status != .working {
                    return true
                }
            } else if let row = table?.clickedRow, row != -1 {
                let item = queue.item(at: row)
                if item.status != .working {
                    return true
                }
            }
            return false
        case #selector(showInFinder(_:)):
            if let row = table?.clickedRow, row != -1 {
                let item = queue.item(at: row)
                if item.status == .completed {
                    return true
                }
            }
            return false
        case #selector(edit(_:)):
            if let row = table?.clickedRow, row != -1 {
                let item = queue.item(at: row)
                if item.status == .completed || item.status == .ready {
                    return true
                }
            }
            return false
        case #selector(removeCompletedItems(_:)):
            return true
        case #selector(toggleStartStop(_:)):
            return queue.status == .working || subtitleWorkIsActive || startRequestedAfterLookups
                || (queue.readyCount > 0 && !(0..<queue.count).contains { index in
                    let item = queue.item(at: index)
                    return (item.status == .ready || item.status == .editing) && item.lookupPreparationPending
                })
        case #selector(start(_:)):
            return queue.status == .working || (queue.readyCount > 0 && !(0..<queue.count).contains { index in
                let item = queue.item(at: index)
                return (item.status == .ready || item.status == .editing) && item.lookupPreparationPending
            })
        case #selector(open(_:)):
            return true
        default:
            return false
        }
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        updateRemoveToolbarTooltip()
    }

    private func updateRemoveToolbarTooltip() {
        guard let removeItem = window?.toolbar?.items.first(where: { $0.itemIdentifier == .queueRemove }) else { return }
        let key = table.selectedRowIndexes.isEmpty
            ? "Remove selected items from the queue. No items are selected."
            : "Remove selected items from the queue."
        removeItem.toolTip = NSLocalizedString(key, comment: "Toolbar")
    }

    //MARK: Notification delegate

    @available(macOS 10.14, *)
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.sound])
    }

    //MARK: Queue

    func saveToDisk() throws {
        prefs.saveUserDefaults()
        try queue.saveToDisk()
    }

    private func observeOutputSettings() {
        outputPreferenceObservations = [
            prefs.observe(\.setOutputFilename, options: [.new]) { [weak self] _, _ in
                self?.scheduleOutputSettingsRefresh()
            },
            prefs.observe(\.fileType, options: [.new]) { [weak self] _, _ in
                self?.scheduleOutputSettingsRefresh()
            },
            prefs.observe(\.destination, options: [.new]) { [weak self] _, _ in
                self?.scheduleOutputSettingsRefresh()
            }
        ]

        lastSubtitleSettings = QueueSubtitleSettings.load()
        defaultsChangeObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: UserDefaults.standard,
            queue: .main
        ) { [weak self] _ in
            self?.refreshOutputSettingsForQueuedItems()
            self?.refreshVideoSettingsForQueuedItems()
            self?.scheduleSubtitleSettingsRefresh()
        }
    }

    private func refreshVideoSettingsForQueuedItems() {
        guard lastVideoForceHvc1 != Prefs.forceHvc1 else { return }
        lastVideoForceHvc1 = Prefs.forceHvc1
        guard queue.count > 0 else { return }
        updateUI(indexes: IndexSet(integersIn: 0..<queue.count))
    }

    private func scheduleOutputSettingsRefresh() {
        DispatchQueue.main.async { [weak self] in
            self?.refreshOutputSettingsForQueuedItems()
        }
    }

    private func refreshOutputSettingsForQueuedItems() {
        var changedRows = IndexSet()

        for row in 0..<queue.count {
            let item = queue.item(at: row)
            guard item.status != .completed, item.status != .working, item.status != .editing else { continue }

            let destinationChanged = item.updateOutputSettings(
                destination: destination(for: item.fileURL),
                setOutputFilename: prefs.setOutputFilename
            )
            let failureWasReset = item.retryAfterOutputSettingsChangeIfNeeded()
            if destinationChanged || failureWasReset {
                changedRows.insert(row)
            }
        }

        guard !changedRows.isEmpty else { return }
        updateUI(indexes: changedRows)
        try? queue.saveToDisk()
    }

    @MainActor
    func setOutputName(_ name: String, for item: QueueItem) throws {
        try item.setManualOutputFilename(name)
        try persistOutputSettings(for: item)
    }

    @MainActor
    func setOutputDirectory(_ directory: URL, for item: QueueItem) throws {
        item.setOutputDirectory(directory)
        try persistOutputSettings(for: item)
    }

    @MainActor
    func setOutputOption(_ option: QueueOutputOption, for item: QueueItem) throws {
        item.applyOutputOption(option)
        try persistOutputSettings(for: item)
    }

    @MainActor
    private func persistOutputSettings(for item: QueueItem) throws {
        try saveToDisk()
        let row = queue.index(of: item)
        if row >= 0 { updateUI(indexes: IndexSet(integer: row)) }
    }

    internal func edit(item: QueueItem) {
        guard item.status != .working, item.status != .editing else { return }
        let originalStatus = item.status
        item.status = .editing

        updateUI(indexes: IndexSet(integer: queue.index(of: item)))

        DispatchQueue.global().async {
            var editorSnapshot: Data?
            if originalStatus != .completed {
                do {
                    try item.prepare()
                    editorSnapshot = try item.editorWorkingFileSnapshot()
                } catch {
                    DispatchQueue.main.async {
                        item.status = originalStatus
                        let row = self.queue.index(of: item)
                        if row >= 0 { self.updateUI(indexes: IndexSet(integer: row)) }
                        self.presentError(error)
                    }
                    return
                }
            }

            DispatchQueue.main.async {
                do {
                    var doc: Document?
                    if originalStatus == .completed {
                        try doc = Document(contentsOf: item.destURL, ofType: "")
                    } else if let mp4 = item.mp4File {
                        doc = Document(mp4: mp4)
                    }

                    if let doc = doc {
                        let queueControllerReference = WeakReference(self)
                        let itemReference = WeakReference(item)
                        if originalStatus != .completed {
                            doc.setQueueBackedSave {
                                guard let controller = queueControllerReference.value,
                                      let queuedItem = itemReference.value,
                                      controller.queue.index(of: queuedItem) >= 0 else {
                                    throw CocoaError(.fileNoSuchFile)
                                }
                                let snapshot = try queuedItem.editorWorkingFileSnapshot()
                                try controller.saveToDisk()
                                editorSnapshot = snapshot
                            }
                        }
                        doc.setQueueEditCallbacks(onSave: {
                            DispatchQueue.main.async {
                                guard let self = queueControllerReference.value,
                                      let item = itemReference.value else { return }
                                let index = self.queue.index(of: item)
                                guard index >= 0 else { return }
                                item.status = originalStatus
                                self.remove(at: index)
                                self.updateState()
                            }
                        }, onCloseWithoutSaving: {
                            DispatchQueue.main.async {
                                guard let self = queueControllerReference.value,
                                      let item = itemReference.value else { return }
                                let index = self.queue.index(of: item)
                                guard index >= 0 else { return }
                                item.status = originalStatus
                                if let editorSnapshot {
                                    do {
                                        try item.restoreEditorWorkingFile(from: editorSnapshot)
                                        try self.saveToDisk()
                                    } catch {
                                        self.presentError(error)
                                    }
                                }
                                self.updateUI(indexes: IndexSet(integer: index))
                            }
                        })

                        NSDocumentController.shared.addDocument(doc)
                        doc.makeWindowControllers()
                        doc.showWindows()

                        self.itemPopover?.close()
                    } else {
                        item.status = originalStatus
                        let row = self.queue.index(of: item)
                        if row >= 0 { self.updateUI(indexes: IndexSet(integer: row)) }
                    }
                } catch {
                    item.status = originalStatus
                    let row = self.queue.index(of: item)
                    if row >= 0 { self.updateUI(indexes: IndexSet(integer: row)) }
                    self.presentError(error)
                }
            }
        }
    }

    //MARK: Items creation

    private func destination(for url: URL) -> URL {
        let value = try? url.resourceValues(forKeys: [URLResourceKey.typeIdentifierKey])

        var isMpeg4 = false
        if #available(macOS 11, *) {
            isMpeg4 = value?.contentType?.conforms(to: .mpeg4Movie) ?? false
        } else {
            if let type = value?.typeIdentifier, UTTypeConformsTo(type as CFString, "public.mpeg-4" as CFString) {
                isMpeg4 = true
            }
        }

        return ContainerFormatPolicy.outputURL(
            for: url,
            preferredFileType: prefs.fileType,
            destination: prefs.destination,
            isMPEG4Movie: isMpeg4
        )
    }

    /// Creates a new QueueItem from an NSURL,
    /// and adds the current actions to it.
    private func createItem(url: URL) -> QueueItem {

        let destURL = destination(for: url)
        let item = QueueItem(fileURL: url, destination: destURL)
        item.configureSubtitleSavePolicyIfAbsent(QueueSubtitleSettings.load().savePolicy)
        item.configureMetadataPreferencesSnapshotIfAbsent(.current)
        item.configureAudioPreferencesSnapshotIfAbsent(.current)
        item.beginReadinessIndicatorCheck()
        item.setParsedMetadataResults(SublerRegexParser.parse(from: url))
        scheduleFilenameIdentification(for: item)

        if prefs.clearExistingMetadata {
            item.addAction(QueueClearExistingMetadataAction())
        }
        if prefs.searchMetadata {
            item.addAction(QueueMetadataAction(movieLanguage: prefs.movieProviderLanguage,tvShowLanguage: prefs.tvShowProviderLanguage, movieProvider: prefs.movieProvider, tvShowProvider: prefs.tvShowProvider, preferredArtwork: prefs.providerArtwork, preferredArtworkSize: prefs.providerArtworkSize))
        }
        if prefs.setOutputFilename {
            item.addAction(QueueSetOutputFilenameAction())
        }
        // The global subtitle source preferences govern this action, including
        // changes made after the item has already entered the queue.
        item.addAction(QueueSubtitlesAction())
        // Capture track organization defaults on this row instead of reading them later.
        item.addAction(QueueOrganizeGroupsAction(
            organizeAlternateGroups: Prefs.organizeAlternateGroups,
            inferMediaCharacteristics: Prefs.inferMediaCharacteristics
        ))
        if prefs.fixFallbacks {
            item.addAction(QueueFixFallbacksAction())
        }
        if prefs.clearTrackName {
            item.addAction(QueueClearTrackNameAction())
        }
        if prefs.prettifyAudioTrackName {
            item.addAction(QueuePrettifyAudioTrackNameAction())
        }
        if prefs.renameChapters {
            item.addAction(QueueRenameChaptersAction())
        }
        if !item.actions.contains(where: { $0 is QueueOnlineChapterNamesAction }) {
            item.addAction(QueueOnlineChapterNamesAction(databaseIdentifier: ChapterDatabase.plex.rawValue,
                                                         namesOnly: false, onlyIfCountsMatch: true))
        }
        if prefs.addDefaultChapters {
            item.addAction(QueueDefaultChaptersAction(intervalMinutes: prefs.defaultChapterInterval))
        }
        if prefs.fixTrackLanguage {
            item.addAction(QueueSetLanguageAction(language: prefs.fixTrackLanguageValue))
        }
        if prefs.applyColorSpace, let tag = QueueColorSpaceActionTag(rawValue: UInt16(prefs.applyColorSpaceValue)) {
            item.addAction(QueueColorSpaceAction(tag: tag))
        }
        if let set = prefs.metadataSet {
            item.addAction(QueueSetAction(preset: set))
        }
        if prefs.optimize {
            item.addAction(QueueOptimizeAction())
        }
        if prefs.sendToiTunes {
            item.addAction(QueueSendToiTunesAction())
        }
 //MARK: Change Selected Tracks by Language
        if prefs.changeAudioLanguage {
            item.addAction(QueueChangeAudioLanguageAction(language: prefs.changeAudioLanguageValue))
        }
        if prefs.changeSubtitleLanguage {
            item.addAction(QueueChangeSubtitleLanguageAction(language: prefs.changeSubtitleLanguageValue))
        }
        return item
    }

    private func scheduleFilenameIdentification(for item: QueueItem, restoreSavedIdentity: Bool = false) {
        if item.actions.contains(where: { ($0 as? QueueOnlineChapterNamesAction)?.databaseIdentifier == ChapterDatabase.chaptersDBCom.rawValue }) {
            item.replaceActions(item.actions.map { action in
                guard let chapterAction = action as? QueueOnlineChapterNamesAction,
                      chapterAction.databaseIdentifier == ChapterDatabase.chaptersDBCom.rawValue else { return action }
                return QueueOnlineChapterNamesAction(databaseIdentifier: ChapterDatabase.plex.rawValue,
                                                     namesOnly: chapterAction.namesOnly,
                                                     onlyIfCountsMatch: chapterAction.onlyIfCountsMatch)
            })
        }
        if !item.actions.contains(where: { $0 is QueueOnlineChapterNamesAction }) {
            item.addAction(QueueOnlineChapterNamesAction(databaseIdentifier: ChapterDatabase.plex.rawValue,
                                                         namesOnly: false, onlyIfCountsMatch: true))
        }
        item.lookupPreparationPending = true
        item.metadataLookupFinished = false
        filenameIdentificationGenerations[ObjectIdentifier(item)] = UUID()
        item.subtitleLookup.reset()
        item.embeddedSubtitleQuery = nil
        metadataLookupStatuses[ObjectIdentifier(item)] = .parsing
        item.setRemoteMetadataValidation(QueueItem.RemoteMetadataValidation(
            detailsReadiness: .unknown,
            detailsTooltip: "Checking metadata against online sources.\nDouble click to edit.",
            artworkReadiness: .unknown,
            artworkTooltip: "Checking for artwork on online sources.\nDouble click to edit."
        ))
        let row = queue.index(of: item)
        if row >= 0 {
            updateUI(indexes: IndexSet(integer: row))
        }
        let identity = ObjectIdentifier(item)
        let generation = filenameIdentificationGenerations[identity]
        let itemsToIdentify = [item]
        let generations = [generation]
        let allowAppleIntelligence = !(restoreSavedIdentity && item.hasSavedIdentification)
        item.configureSubtitleSavePolicyIfAbsent(QueueSubtitleSettings.load().savePolicy)
        filenameIdentificationTasks[identity]?.cancel()
        let identificationTask = Task { [weak self] in
            guard let self else { return }
            await withTaskGroup(of: (Int, ParsedMediaCollection, String?).self) { group in
                for (index, item) in itemsToIdentify.enumerated() {
                    let url = item.fileURL
                    let cancellation = item.subtitleLookup.cancellation
                    group.addTask {
                        let hadChapterData = item.hasChapterData
                        let mediaRead = QueueItemMediaRead(url: url)
                        item.cacheSubtitleFileHash(metadata: mediaRead.metadata)
                        item.cacheExistingMetadataAnalysis(using: mediaRead)
                        item.analyzeFileReadinessForStartup(using: mediaRead)
                        item.updateChapterDataAvailability(using: mediaRead)
                        do { try item.prepareLocalSubtitles(cancellation: cancellation) }
                        catch { }
                        let foundChapterDataInFile = !hadChapterData && item.hasChapterData
                        let embeddedSubtitleQuery = QueueSubtitleLookup.embeddedQuery(
                            fileURL: url, metadata: mediaRead.metadata, language: QueueSubtitleSettings.lookupLanguage
                        )
                        await MainActor.run {
                            guard self.queue.index(of: item) >= 0,
                                  self.filenameIdentificationGenerations[ObjectIdentifier(item)] == generations[index] else { return }
                            if let embeddedSubtitleQuery, item.manualMetadataCandidate == nil {
                                item.embeddedSubtitleQuery = embeddedSubtitleQuery
                                self.scheduleSubtitleLookup(for: item, query: embeddedSubtitleQuery)
                            }
                            let row = self.queue.index(of: item)
                            if row >= 0 {
                                self.updateUI(indexes: IndexSet(integer: row))
                            }
                            if foundChapterDataInFile {
                                try? self.saveToDisk()
                            }
                        }
                        let results = await MetadataParser.collect(from: url, mediaRead: mediaRead, allowAppleIntelligence: allowAppleIntelligence) {
                            guard self.queue.index(of: item) >= 0,
                                  self.filenameIdentificationGenerations[ObjectIdentifier(item)] == generations[index],
                                  !item.hasManualMetadataEdit else { return false }
                            let identity = ObjectIdentifier(item)
                            self.metadataLookupStatuses[identity] = .usingAppleIntelligence
                            let row = self.queue.index(of: item)
                            if row >= 0 {
                                self.updateUI(indexes: IndexSet(integer: row))
                            }
                            return true
                        }
                        while await MainActor.run(body: { item.isEditingMediaName && self.queue.index(of: item) >= 0 }) {
                            if Task.isCancelled { break }
                            try? await Task.sleep(for: .milliseconds(100))
                        }
                        let embeddedEpisodeTitle = mediaRead.metadata?.metadataItemsFiltered(byIdentifier: MP42MetadataKeyTVShow).first?.stringValue == nil
                            ? nil
                            : mediaRead.metadata?.metadataItemsFiltered(byIdentifier: MP42MetadataKeyName).first?.stringValue
                        return (index, results, embeddedEpisodeTitle)
                    }
                }

                for await (index, results, embeddedEpisodeTitle) in group {
                    let item = itemsToIdentify[index]
                    guard self.queue.index(of: item) >= 0,
                          self.filenameIdentificationGenerations[ObjectIdentifier(item)] == generations[index] else { continue }
                    item.setTechnicalMediaProperties(results.technicalProperties)
                    let restoredIdentity = restoreSavedIdentity && !item.hasManualMetadataEdit &&
                        item.restoreSavedIdentificationForLookup(matching: results.candidates)
                    if item.hasManualMetadataEdit {
                        item.finishMetadataReadinessIndicatorCheck()
                        if self.metadataLookupStatuses[ObjectIdentifier(item)] == .parsing ||
                            self.metadataLookupStatuses[ObjectIdentifier(item)] == .usingAppleIntelligence {
                            self.scheduleManualMetadataLookup(for: item, preserveSubtitleState: true)
                        }
                        let row = self.queue.index(of: item)
                        if row >= 0 { self.updateUI(indexes: IndexSet(integer: row)) }
                        continue
                    }
                    item.setEmbeddedEpisodeTitle(embeddedEpisodeTitle)
                    if !restoredIdentity { item.setParsedMetadataResults(results.candidates) }
                    let discoveredLocalSubtitles = await Task.detached(priority: .utility) {
                        QueueSubtitlesAction.discoverSidecars(for: item)
                    }.value
                    item.cacheDiscoveredLocalSubtitleSources(discoveredLocalSubtitles)

                    let highConfidenceAIResults = results.candidates.filter {
                        $0.collector == .appleIntelligence && $0.confidence == .high && $0.isSelectableCandidate
                    }
                    var lookupCandidates: [ParsedMediaMetadata]
                    if restoredIdentity, let selected = item.selectedParsedMetadataResult {
                        lookupCandidates = [selected]
                    } else if !highConfidenceAIResults.isEmpty {
                        lookupCandidates = highConfidenceAIResults
                    } else if let selectedCandidate = item.selectedParsedMetadataResult,
                              selectedCandidate.isConfidentIdentification {
                        lookupCandidates = [selectedCandidate]
                    } else {
                        lookupCandidates = []
                    }

                    let shouldSearchMetadata = item.actions.contains { $0 is QueueMetadataAction }
                        || QueueSubtitleSettings.load().applying(item.subtitleSavePolicy ?? QueueSubtitleSettings.load().savePolicy).needsMetadataIdentifiers
                    if !shouldSearchMetadata { lookupCandidates = [] }
                    if lookupCandidates.isEmpty {
                        item.metadataLookupFinished = true
                        item.clearRemoteMetadataValidation()
                    }
                    item.finishMetadataReadinessIndicatorCheck()
                    self.metadataLookupStatuses[ObjectIdentifier(item)] = lookupCandidates.isEmpty ? .complete : .searching
                    if lookupCandidates.isEmpty {
                        self.scheduleSubtitleLookup(for: item)
                    } else {
                        self.lookupMetadataCandidates(for: item, candidates: lookupCandidates, isManualLookup: false)
                    }
                    let row = self.queue.index(of: item)
                    if row >= 0 && !item.isEditingMediaName {
                        self.updateUI(indexes: IndexSet(integer: row))
                    }
                    try? self.saveToDisk()
                }
            }
            if self.filenameIdentificationGenerations[identity] == generation {
                self.filenameIdentificationGenerations.removeValue(forKey: identity)
                self.filenameIdentificationTasks.removeValue(forKey: identity)
            }
        }
        filenameIdentificationTasks[identity] = identificationTask
    }

    private func scheduleManualMetadataLookup(for item: QueueItem, preserveSubtitleState: Bool = false) {
        item.metadataLookupFinished = false
        metadataLookupGenerations[ObjectIdentifier(item)] = UUID()
        if !preserveSubtitleState {
            subtitleDownloadTasks[ObjectIdentifier(item)]?.cancel()
            item.setPendingSubtitle(nil)
            item.subtitleLookup.reset()
            item.embeddedSubtitleQuery = nil
        }
        let row = queue.index(of: item)
        guard let candidate = item.manualMetadataCandidate,
              let title = candidate.title,
              !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            metadataLookupStatuses[ObjectIdentifier(item)] = .waiting
            item.metadataLookupFinished = true
            scheduleSubtitleLookup(for: item)
            if row >= 0 { updateUI(indexes: IndexSet(integer: row)) }
            return
        }

        let requiredFieldsArePresent: Bool
        switch candidate.mediaType {
        case .movie:
            requiredFieldsArePresent = true
        case .tv:
            requiredFieldsArePresent = candidate.episode != nil
        case .unknown:
            requiredFieldsArePresent = false
        }

        guard requiredFieldsArePresent else {
            metadataLookupStatuses[ObjectIdentifier(item)] = .waiting
            item.metadataLookupFinished = true
            scheduleSubtitleLookup(for: item)
            if row >= 0 { updateUI(indexes: IndexSet(integer: row)) }
            return
        }

        metadataLookupStatuses[ObjectIdentifier(item)] = .searching
        if row >= 0 { updateUI(indexes: IndexSet(integer: row)) }
        lookupMetadataCandidates(for: item, candidates: [candidate], isManualLookup: true)
    }

    private func lookupMetadataCandidates(
        for item: QueueItem,
        candidates: [ParsedMediaMetadata],
        isManualLookup: Bool
    ) {
        guard !candidates.isEmpty else { return }
        let generation = UUID()
        metadataLookupGenerations[ObjectIdentifier(item)] = generation
        item.clearFetchedMetadataForEditor()
        item.clearFetchedEpisodeTitles(for: candidates)

        let pendingValidation = QueueItem.RemoteMetadataValidation(
            detailsReadiness: .unknown,
            detailsTooltip: "Checking metadata against online sources.\nDouble click to edit.",
            artworkReadiness: .unknown,
            artworkTooltip: "Checking for artwork on online sources.\nDouble click to edit."
        )
        item.setRemoteMetadataValidation(pendingValidation, forManualNameChange: isManualLookup)
        DispatchQueue.main.async { [weak self, weak item] in
            guard let self, let item else { return }
            let row = self.queue.index(of: item)
            if row >= 0 {
                self.updateUI(indexes: IndexSet(integer: row))
            }
        }

        let metadataAction = item.actions.compactMap { $0 as? QueueMetadataAction }.first
        let movieProvider = metadataAction?.movieProvider ?? prefs.movieProvider
        let movieLanguage = metadataAction?.movieLanguage ?? prefs.movieProviderLanguage
        let tvProvider = metadataAction?.tvShowProvider ?? prefs.tvShowProvider
        let tvLanguage = metadataAction?.tvShowLanguage ?? prefs.tvShowProviderLanguage

        DispatchQueue.global(qos: .utility).async { [weak self, weak item] in
            guard let self, let item else { return }
            var detailLines: [String] = []
            var artworkLines: [String] = []
            var detailsMatch = true
            var detailsStatusSymbol: String?
            var everyCandidateHasArtwork = true
            var onlineArtworkFound = false
            var fetchedEpisodeTitles: [(candidate: ParsedMediaMetadata, title: String?)] = []
            var selectedFetchedMetadata: (
                candidate: ParsedMediaMetadata,
                metadata: MP42Metadata,
                imdbID: String?,
                tmdbID: Int?,
                tvdbID: Int?,
                season: Int?,
                episode: Int?
            )?

            for candidate in candidates {
                let provider = candidate.mediaType == .movie ? movieProvider : tvProvider
                let language = candidate.mediaType == .movie ? movieLanguage : tvLanguage
                let service = MetadataSearch.service(name: provider)
                let source = service.name
                let searchLanguage = language

                let search: MetadataSearch
                switch candidate.mediaType {
                case .movie:
                    search = .movieSeach(
                        service: service,
                        movie: candidate.title ?? "",
                        language: searchLanguage
                    )
                case .tv:
                    search = .tvSearch(
                        service: service,
                        tvShow: candidate.title ?? "",
                        season: candidate.season,
                        episode: candidate.episode,
                        year: candidate.year,
                        language: searchLanguage
                    )
                case .unknown:
                    continue
                }

                var searchResults: [MetadataResult] = []
                _ = search.search { searchResults = $0 }.run()
                guard let found = searchResults.max(by: {
                    self.metadataMatchScore($0, candidate: candidate) < self.metadataMatchScore($1, candidate: candidate)
                }) else {
                    detailsMatch = false
                    everyCandidateHasArtwork = false
                    detailLines.append("No matching entry found on \(source) for “\(candidate.title ?? "unknown title")”.")
                    continue
                }

                var loadedResult = found
                _ = search.loadAdditionalMetadata(found) { loadedResult = $0 }.run()
                if candidate.mediaType == .tv, loadedResult.mediaKind == .tvShow {
                    fetchedEpisodeTitles.append((candidate, loadedResult[.name] as? String))
                }

                let embeddedEpisodeTitle = candidate.collector == .embeddedFile
                    ? item.embeddedEpisodeTitleForComparison : nil
                let issues = self.metadataMismatches(
                    for: loadedResult, candidate: candidate, source: source,
                    embeddedEpisodeTitle: embeddedEpisodeTitle
                )
                if candidate == item.selectedParsedMetadataResult {
                    if let action = item.actions.first(where: { $0 is QueueMetadataAction }) as? QueueMetadataAction {
                        action.addPreferredArtwork(to: loadedResult, isMovie: loadedResult.mediaKind == .movie)
                    }
                    let preferences = item.metadataPreferencesSnapshot ?? .current
                    let map = loadedResult.mediaKind == .movie
                        ? preferences.movieResultMap
                        : preferences.tvShowResultMap
                    selectedFetchedMetadata = (
                        candidate: candidate,
                        metadata: loadedResult.mappedMetadata(to: map, keepEmptyKeys: preferences.keepEmptyAnnotations),
                        imdbID: loadedResult.imdbID,
                        tmdbID: loadedResult.tmdbID,
                        tvdbID: loadedResult.tvdbID,
                        season: issues.isEmpty && loadedResult.mediaKind == .tvShow ? loadedResult[.season] as? Int : nil,
                        episode: issues.isEmpty && loadedResult.mediaKind == .tvShow ? loadedResult[.episodeNumber] as? Int : nil
                    )
                }

                let isOnlyMovieYearMismatch = issues.count == 1
                    && isMovieTitleMatchWithYearMismatch(loadedResult, candidate: candidate)
                let isOnlyEmbeddedEpisodeTitleMismatch = issues.count == 1
                    && candidate.mediaType == .tv
                    && embeddedEpisodeTitleMismatch(in: loadedResult, expected: embeddedEpisodeTitle) != nil
                let areOnlyEmbeddedIdentifierMismatches = !issues.isEmpty && issues.allSatisfy {
                    $0.hasPrefix("IMDb ID differs") || $0.hasPrefix("TMDB ID differs") || $0.hasPrefix("TVDB ID differs")
                }
                if issues.isEmpty {
                    detailLines.append("\(source) found data for this file.")
                } else if isOnlyMovieYearMismatch || isOnlyEmbeddedEpisodeTitleMismatch || areOnlyEmbeddedIdentifierMismatches {
                    detailLines.append(contentsOf: issues)
                    detailsStatusSymbol = "questionmark.circle.fill"
                } else {
                    detailsMatch = false
                    detailLines.append(contentsOf: issues)
                }

                if loadedResult.remoteArtworks.isEmpty {
                    everyCandidateHasArtwork = false
                } else {
                    onlineArtworkFound = true
                    artworkLines.append("\(source) found artwork online.")
                }
            }

            let selectedCriticalFieldsAreComplete = selectedFetchedMetadata.map {
                item.criticalMetadataState(for: $0.candidate.mediaType).isComplete
            } ?? false
            let onlineHasAdditionalFields = selectedFetchedMetadata.map {
                item.hasAdditionalMappedMetadata(in: $0.metadata)
            } ?? false
            let detailsReadiness: QueueItem.FormatReadiness
            if !detailsMatch {
                detailsReadiness = .blocked
            } else if selectedCriticalFieldsAreComplete && !onlineHasAdditionalFields && detailsStatusSymbol == nil {
                detailsReadiness = .unchanged
            } else {
                detailsReadiness = .ready
            }
            let artworkReadiness: QueueItem.FormatReadiness = everyCandidateHasArtwork ? .ready : .blocked
            let validation = QueueItem.RemoteMetadataValidation(
                detailsReadiness: detailsReadiness,
                detailsTooltip: ((detailLines.isEmpty ? ["No confident matches were found for online."] : detailLines) +
                    ["Double click to edit."])
                    .joined(separator: "\n"),
                artworkReadiness: artworkReadiness,
                artworkTooltip: (artworkLines.isEmpty ? ["No confident matches were found for artwork lookup."] : artworkLines)
                    .joined(separator: "\n") + " Double click to edit.",
                detailsStatusSymbol: detailsStatusSymbol,
                detailsStatusColor: detailsReadiness == .ready && detailsStatusSymbol == nil
                    ? (selectedCriticalFieldsAreComplete ? .systemBlue : .systemGreen)
                    : nil,
                onlineArtworkFound: onlineArtworkFound
            )

            if isManualLookup {
                guard item.manualMetadataCandidate == candidates.first else { return }
            } else if item.manualMetadataCandidate != nil {
                return
            }
            let metadataToCache: MP42Metadata?
            let metadataIdentifiers: (imdbID: String?, tmdbID: Int?, tvdbID: Int?)?
            if let selectedFetchedMetadata,
               selectedFetchedMetadata.candidate == item.selectedParsedMetadataResult {
                metadataToCache = selectedFetchedMetadata.metadata
                metadataIdentifiers = (
                    imdbID: selectedFetchedMetadata.imdbID,
                    tmdbID: selectedFetchedMetadata.tmdbID,
                    tvdbID: selectedFetchedMetadata.tvdbID
                )
            } else {
                metadataToCache = nil
                metadataIdentifiers = nil
            }
            DispatchQueue.main.async {
                guard self.metadataLookupGenerations[ObjectIdentifier(item)] == generation,
                      self.queue.index(of: item) >= 0 else { return }
                item.setRemoteMetadataValidation(validation, forManualNameChange: isManualLookup)
                if isManualLookup, item.manualMetadataCandidate != candidates.first { return }
                if !isManualLookup, item.manualMetadataCandidate != nil { return }
                for entry in fetchedEpisodeTitles {
                    item.setFetchedEpisodeTitle(entry.title, for: entry.candidate)
                }
                if let metadataToCache,
                   let selectedFetchedMetadata,
                   item.selectedParsedMetadataResult == selectedFetchedMetadata.candidate {
                    item.fillMissingEpisodeCoordinates(
                        season: selectedFetchedMetadata.season,
                        episode: selectedFetchedMetadata.episode,
                        for: selectedFetchedMetadata.candidate
                    )
                    if let metadataIdentifiers {
                        item.updateSelectedMetadataIdentifiers(
                            imdbID: metadataIdentifiers.imdbID,
                            tmdbID: metadataIdentifiers.tmdbID,
                            tvdbID: metadataIdentifiers.tvdbID
                        )
                    }
                    let shouldApplyMetadata = item.shouldApplyFetchedMetadata(isManualLookup: isManualLookup)
                    item.cacheFetchedMetadataForEditor(shouldApplyMetadata ? metadataToCache : nil)
                    if shouldApplyMetadata, self.metadataEditorItem === item,
                       let file = item.mp4File,
                       let editor = self.metadataEditorWindow?.contentViewController as? MovieViewController,
                       editor.canApplyBackgroundMetadata,
                       let fetchedMetadata = item.takeFetchedMetadataForEditor() {
                        file.metadata.merge(fetchedMetadata, overwrite: item.metadataPreferencesSnapshot?.overwriteExistingAnnotations ?? MetadataPrefs.overwriteExistingAnnotations)
                        editor.metadata = file.metadata
                    }
                }
                item.metadataLookupFinished = true
                self.metadataLookupStatuses[ObjectIdentifier(item)] = detailsMatch ? .complete : .needsReview
                self.scheduleSubtitleLookup(for: item)
                let row = self.queue.index(of: item)
                if row >= 0 {
                    self.updateUI(indexes: IndexSet(integer: row))
                }
            }
        }
    }

    /// Called only after metadata completes, or early with IDs read directly from the file.
    private func scheduleSubtitleLookup(for item: QueueItem, query: SubtitleLookupQuery? = nil) {
        guard queue.index(of: item) >= 0 else {
            return
        }
        let identity = ObjectIdentifier(item)
        guard pendingSubtitleSettings[identity] == nil, subtitleRefreshTasks[identity] == nil else { return }
        guard item.subtitleLookup.status == .waiting else {
            return
        }
        defer { updateState() }
        var settings = QueueSubtitleSettings.load()
        let policy = item.subtitleSavePolicy ?? settings.savePolicy
        settings = settings.applying(policy)
        item.configureSubtitleSavePolicyIfAbsent(policy)
        guard settings.enabled else {
            item.subtitleLookup.skip(.disabled, message: "Online subtitle lookup is disabled. Double click to configure.")
            return
        }
        guard !settings.selectedLanguages.isEmpty else {
            item.subtitleLookup.skip(.disabled, message: "No subtitle languages selected.")
            return
        }
        let missingLanguages = item.missingSubtitleLanguages
        guard !missingLanguages.isEmpty else {
            let message = item.pendingSubtitles.isEmpty
                ? "Selected subtitle languages are already available; no online lookup is needed."
                : "Downloaded subtitles cover the selected languages."
            item.subtitleLookup.skip(.disabled, message: message)
            return
        }
        let selectedProviders: [(name: String, key: String)] = [
            ("OpenSubtitles", settings.openSubtitlesKey),
            ("Wyzie", settings.wyzieKey),
            ("SubDL", settings.subDLKey),
            ("SubSource", settings.subSourceKey)
        ].filter { $0.name == settings.provider.title }
        let services = settings.services
        guard !services.isEmpty else {
            let names = selectedProviders.map(\.name).joined(separator: ", ")
            item.subtitleLookup.skip(.notConfigured, message: "\(names): no API key configured. Double click to configure.")
            return
        }
        let lookupStatus = metadataLookupStatuses[ObjectIdentifier(item)]
        let metadataCompleted = item.metadataLookupFinished || lookupStatus == .complete || lookupStatus == .needsReview
        let baseQuery = query ?? item.embeddedSubtitleQuery ?? QueueSubtitleLookup.query(for: item, language: settings.language)
        let query = SubtitleLookupQuery(
            fileURL: baseQuery.fileURL, mediaType: baseQuery.mediaType, title: baseQuery.title, year: baseQuery.year, language: settings.language,
            imdbID: baseQuery.imdbID, tmdbID: baseQuery.tmdbID, tvdbID: baseQuery.tvdbID,
            season: baseQuery.season, episode: baseQuery.episode,
            videoFileName: item.subtitleLookupFilename, openSubtitlesHash: item.subtitleFileHash,
            hashCalculationCompleted: true
        )
        guard QueueSubtitleLookup.canSearch(query: query, metadataCompleted: metadataCompleted) else {
            return
        }
        let generation = item.subtitleLookup.begin()
        let cancellation = item.subtitleLookup.cancellation
        let row = queue.index(of: item)
        if row >= 0 { updateUI(indexes: IndexSet(integer: row)) }

        DispatchQueue.global(qos: .utility).async { [weak self, weak item] in
            var responses: [(String, SubtitleServiceResponse)] = []
            for language in missingLanguages {
                guard !cancellation.isCancelled else { return }
                var query = SubtitleLookupQuery(
                    fileURL: query.fileURL, mediaType: query.mediaType, title: query.title, year: query.year,
                    language: language, imdbID: query.imdbID, tmdbID: query.tmdbID, tvdbID: query.tvdbID,
                    season: query.season, episode: query.episode, videoFileName: query.videoFileName,
                    openSubtitlesHash: query.openSubtitlesHash, hashCalculationCompleted: true)
                query.cancellation = cancellation
                for (name, service) in services {
                    guard !cancellation.isCancelled else { return }
                    let response = service.searchDetailed(query: query)
                    responses.append((name, response))
                }
            }
            DispatchQueue.main.async {
                guard let self, let item, self.queue.index(of: item) >= 0 else { return }
                guard item.subtitleLookup.generation == generation else { return }
                item.subtitleLookup.finish(responses, generation: generation)
                self.resumeAutomaticSubtitleDownloads(for: item)
                let row = self.queue.index(of: item)
                if row >= 0 { self.updateUI(indexes: IndexSet(integer: row)) }
            }
        }
    }

    private func resumeAutomaticSubtitleDownloads(for item: QueueItem) {
        let identity = ObjectIdentifier(item)
        guard item.subtitleLookup.status == .found,
              pendingSubtitleSettings[identity] == nil, subtitleRefreshTasks[identity] == nil else { return }
        let best = item.missingSubtitleLanguages.compactMap { language in
            SubtitleRanking.ordered(item.subtitleLookup.results, fileName: item.fileURL.lastPathComponent, language: language).first
        }
        if let first = best.first {
            downloadSubtitle(first, for: item, automatically: true, additionalResults: Array(best.dropFirst()))
        }
    }

    private func showSubtitleLookup(for item: QueueItem) {
        guard item.status != .working, item.status != .editing else { return }
        let originalStatus = item.status
        item.status = .editing
        let row = queue.index(of: item)
        if row >= 0 { updateUI(indexes: IndexSet(integer: row)) }
        Task { @MainActor [weak self, weak item] in
            guard let self, let item else { return }
            let discovered: [SubtitleSourceSummary]
            if let cached = item.discoveredLocalSubtitleSources {
                discovered = cached
            } else {
                discovered = await Task.detached(priority: .userInitiated) {
                    QueueSubtitlesAction.discoverSidecars(for: item)
                }.value
                item.cacheDiscoveredLocalSubtitleSources(discovered)
            }
            guard self.queue.index(of: item) >= 0 else { return }
            if item.status == .editing { item.status = originalStatus }
            self.presentSubtitleLookup(for: item, discovered: discovered)
        }
    }

    private func presentSubtitleLookup(for item: QueueItem, discovered: [SubtitleSourceSummary]) {
        defer {
            let row = queue.index(of: item)
            if row >= 0 { updateUI(indexes: IndexSet(integer: row)) }
        }
        let policy = item.subtitleSavePolicy ?? QueueSubtitleSettings.load().savePolicy
        let settings = QueueSubtitleSettings.load().applying(policy)
        let editor = SubtitleEditorView(model: SubtitleEditorModel(
            results: item.subtitleLookup.results, fileName: item.fileURL.lastPathComponent,
            settings: settings, existingLanguages: item.existingSubtitleLanguages,
            sources: item.displayedSubtitleSources + discovered, pending: item.pendingSubtitles, policy: policy,
            availablePending: item.availablePendingSubtitles), policy: policy)
        let panel = SubtitleLookupPanel(editor: editor)
        guard let parentWindow = window else { return }
        subtitleLookupPanel = panel
        panel.beginSheet(for: parentWindow) { [weak self, weak item, weak panel] response in
            guard let self else { return }
            if self.subtitleLookupPanel === panel {
                self.subtitleLookupPanel = nil
            }
            guard let item else { return }
            self.finishSubtitleLookup(response, for: item, editor: editor, policy: policy, settings: settings)
        }
    }

    private func finishSubtitleLookup(
        _ response: NSApplication.ModalResponse,
        for item: QueueItem,
        editor: SubtitleEditorView,
        policy: SubtitleSavePolicy,
        settings: QueueSubtitleSettings
    ) {
        if response == .alertFirstButtonReturn {
            var updatedPolicy = policy
            updatedPolicy.removeUnselected = editor.model.removeUnselected
            updatedPolicy.useVobSub = editor.useVobSub
            updatedPolicy.keepVobSub = editor.keepVobSub
            updatedPolicy.removeAllVobSub = editor.removeAllVobSub
            updatedPolicy.keepOverrides = editor.model.retentionOverrides
            let selected = editor.model.selectedResults
            let selectedLocalLanguages = editor.model.rows.filter { $0.local && $0.checked }.map(\.code)
            updatedPolicy.languages = (settings.selectedLanguages + selected.map(\.language) + selectedLocalLanguages).reduce(into: [String]()) { languages, language in
                if !languages.contains(where: { SubtitleSavePolicy.normalized($0) == SubtitleSavePolicy.normalized(language) }) {
                    languages.append(language)
                }
            }
            let reusable = item.pendingSubtitles.filter { pending in
                selected.contains { SubtitleEditorModel.matches(pending, result: $0) }
            }
            let availableIDs = Set(item.availablePendingSubtitles.map(\.id))
            let reactivatedIDs = Set(reusable.map(\.id)).subtracting(availableIDs)
            if let file = item.mp4File {
                do {
                    try file.applyQueueSubtitles(reusable, policy: updatedPolicy, reactivating: reactivatedIDs)
                } catch {
                    presentError(error)
                    return
                }
            }
            item.setPendingSubtitle(nil)
            item.configureSubtitleSavePolicy(updatedPolicy)
            item.setSubtitlePreferencesOverridden(true)
            for pending in reusable { item.addPendingSubtitle(pending) }
            let downloads = selected.filter { result in
                !reusable.contains { SubtitleEditorModel.matches($0, result: result) }
            }
            if !selectedLocalLanguages.isEmpty {
                let originalStatus = item.status
                item.status = .editing
                let policyToApply = updatedPolicy
                Task { @MainActor [weak self, weak item] in
                    guard let self, let item else { return }
                    do {
                        try await Task.detached(priority: .userInitiated) {
                            try item.refreshSubtitleSettings(policyToApply, cancellation: SubtitleWorkCancellation())
                        }.value
                        guard self.queue.index(of: item) >= 0 else { return }
                        if item.status == .editing { item.status = originalStatus }
                        if let first = downloads.first {
                            self.downloadSubtitle(first, for: item, additionalResults: Array(downloads.dropFirst()))
                        }
                        try self.saveToDisk()
                    } catch {
                        if item.status == .editing { item.status = originalStatus }
                        self.presentError(error)
                    }
                    let row = self.queue.index(of: item)
                    if row >= 0 { self.updateUI(indexes: IndexSet(integer: row)) }
                }
            } else {
                if let first = downloads.first {
                    downloadSubtitle(first, for: item, additionalResults: Array(downloads.dropFirst()))
                } else {
                    do { try item.prepare(runActions: false) }
                    catch { NSAlert(error: error).runModal() }
                }
                try? saveToDisk()
                let row = queue.index(of: item)
                if row >= 0 { updateUI(indexes: IndexSet(integer: row)) }
            }
        } else if response.rawValue == NSApplication.ModalResponse.alertFirstButtonReturn.rawValue + 3 {
            subtitleDownloadTasks[ObjectIdentifier(item)]?.cancel()
            item.subtitleLookup.reset()
            let status = metadataLookupStatuses[ObjectIdentifier(item)]
            if status == .complete || status == .needsReview {
                scheduleSubtitleLookup(for: item)
            }
            let row = queue.index(of: item)
            if row >= 0 { updateUI(indexes: IndexSet(integer: row)) }
        }
    }

    private func downloadSubtitle(_ result: SubtitlesResult, for item: QueueItem, automatically: Bool = false, additionalResults: [SubtitlesResult] = []) {
        let identity = ObjectIdentifier(item)
        guard item.status != .working, item.status != .editing,
              !subtitleDownloadItems.contains(identity) else { return }
        let settings = QueueSubtitleSettings.load()
        let originalStatus: QueueItem.Status = [.completed, .failed, .cancelled].contains(item.status) ? .ready : item.status
        let generation = item.subtitleLookup.generation
        subtitleDownloadItems.insert(identity)
        item.status = .editing // Hold the row out of queue processing until the download finishes.
        let row = queue.index(of: item)
        if row >= 0 { updateUI(indexes: IndexSet(integer: row)) }
        subtitleDownloadTasks[identity] = Task { @MainActor in
            defer {
                subtitleDownloadTasks.removeValue(forKey: identity)
                subtitleDownloadItems.remove(identity)
                if item.status == .editing { item.status = originalStatus }
                let row = queue.index(of: item)
                if row >= 0 {
                    updateUI(indexes: IndexSet(integer: row))
                    if item.subtitleLookup.generation != generation { resumeAutomaticSubtitleDownloads(for: item) }
                }
                try? saveToDisk()
            }
            var downloadFailures: [String] = []
            for result in [result] + additionalResults {
                guard !Task.isCancelled, queue.index(of: item) >= 0, item.subtitleLookup.generation == generation else { return }
                do {
                    let candidates = try await PendingQueueSubtitle.downloadCandidates(result: result, openSubtitlesKey: settings.openSubtitlesKey, subDLKey: settings.subDLKey, subSourceKey: settings.subSourceKey)
                    guard !Task.isCancelled, queue.index(of: item) >= 0,
                          item.subtitleLookup.generation == generation else { return }
                    var subtitle: PendingQueueSubtitle
                    if candidates.count == 1, let candidate = candidates.first {
                        subtitle = candidate
                    } else if automatically {
                        guard let candidate = SubtitleRanking.archiveCandidate(candidates, for: item.fileURL.lastPathComponent, season: item.seasonNumber, episode: item.episodeNumber) else {
                            throw SubtitleServiceFailure.requestFailed("No subtitle file matched this episode.")
                        }
                        subtitle = candidate
                    } else {
                        let alert = NSAlert()
                        alert.messageText = "Choose a subtitle file"
                        alert.informativeText = "This archive contains several files. Choose the one for this video."
                        let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 560, height: 28))
                        for (index, candidate) in candidates.enumerated() {
                            popup.addItem(withTitle: "\(index + 1). \(candidate.title)")
                        }
                        popup.setAccessibilityLabel("Subtitle file inside archive")
                        alert.accessoryView = popup
                        alert.addButton(withTitle: "Add on Save")
                        alert.addButton(withTitle: "Cancel")
                        guard alert.runModal() == .alertFirstButtonReturn,
                              candidates.indices.contains(popup.indexOfSelectedItem) else { return }
                        subtitle = candidates[popup.indexOfSelectedItem]
                    }
                    guard queue.index(of: item) >= 0 else { return }
                    guard item.subtitleLookup.generation == generation else {
                        throw SubtitleServiceFailure.requestFailed("The media selection changed during download. Choose the subtitle again.")
                    }
                    subtitle.selectionID = SubtitleEditorModel.selectionID(result)
                    subtitle.providerName = settings.provider.title
                    let previous = item.pendingSubtitles
                    item.addPendingSubtitle(subtitle)
                    do {
                        try await Task.detached(priority: .userInitiated) { try item.prepare(runActions: false) }.value
                        guard !Task.isCancelled, queue.index(of: item) >= 0,
                              item.subtitleLookup.generation == generation else { throw CancellationError() }
                    } catch {
                        // Drain an import already underway before refresh can touch the model.
                        try? await Task.detached(priority: .userInitiated) {
                            try item.rollbackSubtitleImport(subtitle.id, previous: previous)
                        }.value
                        throw error
                    }
                } catch {
                    guard !Task.isCancelled, queue.index(of: item) >= 0,
                          item.subtitleLookup.generation == generation else { return }
                    let safeMessage = SubtitleServiceDebug.redacted(error.localizedDescription, secrets: [settings.openSubtitlesKey, settings.wyzieKey, settings.subDLKey, settings.subSourceKey].filter { !$0.isEmpty })
                    if automatically {
                        guard item.subtitleLookup.generation == generation else { return }
                        downloadFailures.append(safeMessage)
                        continue
                    }
                    let alert = NSAlert()
                    alert.messageText = "Could not add subtitle"
                    alert.informativeText = safeMessage
                    alert.runModal()
                }
            }
            if item.pendingSubtitles.isEmpty, !downloadFailures.isEmpty {
                item.subtitleLookup.skip(.failed, message: downloadFailures.joined(separator: "\n"))
            }
        }
    }

    private func scheduleSubtitleSettingsRefresh() {
        guard !subtitleSettingsRefreshScheduled else { return }
        subtitleSettingsRefreshScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.subtitleSettingsRefreshScheduled = false
            let defaults = QueueSubtitleSettings.load()
            guard defaults != self.lastSubtitleSettings else { return }
            self.lastSubtitleSettings = defaults
            for index in 0..<self.queue.count {
                let item = self.queue.item(at: index)
                guard item.status != .working, item.status != .completed else { continue }
                let policy = item.subtitleSavePolicy ?? defaults.savePolicy
                item.configureSubtitleSavePolicyIfAbsent(policy)
                let settings = defaults.applying(policy)
                let identity = ObjectIdentifier(item)
                item.lookupPreparationPending = true
                self.pendingSubtitleSettings[identity] = settings
                item.subtitleLookup.reset()
                self.subtitleDownloadTasks[identity]?.cancel()
                self.subtitleRefreshTasks[identity]?.cancel()
            }
            self.updateUI()
        }
    }

    private func beginSubtitleSettingsRefresh(for item: QueueItem) {
        let identity = ObjectIdentifier(item)
        guard subtitleRefreshTasks[identity] == nil,
              let settings = pendingSubtitleSettings.removeValue(forKey: identity) else { return }
        let previousDownload = subtitleDownloadTasks[identity]
        let initialPreparation = filenameIdentificationTasks[identity]
        subtitleRefreshTasks[identity] = Task { @MainActor in
            var originalStatus: QueueItem.Status?
            var completed = false
            defer {
                subtitleRefreshTasks.removeValue(forKey: identity)
                if item.status == .editing, let originalStatus { item.status = originalStatus }
                if queue.index(of: item) >= 0 {
                    if completed || item.subtitleLookup.status == .waiting { scheduleSubtitleLookup(for: item) }
                    try? saveToDisk()
                    updateUI()
                }
            }
            await previousDownload?.value
            await initialPreparation?.value
            guard !Task.isCancelled, queue.index(of: item) >= 0 else { return }
            guard item.status != .working, item.status != .editing else {
                pendingSubtitleSettings[identity] = settings
                return
            }
            originalStatus = item.status
            item.status = .editing
            let cancellation = item.subtitleLookup.cancellation
            let generation = item.subtitleLookup.generation
            do {
                try await Task.detached(priority: .utility) {
                    try item.refreshSubtitleSettings(settings.savePolicy, cancellation: cancellation)
                }.value
                completed = !Task.isCancelled && !cancellation.isCancelled
                    && item.subtitleLookup.generation == generation
            } catch {
                if !Task.isCancelled, !cancellation.isCancelled {
                    item.subtitleLookup.skip(.failed, message: error.localizedDescription)
                }
            }
        }
    }

    private func metadataMatchScore(_ result: MetadataResult, candidate: ParsedMediaMetadata) -> Int {
        let sourceTitle = candidate.mediaType == .tv
            ? (result[.seriesName] as? String ?? result[.name] as? String)
            : result[.name] as? String
        var score = 0
        if let sourceTitle {
            score += normalizedMetadataTitle(sourceTitle) == normalizedMetadataTitle(candidate.title ?? "") ? 100 : 0
        }
        let expectedKind: MediaKind = candidate.mediaType == .tv ? .tvShow : .movie
        score += result.mediaKind == expectedKind ? 40 : -40
        if let season = candidate.season, let sourceSeason = result[.season] as? Int {
            score += season == sourceSeason ? 20 : -20
        }
        if let episode = candidate.episode, let sourceEpisode = result[.episodeNumber] as? Int {
            score += episode == sourceEpisode ? 20 : -20
        }
        if let candidateYear = candidate.year, let sourceYear = metadataYear(result[.releaseDate]) {
            score += candidateYear == sourceYear ? 10 : -10
        }
        return score
    }

    private func isMovieTitleMatchWithYearMismatch(_ result: MetadataResult, candidate: ParsedMediaMetadata) -> Bool {
        guard candidate.mediaType == .movie,
              result.mediaKind == .movie,
              let expectedYear = candidate.year,
              let sourceTitle = result[.name] as? String,
              normalizedMetadataTitle(sourceTitle) == normalizedMetadataTitle(candidate.title ?? ""),
              let sourceYear = metadataYear(result[.releaseDate]) else {
            return false
        }
        return expectedYear != sourceYear
    }

    private func metadataMismatches(
        for result: MetadataResult,
        candidate: ParsedMediaMetadata,
        source: String,
        embeddedEpisodeTitle: String? = nil
    ) -> [String] {
        var issues: [String] = []
        let expectedTitle = candidate.title ?? "unknown title"
        let sourceTitle = candidate.mediaType == .tv
            ? (result[.seriesName] as? String ?? result[.name] as? String)
            : result[.name] as? String

        let candidateSource = candidate.collector.displayName
        if let sourceTitle {
            if normalizedMetadataTitle(sourceTitle) != normalizedMetadataTitle(expectedTitle) {
                issues.append("Name differs on \(source): \(candidateSource) says “\(expectedTitle)”; source says “\(sourceTitle)”.")
            }
        } else {
            issues.append("No title was returned by \(source) for “\(expectedTitle)”.")
        }

        let expectedKind: MediaKind = candidate.mediaType == .tv ? .tvShow : .movie
        if result.mediaKind != expectedKind {
            issues.append("Type differs on \(source): \(candidateSource) says \(expectedKind.description); source says \(result.mediaKind.description).")
        }

        if let expectedYear = candidate.year, let sourceYear = metadataYear(result[.releaseDate]), expectedYear != sourceYear {
            issues.append("Year differs on \(source): \(candidateSource) says \(expectedYear); source says \(sourceYear). Is this correct?")
        }
        if let expectedSeason = candidate.season, let sourceSeason = result[.season] as? Int, expectedSeason != sourceSeason {
            issues.append("Season is different on \(source): \(candidateSource) says \(expectedSeason); source says \(sourceSeason). Is this correct?")
        }
        if let expectedEpisode = candidate.episode, let sourceEpisode = result[.episodeNumber] as? Int, expectedEpisode != sourceEpisode {
            issues.append("Episode is different on \(source): \(candidateSource) says \(expectedEpisode); source says \(sourceEpisode). Is this correct?")
        }
        if let episodeNameMismatch = embeddedEpisodeTitleMismatch(in: result, expected: embeddedEpisodeTitle, source: source) {
            issues.append(episodeNameMismatch)
        }
        issues.append(contentsOf: embeddedIdentifierMismatches(in: result, candidate: candidate, source: source))
        return issues
    }

    private func embeddedIdentifierMismatches(
        in result: MetadataResult,
        candidate: ParsedMediaMetadata,
        source: String
    ) -> [String] {
        guard candidate.collector == .embeddedFile else { return [] }
        var issues: [String] = []

        if let embeddedID = candidate.imdbID?.trimmingCharacters(in: .whitespacesAndNewlines),
           !embeddedID.isEmpty,
           let onlineID = result.imdbID?.trimmingCharacters(in: .whitespacesAndNewlines),
           !onlineID.isEmpty,
           embeddedID.caseInsensitiveCompare(onlineID) != .orderedSame {
            issues.append("IMDb ID differs on \\(source): embedded file metadata says \\(embeddedID); source says \\(onlineID). IMDb IDs can identify different title levels, so check this.")
        }

        if candidate.mediaType == .movie || candidate.mediaType == .tv {
            if let embeddedID = candidate.tmdbID, let onlineID = result.tmdbID, embeddedID != onlineID {
                issues.append("TMDB ID differs on \\(source): embedded file metadata says \\(embeddedID); source says \\(onlineID). Is this correct?")
            }
        }

        if candidate.mediaType == .tv,
           let embeddedID = candidate.tvdbID,
           let onlineID = result.tvdbID,
           embeddedID != onlineID {
            issues.append("TVDB ID differs on \\(source): embedded file metadata says \\(embeddedID); source says \\(onlineID). Is this correct?")
        }

        return issues
    }

    private func embeddedEpisodeTitleMismatch(in result: MetadataResult, expected: String?, source: String = "online source") -> String? {
        guard let expected = expected?.trimmingCharacters(in: .whitespacesAndNewlines), !expected.isEmpty,
              let sourceTitle = result[.name] as? String,
              normalizedMetadataTitle(sourceTitle) != normalizedMetadataTitle(expected) else { return nil }
        return "Episode name differs on \(source): embedded file metadata says “\(expected)”; source says “\(sourceTitle)”. Is this correct?"
    }

    private func normalizedMetadataTitle(_ title: String) -> String {
        title.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .filter { $0.isLetter || $0.isNumber }
    }

    private func metadataYear(_ value: Any?) -> Int? {
        if let date = value as? Date {
            return Calendar(identifier: .gregorian).component(.year, from: date)
        }
        if let value = value as? Int { return value }
        if let value = value as? String,
           let range = value.range(of: #"\b(?:18|19|20|21)\d{2}\b"#, options: .regularExpression) {
            return Int(value[range])
        }
        return nil
    }

    //MARK: Queue management

    private var scripts: [(command: NSScriptCommand, runID: UUID?)] = []

    func add(script: NSScriptCommand) {
        scripts.append((script, queue.status == .working ? queue.runID : nil))
    }

    private func finishWaitingScripts(runID: UUID?, result: String) {
        let finished = scripts.filter { $0.runID == runID }
        scripts.removeAll { $0.runID == runID }
        // Cocoa requires the command handler to return before its suspended execution resumes.
        DispatchQueue.main.async {
            for waiter in finished { waiter.command.resumeExecution(withResult: result) }
        }
    }

    var status: Queue.Status {
        get {
            return queue.status
        }
    }

    var automationStatus: QueueAutomationStatus {
        let state = queue.automationState
        return .resolve(status: state.status, stopped: state.stopped, startPending: startRequestedAfterLookups)
    }

    var count: Int {
        get {
            return queue.count
        }
    }

    func items(at indexes: IndexSet) -> [QueueItem] {
        return queue.items(at: indexes)
    }

    /// Preserve unattended behavior when a scripting insertion triggers automatic start.
    func performScriptedInsertion(_ insertion: () -> Void) {
        let previous = scriptedInsertionInProgress
        scriptedInsertionInProgress = true
        defer { scriptedInsertionInProgress = previous }
        insertion()
    }

    /// Adds a QueueItem to the queue
    func add(_ item: QueueItem) {
        insert(items: [item], at: IndexSet(integer: IndexSet.Element(queue.count)))
    }

    func add(_ item: QueueItem, applyPreset: Bool) {
        //WHY APPLY PRESET?
        if prefs.optimize {
            item.addAction(QueueOptimizeAction())
        }
        add(item)
    }

    private func add(_ items: [QueueItem], at index: Int) {
        let indexes = IndexSet(integersIn: index ..< (index + items.count))
        insert(items: items, at: indexes)
    }

    /// Adds an array of QueueItem to the queue.
    /// Implements the undo manager.
    func insert(items: [QueueItem], at indexes: IndexSet) {
        if items.isEmpty { return }
        guard let firstIndex = indexes.first else { fatalError() }

        table.beginUpdates()

        // Forward
        var currentIndex = firstIndex
        var currentObjectIndex = 0

        while currentIndex != NSNotFound {
            queue.insert(items[currentObjectIndex], at: currentIndex)
            currentIndex = indexes.integerGreaterThan(currentIndex) ?? NSNotFound
            currentObjectIndex += 1
        }

        table.insertRows(at: indexes, withAnimation: .slideDown)
        table.endUpdates()
        updateState()

        guard let undo = window?.undoManager else { return }

        undo.registerUndo(withTarget: self) { (target) in
            self.remove(at: indexes)
        }

        if undo.isUndoing == false {
            undo.setActionName(NSLocalizedString("Add Queue Item", comment: "Queue -> redo add item."))
        }

    }

    private func remove(at index: Int) {
        remove(at: IndexSet(integer: IndexSet.Element(index)))
    }

    func remove(at indexes: IndexSet) {
        if indexes.isEmpty {
            return
        }

        table.beginUpdates()

        let removedItems = queue.items(at: indexes)
        for item in removedItems {
            let identity = ObjectIdentifier(item)
            item.subtitleLookup.cancel()
            subtitleDownloadTasks[identity]?.cancel()
            subtitleRefreshTasks[identity]?.cancel()
            pendingSubtitleSettings.removeValue(forKey: identity)
        }

        if queue.count > indexes.last! {
            queue.remove(at: indexes)
        }

        table.removeRows(at: indexes, withAnimation: .slideUp)
        if let index = indexes.first, index < queue.count {
            table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        }

        table.endUpdates()
        updateState()

        guard let undo = window?.undoManager else { return }

        undo.registerUndo(withTarget: self) { (target) in
            self.insert(items: removedItems, at: indexes)
        }

        if undo.isUndoing == false {
            undo.setActionName(NSLocalizedString("Remove Queue Item", comment: "Queue -> redo add item."))
        }
    }

    private func move(items: [QueueItem], at index: Int) {
        var currentIndex = index
        var source: [Int] = []
        var dest: [Int] = []

        table.beginUpdates()

        for item in items.reversed() {
            let sourceIndex = queue.index(of: item)
            queue.remove(at: IndexSet(integer: sourceIndex))

            if sourceIndex < currentIndex {
                currentIndex -= 1
            }

            queue.insert(item, at: currentIndex)

            source.append(currentIndex)
            dest.append(sourceIndex)

            table.moveRow(at: sourceIndex, to: currentIndex)
        }

        table.endUpdates()

        guard let undo = window?.undoManager else { return }

        undo.registerUndo(withTarget: self) { (target) in
            self.move(at: source, to: dest)
        }

        if undo.isUndoing == false {
            undo.setActionName(NSLocalizedString("Move Queue Item", comment: "Queue -> move add item."))
        }
    }

    private func move(at source: [Int], to dest: [Int]) {
        var newSource: [Int] = []
        var newDest: [Int] = []

        table.beginUpdates()

        for (sourceIndex, destIndex) in zip(source, dest).reversed() {
            newSource.append(destIndex)
            newDest.append(sourceIndex)

            if let item = queue.items(at: IndexSet(integer: sourceIndex)).first {
                queue.remove(at: IndexSet(integer: sourceIndex))
                queue.insert(item, at: destIndex)

                table.moveRow(at: sourceIndex, to: destIndex)
            }
        }

        table.endUpdates()

        guard let undo = window?.undoManager else { return }

        undo.registerUndo(withTarget: self) { (target) in
            self.move(at: newSource, to: newDest)
        }

        if undo.isUndoing == false {
            undo.setActionName(NSLocalizedString("Move Queue Item", comment: "Queue -> move add item."))
        }
    }

    private func items(contentOf url: URL) -> [QueueItem] {
        var items: [QueueItem] = []
        let supportedFileFormats = MP42FileImporter.supportedFileFormats()

        let value = try? url.resourceValues(forKeys: [URLResourceKey.isDirectoryKey])

        if let isDirectory = value?.isDirectory, isDirectory == true,
            let directoryEnumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [URLResourceKey.nameKey, URLResourceKey.isDirectoryKey], options: [.skipsHiddenFiles], errorHandler: nil) {

            for fileURL in directoryEnumerator {

                guard let fileURL = fileURL as? URL else { continue }
                let fileValue = try? fileURL.resourceValues(forKeys: [URLResourceKey.isDirectoryKey])
                if fileValue?.isDirectory != true, supportedFileFormats.contains(fileURL.pathExtension.lowercased()) {
                    items.append(createItem(url: fileURL))
                }
            }
            items.sort { return $0.fileURL.lastPathComponent.localizedStandardCompare($1.fileURL.lastPathComponent) == ComparisonResult.orderedAscending }
        } else if supportedFileFormats.contains(url.pathExtension.lowercased()) {
            items.append(createItem(url: url))
        }

        return items
    }

    func insert(contentOf urls: [URL], at index: Int) {
        let sorted = urls.sorted(by: { return $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == ComparisonResult.orderedAscending })
        var seenURLs = Set((0..<queue.count).map { queue.item(at: $0).fileURL.standardizedFileURL })
        let result = sorted.flatMap { items(contentOf: $0) }.filter { item in
            seenURLs.insert(item.fileURL.standardizedFileURL).inserted
        }
        add(result, at: index)
    }

    @discardableResult
    func enqueueOpenedFile(_ url: URL) -> Bool {
        let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        let isSupportedFile = MP42FileImporter.supportedFileFormats().contains(url.pathExtension.lowercased())
        guard isDirectory || isSupportedFile else { return false }

        showWindow(self)
        insert(contentOf: [url], at: queue.count)
        return true
    }

    //MARK: Popover delegate

    private func showOutputPopover(for item: QueueItem, row: Int) {
        guard row >= 0, row < queue.count else { return }
        itemPopover?.close()
        table.scrollRowToVisible(row)
        createItemPopover(item)
        itemPopover?.show(relativeTo: table.rect(ofRow: row), of: table, preferredEdge: .maxX)
    }

    /// Creates a popover with a QueueItem
    private func createItemPopover(_ item: QueueItem) {
        let p = NSPopover()

        let view = ItemViewController(item: item, delegate: self)
        p.contentViewController = view
        p.animates = true
        p.behavior = NSPopover.Behavior.semitransient
        p.delegate = self

        itemPopover = p
    }

    func popoverShouldDetach(_ popover: NSPopover) -> Bool {
        return false
    }

    func popoverDidClose(_ notification: Notification) {
        guard let closedPopover = notification.object as? NSPopover
            else { return }

        if itemPopover == closedPopover {
            itemPopover = nil
        }
    }

    //MARK: UI

    /// Updates the count on the app dock icon.
    private func updateDockTile() {
        let count = queue.readyCount + ((queue.status == .working) ? 1 : 0)

        if count > 0 {
            NSApp.dockTile.badgeLabel = "\(count)"
        } else {
            NSApp.dockTile.badgeLabel = nil
        }
    }

    private func activeQueueTextEditor() -> NSTextField? {
        guard let fieldEditor = window?.firstResponder as? NSTextView,
              let editor = fieldEditor.delegate as? NSTextField,
              editor.currentEditor() === fieldEditor,
              [mediaNameEditorIdentifier, yearEditorIdentifier, seasonEditorIdentifier, episodeEditorIdentifier].contains(editor.identifier) else {
            return nil
        }
        return editor
    }

    private func updateUI(indexes: IndexSet) {
        var indexesToReload = indexes
        if let editor = activeQueueTextEditor(), indexesToReload.contains(editor.tag) {
            indexesToReload.remove(editor.tag)
            tableReloadDeferredUntilEditingEnds = true
        }
        if !indexesToReload.isEmpty {
            table.reloadData(forRowIndexes: indexesToReload, columnIndexes: IndexSet(integersIn: 0..<table.numberOfColumns))
        }
        updateState()
    }

    private func updateUI() {
        if activeQueueTextEditor() != nil {
            tableReloadDeferredUntilEditingEnds = true
            updateState()
            return
        }
        table.reloadData()
        updateState()
    }

    private func refreshLookupReadiness() -> Bool {
        var pending = false
        for index in 0..<queue.count {
            let item = queue.item(at: index)
            guard item.status == .ready || item.status == .editing else { continue }
            let identity = ObjectIdentifier(item)
            if pendingSubtitleSettings[identity] != nil,
               subtitleRefreshTasks[identity] == nil,
               (item.status == .ready || subtitleDownloadTasks[identity] != nil) {
                beginSubtitleSettingsRefresh(for: item)
            }
            let metadata = metadataLookupStatuses[identity]
            let busy = item.fileReadinessIndicatorsArePending
                || metadata == .parsing || metadata == .usingAppleIntelligence || metadata == .searching
                || item.subtitleLookup.status == .searching
                || subtitleDownloadItems.contains(identity)
                || subtitleRefreshTasks[identity] != nil || pendingSubtitleSettings[identity] != nil
                || chapterPreparationItems.contains(identity)
            if !busy, item.status == .ready, item.metadataLookupFinished,
               item.selectedParsedMetadataResult?.isConfidentIdentification == true,
               item.needsChapterLookupPreparation {
                item.lookupPreparationPending = true
                chapterPreparationItems.insert(identity)
                let originalStatus = item.status
                item.status = .editing
                Task { @MainActor [weak self, weak item] in
                    guard let self, let item else { return }
                    do {
                        try await Task.detached(priority: .utility) { try item.prepareChapterLookups() }.value
                    } catch {
                        item.recordFailure(error)
                    }
                    if item.status == .editing { item.status = originalStatus }
                    chapterPreparationItems.remove(identity)
                    try? saveToDisk()
                    updateUI()
                }
                pending = true
            } else {
                item.lookupPreparationPending = busy
                pending = pending || busy
            }
        }
        return pending
    }

    private var subtitleWorkIsActive: Bool {
        !subtitleDownloadTasks.isEmpty || !subtitleRefreshTasks.isEmpty || (0..<queue.count).contains { index in
            let item = queue.item(at: index)
            return item.subtitleLookup.status == .searching
                || (item.fileReadinessIndicatorsArePending && !item.subtitleLookup.cancellation.isCancelled
                    && item.actions.contains { $0 is QueueSubtitlesAction })
        }
    }

    private var appleIntelligenceIsActive: Bool {
        (0..<queue.count).contains { index in
            metadataLookupStatuses[ObjectIdentifier(queue.item(at: index))] == .usingAppleIntelligence
        }
    }

    private func updateState() {
        let lookupsPending = refreshLookupReadiness()
        updateRemoveToolbarTooltip()
        if queue.status != .working {
            if appleIntelligenceIsActive {
                statusLabel.stringValue = "Using Apple Intelligence to get file data"
            } else if queue.count == 1 {
                statusLabel.stringValue = NSLocalizedString("1 item in queue", comment: "")
            } else {
                statusLabel.stringValue = String.localizedStringWithFormat(NSLocalizedString("%lu items in queue.", comment: ""), queue.count)
            }
        }
        if let startStopItem = window?.toolbar?.items.first(where: { $0.itemIdentifier == .queueStartStop }) {
            let canStop = queue.status == .working || subtitleWorkIsActive || startRequestedAfterLookups
            if let toolbar = window?.toolbar { toolbarDelegate.setState(working: canStop, toolbar: toolbar) }
            startStopItem.isEnabled = canStop || (queue.readyCount > 0 && !lookupsPending)
        }
        if lookupsPending, queue.status != .working,
           !appleIntelligenceIsActive {
            statusLabel.stringValue = "Waiting for lookups to finish."
        }
        if !lookupsPending, startRequestedAfterLookups, queue.status != .working {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.startRequestedAfterLookups else { return }
                self.start(self)
            }
        }
        updateDockTile()
    }

    @IBAction func start(_ sender: Any?) {
        if sender is NSScriptCommand { unattendedStartRequested = true }
        if queue.status == .working {
            if unattendedStartRequested { queue.start(unattended: true) }
            unattendedStartRequested = false
            return
        }
        for index in 0..<queue.count {
            let item = queue.item(at: index)
            if item.status == .ready, item.subtitleLookup.status == .cancelled {
                item.subtitleLookup.reset()
                let defaults = QueueSubtitleSettings.load()
                let policy = item.subtitleSavePolicy ?? defaults.savePolicy
                item.configureSubtitleSavePolicyIfAbsent(policy)
                pendingSubtitleSettings[ObjectIdentifier(item)] = defaults.applying(policy)
                item.lookupPreparationPending = true
            }
        }
        if refreshLookupReadiness() {
            startRequestedAfterLookups = true
            updateState()
            return
        }
        startRequestedAfterLookups = false
        guard queue.readyCount > 0 else {
            unattendedStartRequested = false
            finishWaitingScripts(runID: nil, result: "No ready items. " + Queue.RunSummary().scriptResult)
            updateState()
            return
        }

        if let toolbar = self.window?.toolbar {
            self.toolbarDelegate.setState(working: true, toolbar: toolbar)
        }
        statusLabel.stringValue = NSLocalizedString("Working.", comment: "Queue -> Working")
        progressBar.isHidden = false
        progressBar.startAnimation(self)

        window?.undoManager?.removeAllActions(withTarget: self)

        queue.start(unattended: unattendedStartRequested)
        unattendedStartRequested = false
        for index in scripts.indices where scripts[index].runID == nil {
            scripts[index].runID = queue.runID
        }
    }

    static func tvHandoffFailureMessage(failures: [URL], attempts: Int) -> String {
        let summary: String
        if failures.count == attempts {
            summary = "All files failed to be added to the TV app."
        } else if failures.count <= 3 {
            summary = failures.count == 1
                ? "The following file failed to be added to the TV app:"
                : "The following files failed to be added to the TV app:"
        } else {
            summary = "Several files failed to be added to the TV app (\(failures.count) of \(attempts))."
        }
        let names = failures.count <= 3 ? "\n\n" + failures.map(\.lastPathComponent).joined(separator: "\n") : ""
        return summary + names + "\n\nThe files were saved successfully. You can add them to the TV app manually."
    }

    private func confirmMetadata(sourceURL: URL, explanation: String) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Process with uncertain metadata?"
        alert.informativeText = "\(sourceURL.lastPathComponent)\n\n\(explanation)\n\nContinue will process this file with its current metadata. Skip This File will leave it unchanged and process the remaining files."
        alert.addButton(withTitle: "Continue")
        alert.addButton(withTitle: "Skip This File")
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func confirmHomeVideo(sourceURL: URL) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Process as Home Video?"
        alert.informativeText = "\(sourceURL.lastPathComponent) has Home Video selected or has no media type. It will be saved and, if enabled, sent to the TV app as Home Video. Continue with this file, or skip it and process the remaining files?"
        alert.addButton(withTitle: "Continue")
        alert.addButton(withTitle: "Skip This File")
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func confirmOverwrite(sourceURL: URL, destinationURL: URL) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = NSLocalizedString("A file already exists at the destination.", comment: "Overwrite confirmation")
        alert.informativeText = "\(destinationURL.lastPathComponent)\n\n" +
            NSLocalizedString("Do you want to replace it?", comment: "Overwrite confirmation")
        alert.addButton(withTitle: NSLocalizedString("Cancel", comment: "Overwrite confirmation"))
        alert.addButton(withTitle: NSLocalizedString("Overwrite", comment: "Overwrite confirmation"))
        return alert.runModal() == .alertSecondButtonReturn
    }

    @IBAction func stop(_ sender: Any?) {
        startRequestedAfterLookups = false
        unattendedStartRequested = false
        if queue.status != .working {
            finishWaitingScripts(runID: nil, result: Queue.RunSummary(stopped: true).scriptResult)
        }
        for index in 0..<queue.count {
            let item = queue.item(at: index)
            guard item.status != .working, item.status != .completed else { continue }
            let identity = ObjectIdentifier(item)
            pendingSubtitleSettings.removeValue(forKey: identity)
            item.subtitleLookup.cancel()
            subtitleDownloadTasks[identity]?.cancel()
            subtitleRefreshTasks[identity]?.cancel()
        }
        queue.stop()
        updateUI()
    }

    @IBAction func toggleStartStop(_ sender: Any?) {
        if queue.status == .working || subtitleWorkIsActive || startRequestedAfterLookups {
            stop(self)
        } else {
            start(self)
        }
    }

    @IBAction func toggleItemsOptions(_ sender: Any?) {
        guard let sender = sender as? NSView else { return }
        let index = table.row(for: sender)
        let item = queue.item(at: index)

        if let p = itemPopover, p.isShown, let controller = p.contentViewController as? ItemViewController, controller.item == item {
            p.close()
            itemPopover = nil
        } else {
            createItemPopover(item)
            itemPopover?.show(relativeTo: sender.bounds, of: sender, preferredEdge: .maxX)
        }
    }

    //MARK: Open

    @IBAction func open(_ sender: Any?) {
        guard let windowForSheet = window else { return }

        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.canChooseDirectories = true

        if #available(macOS 11, *) {
            panel.allowedContentTypes = MP42FileImporter.supportedContentTypes() + [.folder]
        } else {
            panel.allowedFileTypes = MP42FileImporter.supportedFileFormats() + ["public.folder"]
        }

        panel.beginSheetModal(for: windowForSheet) { (response) in
            if response == NSApplication.ModalResponse.OK {
                self.insert(contentOf: panel.urls, at: self.queue.count)
            }
        }
    }

    //MARK: Table View

    func numberOfRows(in tableView: NSTableView) -> Int {
        return queue.count
    }

    private let statusColumn = NSUserInterfaceItemIdentifier(rawValue: "statusColumn")
    private let nameColumn = NSUserInterfaceItemIdentifier(rawValue: "nameColumn")
    private let containerColumn = NSUserInterfaceItemIdentifier(rawValue: "containerColumn")
    private let videoColumn = NSUserInterfaceItemIdentifier(rawValue: "videoColumn")
    private let audioColumn = NSUserInterfaceItemIdentifier(rawValue: "audioColumn")
    private let textColumn = NSUserInterfaceItemIdentifier(rawValue: "textColumn")
    private let detailsReadinessColumn = NSUserInterfaceItemIdentifier(rawValue: "detailsReadinessColumn")
    private let artworkReadinessColumn = NSUserInterfaceItemIdentifier(rawValue: "artworkReadinessColumn")
    private let chapterLookupStatusColumn = NSUserInterfaceItemIdentifier(rawValue: "chapterLookupStatusColumn")
    private let formatColumn = NSUserInterfaceItemIdentifier(rawValue: "formatColumn")
    private let mediaNameColumn = NSUserInterfaceItemIdentifier(rawValue: "mediaNameColumn")
    private let yearColumn = NSUserInterfaceItemIdentifier(rawValue: "yearColumn")
    private let seasonColumn = NSUserInterfaceItemIdentifier(rawValue: "seasonColumn")
    private let episodeColumn = NSUserInterfaceItemIdentifier(rawValue: "episodeColumn")
    private let infoColumn = NSUserInterfaceItemIdentifier(rawValue: "infoColumn")
    private let yearEditorIdentifier = NSUserInterfaceItemIdentifier(rawValue: "yearEditor")
    private let seasonEditorIdentifier = NSUserInterfaceItemIdentifier(rawValue: "seasonEditor")
    private let episodeEditorIdentifier = NSUserInterfaceItemIdentifier(rawValue: "episodeEditor")
    private let mediaNameEditorIdentifier = NSUserInterfaceItemIdentifier(rawValue: "mediaNameEditor")
    private let mediaNameCandidatePopupIdentifier = NSUserInterfaceItemIdentifier(rawValue: "mediaNameCandidatePopup")

    private func setStatusIndicatorImage(
        _ imageView: NSImageView,
        in cell: NSTableCellView,
        image: NSImage?,
        spins: Bool
    ) {
        imageView.image = image

        let spinner: NSProgressIndicator
        if let existingSpinner = cell.subviews.compactMap({ $0 as? NSProgressIndicator }).first {
            spinner = existingSpinner
        } else {
            spinner = NSProgressIndicator(frame: .zero)
            spinner.style = .spinning
            spinner.controlSize = .small
            spinner.isIndeterminate = true
            spinner.isDisplayedWhenStopped = false
            spinner.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(spinner)
            NSLayoutConstraint.activate([
                spinner.centerXAnchor.constraint(equalTo: cell.centerXAnchor),
                spinner.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                spinner.widthAnchor.constraint(equalToConstant: 16),
                spinner.heightAnchor.constraint(equalToConstant: 16)
            ])
        }

        if spins {
            imageView.isHidden = true
            spinner.isHidden = false
            spinner.startAnimation(nil)
        } else {
            spinner.stopAnimation(nil)
            spinner.isHidden = true
            imageView.isHidden = false
        }
    }

    private func queueStatusSymbol(_ name: String) -> NSImage? {
        let configuration = NSImage.SymbolConfiguration(pointSize: 18, weight: .medium)
        return NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration)
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        if tableColumn?.identifier == statusColumn {
            let item = queue.item(at: row)
            guard let cell = tableView.makeView(withIdentifier: statusColumn, owner: self) as? NSTableCellView else {
                return nil
            }

            let statusImage: NSImage?
            let statusDescription: String
            let isSpinning: Bool
            let isUsingAppleIntelligence = metadataLookupStatuses[ObjectIdentifier(item)] == .usingAppleIntelligence
            switch item.status {
            case .ready:
                statusImage = docImg
                statusDescription = isUsingAppleIntelligence ? "Using Apple Intelligence to get file data" : "Idle"
                isSpinning = false
            case .editing:
                statusImage = NSImage(named: "EncodeWorking")
                statusDescription = "Reading"
                isSpinning = true
            case .working:
                statusImage = NSImage(named: "EncodeWorking")
                statusDescription = "Writing"
                isSpinning = true
            case .completed:
                statusImage = queueStatusSymbol("checkmark.circle.fill")
                statusDescription = "Save complete"
                isSpinning = false
            case .failed:
                statusImage = queueStatusSymbol("xmark.circle.fill")
                statusDescription = "Save failed"
                isSpinning = false
            case .cancelled:
                statusImage = queueStatusSymbol("xmark.circle.fill")
                statusDescription = "Save cancelled"
                isSpinning = false
            }

            let indicator: NSImageView
            if let existing = cell.subviews.compactMap({ $0 as? NSImageView }).first {
                indicator = existing
            } else {
                indicator = NSImageView(frame: .zero)
                cell.addSubview(indicator)
            }
            indicator.translatesAutoresizingMaskIntoConstraints = false
            indicator.imageAlignment = .alignCenter
            indicator.imageScaling = .scaleProportionallyDown
            if !isSpinning {
                switch item.status {
                case .completed:
                    indicator.contentTintColor = .systemGreen
                case .failed:
                    indicator.contentTintColor = .systemRed
                case .cancelled:
                    indicator.contentTintColor = .secondaryLabelColor
                default:
                    indicator.contentTintColor = nil
                }
            }
            setStatusIndicatorImage(
                indicator,
                in: cell,
                image: isUsingAppleIntelligence ? nil : statusImage,
                spins: isSpinning || isUsingAppleIntelligence
            )
            indicator.toolTip = statusDescription
            cell.toolTip = statusDescription
            if !cell.constraints.contains(where: { $0.firstItem === indicator && $0.firstAttribute == .centerX }) {
                NSLayoutConstraint.activate([
                    indicator.centerXAnchor.constraint(equalTo: cell.centerXAnchor),
                    indicator.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                    indicator.widthAnchor.constraint(equalToConstant: 18),
                    indicator.heightAnchor.constraint(equalToConstant: 18)
                ])
            }
            return cell
        }
        if tableColumn?.identifier == nameColumn {
            let item = queue.item(at: row)
            let cell = tableView.makeView(withIdentifier: nameColumn, owner: self) as? NSTableCellView
            cell?.textField?.stringValue = item.fileURL.lastPathComponent
            cell?.toolTip = item.fileURL.lastPathComponent
            return cell
        }
        if let columnIdentifier = tableColumn?.identifier,
           [containerColumn, videoColumn, audioColumn, textColumn, detailsReadinessColumn, artworkReadinessColumn].contains(columnIdentifier) {
            let item = queue.item(at: row)
            let cell = tableView.makeView(withIdentifier: columnIdentifier, owner: self) as? NSTableCellView
            guard let cell else { return nil }

            let indicator: NSImageView
            if let existing = cell.subviews.compactMap({ $0 as? NSImageView }).first {
                indicator = existing
            } else {
                indicator = NSImageView(frame: .zero)
                cell.addSubview(indicator)
            }
            indicator.translatesAutoresizingMaskIntoConstraints = false
            indicator.imageAlignment = .alignCenter
            indicator.imageScaling = .scaleProportionallyUpOrDown
            if !cell.constraints.contains(where: { $0.firstItem === indicator && $0.firstAttribute == .centerX }) {
                NSLayoutConstraint.activate([
                    indicator.centerXAnchor.constraint(equalTo: cell.centerXAnchor),
                    indicator.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                    indicator.widthAnchor.constraint(equalToConstant: 18),
                    indicator.heightAnchor.constraint(equalToConstant: 18)
                ])
            }

            let readiness: QueueItem.FormatReadiness
            switch columnIdentifier {
            case containerColumn: readiness = item.containerFormatReadiness
            case videoColumn: readiness = item.videoFormatReadiness
            case audioColumn: readiness = item.audioFormatReadiness
            case textColumn: readiness = item.subtitleFormatReadiness
            case detailsReadinessColumn: readiness = item.detailsReadiness
            default: readiness = item.artworkReadiness
            }
            let lookupStatus = metadataLookupStatuses[ObjectIdentifier(item)] ?? .waiting
            let isLookupStatusColumn = columnIdentifier == detailsReadinessColumn || columnIdentifier == artworkReadinessColumn
            let isPendingInitialRead = isLookupStatusColumn
                ? item.metadataReadinessIndicatorsArePending
                : item.fileReadinessIndicatorsArePending
            if isPendingInitialRead {
                // Startup takes priority over restored selections and cached lookup results.
                indicator.contentTintColor = .secondaryLabelColor
                setStatusIndicatorImage(indicator, in: cell, image: queueStatusSymbol("circle"), spins: false)
            } else if columnIdentifier == textColumn,
                      subtitleDownloadItems.contains(ObjectIdentifier(item)) || subtitleRefreshTasks[ObjectIdentifier(item)] != nil {
                indicator.contentTintColor = nil
                setStatusIndicatorImage(indicator, in: cell, image: nil, spins: true)
            } else if columnIdentifier == textColumn, item.allSelectedSubtitleLanguagesAvailableInFile {
                indicator.contentTintColor = .systemBlue
                setStatusIndicatorImage(indicator, in: cell, image: queueStatusSymbol("checkmark.circle.fill"), spins: false)
            } else if columnIdentifier == textColumn, item.subtitleLookup.hasCurrentSelection(item.availablePendingSubtitles) {
                indicator.contentTintColor = item.hasSelectedSubtitleLanguageInFile ? .systemBlue : .systemGreen
                setStatusIndicatorImage(indicator, in: cell, image: queueStatusSymbol("plus.circle.fill"), spins: false)
            } else if columnIdentifier == textColumn, item.subtitleLookup.status == .searching {
                indicator.contentTintColor = nil
                setStatusIndicatorImage(indicator, in: cell, image: nil, spins: true)
            } else if columnIdentifier == textColumn, readiness == .notApplicable,
                      item.subtitleLookup.status == .found {
                indicator.contentTintColor = .systemGreen
                setStatusIndicatorImage(indicator, in: cell, image: queueStatusSymbol("arrow.down.circle"), spins: false)
            } else if isLookupStatusColumn, lookupStatus == .searching {
                indicator.contentTintColor = nil
                setStatusIndicatorImage(indicator, in: cell, image: nil, spins: true)
            } else if isLookupStatusColumn, lookupStatus == .waiting || lookupStatus == .parsing {
                indicator.contentTintColor = .secondaryLabelColor
                setStatusIndicatorImage(indicator, in: cell, image: queueStatusSymbol("circle"), spins: false)
            } else if columnIdentifier == textColumn && readiness == .notApplicable {
                indicator.contentTintColor = .secondaryLabelColor
                setStatusIndicatorImage(indicator, in: cell, image: queueStatusSymbol("circle"), spins: false)
            } else {
                let defaultSymbolName: String
                switch readiness {
                case .ready:
                    defaultSymbolName = isLookupStatusColumn ? "plus.circle.fill" : "checkmark.circle.fill"
                case .unchanged, .minorIssues:
                    defaultSymbolName = "checkmark.circle.fill"
                case .blocked:
                    defaultSymbolName = "xmark.circle.fill"
                case .notApplicable, .unknown:
                    defaultSymbolName = "circle"
                }
                let symbolName = columnIdentifier == detailsReadinessColumn
                    ? (item.detailsReadinessStatusSymbol ?? defaultSymbolName)
                    : defaultSymbolName
                if readiness == .unknown || readiness == .notApplicable {
                    indicator.contentTintColor = .secondaryLabelColor
                } else if columnIdentifier == detailsReadinessColumn,
                          let detailsStatusColor = item.detailsReadinessStatusColor {
                    indicator.contentTintColor = detailsStatusColor
                } else {
                    indicator.contentTintColor = readiness.color
                }
                setStatusIndicatorImage(indicator, in: cell, image: queueStatusSymbol(symbolName), spins: false)
            }
            let indicatorToolTip: String?
            switch columnIdentifier {
            case containerColumn: indicatorToolTip = item.containerFormatTooltip
            case videoColumn: indicatorToolTip = item.videoFormatTooltip
            case audioColumn: indicatorToolTip = item.audioFormatTooltip
            case textColumn:
                indicatorToolTip = item.subtitleTooltip
            case detailsReadinessColumn:
                indicatorToolTip = item.detailsReadinessTooltip
            default:
                indicatorToolTip = item.artworkReadinessTooltip
            }
            indicator.toolTip = indicatorToolTip
            cell.toolTip = indicatorToolTip
            if columnIdentifier == detailsReadinessColumn || columnIdentifier == artworkReadinessColumn {
                cell.identifier = columnIdentifier
            }
            return cell
        }
        if tableColumn?.identifier == formatColumn {
            let item = queue.item(at: row)
            let cell = tableView.makeView(withIdentifier: formatColumn, owner: self) as? NSTableCellView
            if let cell {
                let popup: NSPopUpButton
                if let existingPopup = cell.subviews.compactMap({ $0 as? NSPopUpButton }).first {
                    popup = existingPopup
                } else {
                    popup = NSPopUpButton(frame: .zero, pullsDown: false)
                    popup.addItem(withTitle: "-")
                    popup.lastItem?.tag = -1
                    popup.lastItem?.isEnabled = false
                    popup.addItems(withTitles: [
                        NSLocalizedString("TV", comment: "Queue media type"),
                        NSLocalizedString("Movie", comment: "Queue media type"),
                        NSLocalizedString("Video", comment: "Queue media type")
                    ])
                    popup.item(at: 1)?.tag = QueueItem.Format.tv.rawValue
                    popup.item(at: 2)?.tag = QueueItem.Format.movie.rawValue
                    popup.item(at: 3)?.tag = QueueItem.Format.video.rawValue
                    popup.autoenablesItems = false
                    popup.target = self
                    popup.action = #selector(changeFormat(_:))
                    popup.sizeToFit()
                    let popupWidth = max(65, ceil(popup.frame.width))
                    if let column = tableView.tableColumn(withIdentifier: formatColumn) {
                        column.width = max(column.minWidth, popupWidth + 4)
                    }
                    popup.translatesAutoresizingMaskIntoConstraints = false
                    cell.addSubview(popup)
                    NSLayoutConstraint.activate([
                        popup.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                        popup.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                        popup.widthAnchor.constraint(equalToConstant: popupWidth)
                    ])
                }
                popup.tag = row
                popup.toolTip = "Select the media type: TV, Movie, or Video."
                cell.toolTip = popup.toolTip
                popup.isEnabled = true
                if item.hasFormat {
                    popup.selectItem(withTag: item.format.rawValue)
                } else {
                    popup.selectItem(withTag: -1)
                }
            }
            return cell
        }
        if tableColumn?.identifier == chapterLookupStatusColumn {
            let item = queue.item(at: row)
            guard let cell = tableView.makeView(withIdentifier: chapterLookupStatusColumn, owner: self) as? NSTableCellView else {
                return nil
            }
            let indicator: NSImageView
            if let existing = cell.subviews.compactMap({ $0 as? NSImageView }).first {
                indicator = existing
            } else {
                indicator = NSImageView(frame: .zero)
                indicator.translatesAutoresizingMaskIntoConstraints = false
                cell.addSubview(indicator)
                NSLayoutConstraint.activate([
                    indicator.centerXAnchor.constraint(equalTo: cell.centerXAnchor),
                    indicator.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                    indicator.widthAnchor.constraint(equalToConstant: 18),
                    indicator.heightAnchor.constraint(equalToConstant: 18)
                ])
            }
            let onlineChapterLookupEnabled = item.actions.contains { $0 is QueueOnlineChapterNamesAction }
            if item.fileReadinessIndicatorsArePending {
                setStatusIndicatorImage(indicator, in: cell, image: queueStatusSymbol("circle"), spins: false)
                indicator.contentTintColor = .secondaryLabelColor
                indicator.toolTip = onlineChapterLookupEnabled
                    ? "Chapter lookup has not completed. Double click to edit."
                    : "Chapter information is still being read from the file."
                cell.toolTip = indicator.toolTip
                return cell
            }
            let quality = item.chapterNameQuality
            let lookupOutcome = item.chapterLookupOutcome
            if quality == .high, let change = item.appliedOnlineChapterChange {
                let parts = change.split(separator: ":", maxSplits: 1).map(String.init)
                let service = parts.count > 1 ? parts[1] : "the chapter service"
                indicator.image = queueStatusSymbol("plus.circle.fill")
                indicator.contentTintColor = parts.first == "names" ? .systemBlue : .systemGreen
                let description = parts.first == "names"
                    ? "Chapters are already in the file but have generic names. Good names were found on \(service), and will be used."
                    : "Chapters were found on \(service) and will be added."
                indicator.toolTip = description + " Double click to edit."
                cell.toolTip = indicator.toolTip
                return cell
            }
            switch lookupOutcome {
            case .searching:
                indicator.image = queueStatusSymbol("arrow.triangle.2.circlepath")
                indicator.contentTintColor = .systemBlue
            case .notChecked, .found, .notFound, .failed:
                if quality == .medium {
                    indicator.image = queueStatusSymbol("questionmark.circle.fill")
                } else {
                    indicator.image = quality == .high || lookupOutcome == .found
                        ? queueStatusSymbol("checkmark.circle.fill")
                        : queueStatusSymbol("circle")
                }
                switch quality {
                case .none:
                    indicator.contentTintColor = lookupOutcome == .found ? .systemBlue : .secondaryLabelColor
                case .medium:
                    indicator.contentTintColor = .systemBlue
                case .high:
                    indicator.contentTintColor = .systemBlue
                }
            }
            let tooltip: String
            switch quality {
            case .none:
                tooltip = "No chapters are present in the file"
            case .medium:
                tooltip = "Chapter information was found in the file, but it appears generic"
            case .high:
                tooltip = "Chapters are already present in the file with descriptive names"
            }
            let lookupDescription: String?
            if lookupOutcome == .notChecked && !onlineChapterLookupEnabled {
                lookupDescription = nil
            } else if lookupOutcome == .notChecked && quality == .high {
                lookupDescription = "Online chapter lookup is skipped when descriptive chapter names are already present"
            } else {
                switch lookupOutcome {
                case .notChecked:
                    lookupDescription = "Online chapter lookup has not completed"
                case .searching:
                    lookupDescription = "Online chapter lookup is in progress"
                case .found:
                    lookupDescription = "Chapters were found online"
                case .notFound:
                    lookupDescription = "Online chapter lookup found no strong match"
                case .failed:
                    lookupDescription = "Online chapter lookup failed"
                }
            }
            let fullTooltip = ([tooltip, lookupDescription, "Double click to edit"]
                .compactMap { $0 }
                .joined(separator: ". ")) + "."
            indicator.toolTip = fullTooltip
            cell.toolTip = fullTooltip
            return cell
        }
        if tableColumn?.identifier == mediaNameColumn {
            let item = queue.item(at: row)
            guard let cell = tableView.makeView(withIdentifier: mediaNameColumn, owner: self) as? NSTableCellView else { return nil }
            if item.selectedParsedMetadataResult?.collector == .embeddedFile,
               item.selectedParsedMetadataResult?.mediaType == .tv,
               let episodeTitle = item.embeddedEpisodeTitleForComparison {
                let comparison = item.detailsReadinessTooltip.contains("Episode name differs")
                    ? "Online information differs from the episode name in the file. See the ? status for details."
                    : (item.metadataLookupFinished ? "Online information has been checked against this value." : "Online information is still being checked against this value.")
                cell.toolTip = "Episode name “\(episodeTitle)” came from embedded file metadata. \(comparison) Choose another identification or select Edit to enter a title."
            } else {
                cell.toolTip = "Choose a title from the identification results or select Edit to enter one."
            }
            if item.isEditingMediaName {
                cell.subviews.compactMap { $0 as? NSPopUpButton }.forEach { $0.removeFromSuperview() }
                configureTextEditor(in: cell, identifier: mediaNameEditorIdentifier, row: row, value: item.mediaName, isEditable: true)
            } else {
                cell.subviews.compactMap { $0 as? NSTextField }
                    .filter { $0.identifier == mediaNameEditorIdentifier }
                    .forEach { $0.removeFromSuperview() }
                configureFilenameCandidatePopup(in: cell, item: item, row: row)
            }
            return cell
        }
        if tableColumn?.identifier == yearColumn {
            let item = queue.item(at: row)
            guard let cell = tableView.makeView(withIdentifier: yearColumn, owner: self) as? NSTableCellView else { return nil }
            configureNumberEditor(in: cell, identifier: yearEditorIdentifier, row: row, value: item.yearNumber, isEditable: true)
            cell.toolTip = "Release year identified from the media or editable here."
            cell.subviews.compactMap { $0 as? NSTextField }.first?.toolTip = cell.toolTip
            return cell
        }
        if tableColumn?.identifier == seasonColumn {
            let item = queue.item(at: row)
            guard let cell = tableView.makeView(withIdentifier: seasonColumn, owner: self) as? NSTableCellView else { return nil }
            configureNumberEditor(in: cell, identifier: seasonEditorIdentifier, row: row, value: item.seasonNumber, isEditable: item.format == .tv)
            cell.toolTip = "TV season number. Editable when the type is TV."
            cell.subviews.compactMap { $0 as? NSTextField }.first?.toolTip = cell.toolTip
            return cell
        }
        if tableColumn?.identifier == episodeColumn {
            let item = queue.item(at: row)
            guard let cell = tableView.makeView(withIdentifier: episodeColumn, owner: self) as? NSTableCellView else { return nil }
            configureNumberEditor(in: cell, identifier: episodeEditorIdentifier, row: row, value: item.episodeNumber, isEditable: item.format == .tv)
            cell.toolTip = "TV episode number. Editable when the type is TV."
            cell.subviews.compactMap { $0 as? NSTextField }.first?.toolTip = cell.toolTip
            return cell
        }
        if tableColumn?.identifier == infoColumn {
            let cell = tableView.makeView(withIdentifier: infoColumn, owner: self)
            cell?.toolTip = "Show details and actions, or open the full editor."
            return cell
        }
        return nil
    }

    private func configureFilenameCandidatePopup(in cell: NSTableCellView, item: QueueItem, row: Int) {
        let popup: NSPopUpButton
        if let existingPopup = cell.subviews.compactMap({ $0 as? NSPopUpButton }).first {
            popup = existingPopup
        } else {
            popup = NSPopUpButton(frame: .zero, pullsDown: false)
            popup.identifier = mediaNameCandidatePopupIdentifier
            popup.target = self
            popup.action = #selector(selectFilenameCandidate(_:))
            popup.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(popup)
            NSLayoutConstraint.activate([
                popup.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                popup.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
                popup.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                popup.heightAnchor.constraint(equalToConstant: 20)
            ])
        }

        popup.tag = row
        popup.toolTip = "Choose the identified TV show or movie title, or select Edit to enter a title."
        cell.toolTip = popup.toolTip
        Self.populateFilenameCandidatePopup(popup, item: item)
    }

    static func populateFilenameCandidatePopup(_ popup: NSPopUpButton, item: QueueItem) {
        popup.autoenablesItems = false
        popup.removeAllItems()
        popup.select(nil)

        if !item.hasHighConfidenceParsedMetadata {
            let placeholder = NSMenuItem(title: "None", action: nil, keyEquivalent: "")
            placeholder.tag = -1
            placeholder.isEnabled = false
            popup.menu?.addItem(placeholder)
        }

        var displayedCandidates: [ParsedMediaMetadata] = []
        for index in 0..<item.parsedMetadataResultCount {
            guard let candidate = item.parsedMetadataResult(at: index),
                  candidate.isSelectableCandidate && (!item.hasHighConfidenceParsedMetadata || candidate.confidence == .high) else {
                continue
            }
            // Candidates are ranked by confidence and source trust. Show the first
            // matching identification, while retaining every parser result internally.
            guard !displayedCandidates.contains(where: { sameDisplayedIdentification($0, candidate) }) else { continue }
            displayedCandidates.append(candidate)
            let menuItem = NSMenuItem(title: item.metadataCandidateDisplayTitle(at: index), action: nil, keyEquivalent: "")
            menuItem.tag = index
            popup.menu?.addItem(menuItem)
        }

        let hasDisplayedName = displayedCandidates.contains {
            $0.title?.localizedCaseInsensitiveCompare(item.mediaName) == .orderedSame
        }
        if !item.mediaName.isEmpty && !hasDisplayedName {
            let currentName = NSMenuItem(title: item.mediaName, action: nil, keyEquivalent: "")
            currentName.tag = -3
            popup.menu?.addItem(currentName)
        }

        popup.menu?.addItem(.separator())
        let editItem = NSMenuItem(title: "Edit…", action: nil, keyEquivalent: "")
        editItem.tag = -2
        popup.menu?.addItem(editItem)

        if let selectedIndex = item.selectedMetadataResultIndex,
           let selected = item.parsedMetadataResult(at: selectedIndex),
           (item.mediaName.isEmpty || selected.title?.localizedCaseInsensitiveCompare(item.mediaName) == .orderedSame),
           let menuItem = popup.itemArray.first(where: { $0.tag == selectedIndex }) {
            popup.select(menuItem)
        } else if let matchingCandidate = (0..<item.parsedMetadataResultCount).first(where: { index in
            item.parsedMetadataResult(at: index)?.title?.localizedCaseInsensitiveCompare(item.mediaName) == .orderedSame &&
                popup.itemArray.contains(where: { $0.tag == index })
        }), let menuItem = popup.itemArray.first(where: { $0.tag == matchingCandidate }) {
            popup.select(menuItem)
        } else if let currentName = popup.itemArray.first(where: { $0.tag == -3 }) {
            popup.select(currentName)
        } else if !item.hasHighConfidenceParsedMetadata,
                  let placeholder = popup.itemArray.first(where: { $0.tag == -1 }) {
            popup.select(placeholder)
        } else if let firstCandidate = popup.itemArray.first(where: { $0.tag >= 0 }) {
            popup.select(firstCandidate)
        }
    }

    private static func sameDisplayedIdentification(_ first: ParsedMediaMetadata, _ second: ParsedMediaMetadata) -> Bool {
        func normalizedTitle(_ title: String?) -> String {
            (title ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
                .folding(options: [.caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        }
        func agrees<T: Equatable>(_ first: T?, _ second: T?) -> Bool {
            first == nil || second == nil || first == second
        }
        return normalizedTitle(first.title) == normalizedTitle(second.title)
            && first.mediaType == second.mediaType
            && agrees(first.year, second.year)
            && agrees(first.season, second.season)
            && agrees(first.episode, second.episode)
            && agrees(first.imdbID, second.imdbID)
            && agrees(first.tmdbID, second.tmdbID)
            && agrees(first.tvdbID, second.tvdbID)
    }

    @objc private func selectFilenameCandidate(_ sender: NSPopUpButton) {
        guard sender.tag >= 0, sender.tag < queue.count else { return }
        let item = queue.item(at: sender.tag)

        switch sender.selectedTag() {
        case -2:
            beginEditingMediaName(for: sender.tag)
        case -3, -1:
            return
        default:
            item.selectParsedMetadataResult(at: sender.selectedTag())
            subtitleDownloadTasks[ObjectIdentifier(item)]?.cancel()
            item.setPendingSubtitle(nil)
            item.subtitleLookup.reset()
            item.embeddedSubtitleQuery = nil
            if let candidate = item.selectedParsedMetadataResult {
                metadataLookupStatuses[ObjectIdentifier(item)] = .searching
                lookupMetadataCandidates(for: item, candidates: [candidate], isManualLookup: false)
            }
            updateUI(indexes: IndexSet(integer: sender.tag))
            try? saveToDisk()
        }
    }

    private func beginEditingMediaName(for row: Int) {
        guard row >= 0, row < queue.count else { return }
        queue.item(at: row).beginMediaNameEditing()
        updateUI(indexes: IndexSet(integer: row))
        DispatchQueue.main.async { [weak self] in
            guard let self,
                  let column = self.table.tableColumns.firstIndex(where: { $0.identifier == self.mediaNameColumn }),
                  let cell = self.table.view(atColumn: column, row: row, makeIfNecessary: true) as? NSTableCellView,
                  let editor = cell.subviews.compactMap({ $0 as? NSTextField })
                    .first(where: { $0.identifier == self.mediaNameEditorIdentifier }) else {
                return
            }
            self.window?.makeFirstResponder(editor)
        }
    }

    private func configureNumberEditor(in cell: NSTableCellView, identifier: NSUserInterfaceItemIdentifier, row: Int, value: Int?, isEditable: Bool) {
        let editor: NSTextField
        if let existingEditor = cell.subviews.compactMap({ $0 as? NSTextField }).first {
            editor = existingEditor
        } else {
            editor = NSTextField(frame: .zero)
            editor.identifier = identifier
            editor.alignment = .center
            editor.isBordered = false
            editor.drawsBackground = false
            editor.delegate = self
            editor.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(editor)
            NSLayoutConstraint.activate([
                editor.centerXAnchor.constraint(equalTo: cell.centerXAnchor),
                editor.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                editor.widthAnchor.constraint(equalToConstant: 48),
                editor.heightAnchor.constraint(equalToConstant: 18)
            ])
        }

        editor.tag = row
        if editor.currentEditor() == nil {
            editor.stringValue = value.map(String.init) ?? ""
        }
        editor.isEditable = isEditable
        editor.isSelectable = isEditable
    }

    private func configureTextEditor(in cell: NSTableCellView, identifier: NSUserInterfaceItemIdentifier, row: Int, value: String, isEditable: Bool) {
        let editor: NSTextField
        if let existingEditor = cell.subviews.compactMap({ $0 as? NSTextField }).first {
            editor = existingEditor
        } else {
            editor = NSTextField(frame: .zero)
            editor.identifier = identifier
            editor.alignment = .left
            editor.isBordered = false
            editor.drawsBackground = false
            editor.delegate = self
            editor.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(editor)
            NSLayoutConstraint.activate([
                editor.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 6),
                editor.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -6),
                editor.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                editor.heightAnchor.constraint(equalToConstant: 18)
            ])
        }

        editor.tag = row
        if editor.currentEditor() == nil {
            editor.stringValue = value
        }
        editor.isEditable = isEditable
        editor.isSelectable = true
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard let editor = notification.object as? NSTextField,
              editor.tag >= 0,
              editor.tag < queue.count else { return }
        defer {
            if tableReloadDeferredUntilEditingEnds {
                tableReloadDeferredUntilEditingEnds = false
                table.reloadData()
            }
        }

        if editor.identifier == mediaNameEditorIdentifier {
            let item = queue.item(at: editor.tag)
            if item.finishMediaNameEditing(with: editor.stringValue) {
                scheduleManualMetadataLookup(for: item)
            }
            updateUI(indexes: IndexSet(integer: editor.tag))
            try? saveToDisk()
            return
        }

        let trimmedValue = editor.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let number = trimmedValue.isEmpty ? nil : Int(trimmedValue)
        guard trimmedValue.isEmpty || number != nil else { return }

        let item = queue.item(at: editor.tag)
        item.markMetadataAsManuallyEdited()
        if editor.identifier == yearEditorIdentifier {
            item.yearNumber = number
            item.refreshManualMetadataCandidate()
            scheduleManualMetadataLookup(for: item)
            updateUI(indexes: IndexSet(integer: editor.tag))
            try? saveToDisk()
            return
        }

        guard item.format == .tv else { return }
        if editor.identifier == seasonEditorIdentifier {
            item.seasonNumber = number
        } else if editor.identifier == episodeEditorIdentifier {
            item.episodeNumber = number
        } else {
            return
        }

        item.refreshManualMetadataCandidate()
        scheduleManualMetadataLookup(for: item)
        updateUI(indexes: IndexSet(integer: editor.tag))
        try? saveToDisk()
    }

    @IBAction func changeFormat(_ sender: NSPopUpButton) {
        guard sender.tag >= 0, sender.tag < queue.count,
              let format = QueueItem.Format(rawValue: sender.selectedTag()) else { return }

        let item = queue.item(at: sender.tag)
        item.setFormatManually(format)
        scheduleManualMetadataLookup(for: item)
        updateUI(indexes: IndexSet(integer: sender.tag))
        try? saveToDisk()
    }

    func deleteSelection(in tableView: NSTableView) {
        var rowIndexes = tableView.selectedRowIndexes
        let clickedRow = tableView.clickedRow

        if clickedRow != -1 && rowIndexes.contains(clickedRow) == false {
            rowIndexes.removeAll()
            rowIndexes.insert(clickedRow)
        }

        let items = queue.items(at: rowIndexes)

        for item in items where item.status == .working {
            rowIndexes.remove(IndexSet.Element(queue.index(of: item)))
        }

        if rowIndexes.isEmpty == false {
            remove(at: rowIndexes)
        }
    }

    @IBAction func edit(_ sender: Any?) {
        let clickedRow = table.clickedRow
        if clickedRow > -1 {
            let item = queue.item(at: clickedRow)
            edit(item: item)
        }
    }

    @objc private func handleQueueDoubleClick(_ sender: Any?) {
        let row = table.clickedRow
        let column = table.clickedColumn
        guard row >= 0, row < queue.count,
              column >= 0, column < table.tableColumns.count else { return }

        let item = queue.item(at: row)
        switch table.tableColumns[column].identifier {
        case mediaNameColumn:
            beginEditingMediaName(for: row)
        case detailsReadinessColumn:
            showMetadataPane(for: item)
        case textColumn:
            showSubtitleLookup(for: item)
        case artworkReadinessColumn:
            showArtworkChooser(for: item)
        case chapterLookupStatusColumn:
            showChapterEditor(for: item)
        default:
            break
        }
    }

    private func showArtworkChooser(for item: QueueItem) {
        let candidate: ParsedMediaMetadata
        switch item.format {
        case .movie:
            guard !item.mediaName.isEmpty else { return }
            candidate = ParsedMediaMetadata(
                originalFilename: item.fileURL.lastPathComponent,
                title: item.mediaName,
                mediaType: .movie,
                year: item.yearNumber,
                season: nil,
                episode: nil,
                confidence: .high,
                collector: .appleIntelligence
            )
        case .tv:
            guard !item.mediaName.isEmpty else { return }
            candidate = ParsedMediaMetadata(
                originalFilename: item.fileURL.lastPathComponent,
                title: item.mediaName,
                mediaType: .tv,
                year: item.yearNumber,
                season: item.seasonNumber,
                episode: item.episodeNumber,
                confidence: .high,
                collector: .appleIntelligence
            )
        case .video:
            return
        }

        guard let parentWindow = window else { return }
        let originalStatus = item.status
        artworkSearchOriginalStatus = originalStatus
        artworkSearchItem = item
        item.status = .editing
        let row = queue.index(of: item)
        if row >= 0 { updateUI(indexes: IndexSet(integer: row)) }
        let sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 560),
                             styleMask: [.titled, .closable], backing: .buffered, defer: false)
        sheet.isReleasedWhenClosed = false
        sheet.title = "Choose Artwork"
        sheet.contentViewController = metadataLoadingController(message: "Searching for artwork…", size: NSSize(width: 760, height: 560))
        sheet.delegate = self
        artworkSearchSheet = sheet
        parentWindow.beginSheet(sheet)

        DispatchQueue.global(qos: .userInitiated).async { [weak self, weak item] in
            guard let self, let item else { return }
            let isMovie = candidate.mediaType == .movie
            let provider = MetadataSearch.service(name: isMovie ? self.prefs.movieProvider : self.prefs.tvShowProvider)
            let language = isMovie ? self.prefs.movieProviderLanguage : self.prefs.tvShowProviderLanguage
            let search: MetadataSearch
            if isMovie {
                search = .movieSeach(service: provider, movie: candidate.title ?? "", language: language)
            } else {
                search = .tvSearch(service: provider,
                                   tvShow: candidate.title ?? "",
                                   season: candidate.season,
                                   episode: candidate.episode,
                                   year: candidate.year,
                                   language: language)
            }

            var results: [MetadataResult] = []
            _ = search.search { results = $0 }.run()
            guard let found = results.max(by: {
                self.metadataMatchScore($0, candidate: candidate) < self.metadataMatchScore($1, candidate: candidate)
            }) else {
                DispatchQueue.main.async {
                    guard self.artworkSearchItem === item,
                          let sheet = self.artworkSearchSheet else { return }
                    sheet.contentViewController = self.metadataLoadingController(
                        message: "No artwork was found for this title.",
                        size: NSSize(width: 760, height: 560),
                        showsSpinner: false,
                        closeButton: true
                    )
                }
                return
            }
            var loadedResult = found
            _ = search.loadAdditionalMetadata(found) { loadedResult = $0 }.run()

            DispatchQueue.main.async {
                guard self.artworkSearchItem === item,
                      let sheet = self.artworkSearchSheet else { return }
                sheet.contentViewController = ArtworkSelectorController(metadata: loadedResult, delegate: self)
                sheet.setContentSize(NSSize(width: 760, height: 560))
            }
        }
    }

    private func showChapterEditor(for item: QueueItem) {
        guard item.status != .working, item.status != .editing else { return }
        if let existingWindow = chapterEditorWindow {
            existingWindow.makeKeyAndOrderFront(self)
            return
        }

        let originalStatus = item.status
        chapterEditorOriginalStatus = originalStatus
        chapterEditorCancelled = false
        chapterEditorItem = item
        item.status = .editing
        let row = queue.index(of: item)
        if row >= 0 { updateUI(indexes: IndexSet(integer: row)) }

        let editorWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 420),
                                    styleMask: [.titled, .closable, .resizable],
                                    backing: .buffered,
                                    defer: false)
        editorWindow.isReleasedWhenClosed = false
        editorWindow.title = "Chapters"
        editorWindow.contentViewController = metadataLoadingController(message: "Preparing chapter editor…", size: NSSize(width: 600, height: 420))
        editorWindow.delegate = self
        chapterEditorWindow = editorWindow
        guard let parentWindow = window else { return }
        parentWindow.beginSheet(editorWindow)

        DispatchQueue.global(qos: .userInitiated).async { [weak self, weak item] in
            guard let self, let item else { return }
            do {
                try item.prepare(runActions: originalStatus != .completed)
                DispatchQueue.main.async {
                    guard self.chapterEditorItem === item,
                          let editorWindow = self.chapterEditorWindow else { return }
                    guard let track = item.chapterTrackForEditing() else {
                        editorWindow.contentViewController = self.metadataLoadingController(
                            message: "No chapter track is available for this file.",
                            size: NSSize(width: 600, height: 420),
                            showsSpinner: false,
                            closeButton: true
                        )
                        return
                    }
                    self.chapterEditorOriginalValues = track.chapters.map { (Double($0.timestamp), $0.title) }
                    let editingTrack = MP42ChapterTrack()
                    editingTrack.name = track.name
                    editingTrack.language = track.language
                    editingTrack.isEnabled = track.isEnabled
                    for chapter in track.chapters {
                        let copiedChapter = MP42TextSample()
                        copiedChapter.timestamp = chapter.timestamp
                        copiedChapter.title = chapter.title
                        copiedChapter.image = chapter.image
                        editingTrack.addChapter(copiedChapter)
                    }
                    let controller = ChapterViewController(track: editingTrack)
                    let itemReference = WeakReference(item)
                    controller.onInsertDefaultChapters = { [weak controller] in
                        guard let controller, let item = itemReference.value, let file = item.mp4File else { return }
                        let interval = UserDefaults.standard.integer(forKey: "SBQueueDefaultChapterInterval") * 60 * 1000
                        guard interval > 0 else { return }
                        for (index, timestamp) in stride(from: 0, to: file.duration, by: interval).enumerated() {
                            controller.track.addChapter("Chapter \(index + 1)", timestamp: UInt64(timestamp))
                        }
                    }
                    editorWindow.contentViewController = self.editorContentController(
                        controller,
                        size: NSSize(width: 600, height: 420),
                        cancel: #selector(self.cancelChapterEditor(_:)),
                        configureDoneButton: { [weak controller] button in
                            controller?.onChapterContentChanged = { [weak button] in button?.isEnabled = true }
                        }
                    )
                    editorWindow.setContentSize(NSSize(width: 600, height: 420))
                }
            } catch {
                DispatchQueue.main.async {
                    guard self.chapterEditorItem === item else { return }
                    let loadingWindow = self.chapterEditorWindow
                    self.chapterEditorWindow = nil
                    loadingWindow?.close()
                    item.status = originalStatus
                    self.chapterEditorItem = nil
                    self.chapterEditorOriginalStatus = nil
                    self.chapterEditorOriginalValues = []
                    let row = self.queue.index(of: item)
                    if row >= 0 { self.updateUI(indexes: IndexSet(integer: row)) }
                    self.presentError(error)
                }
            }
        }
    }

    private func showMetadataPane(for item: QueueItem) {
        let editorStart = Date()
        if let existingWindow = metadataEditorWindow {
            existingWindow.makeKeyAndOrderFront(self)
            return
        }
        guard item.status != .working, item.status != .editing else { return }

        let originalStatus = item.status
        metadataEditorOriginalStatus = originalStatus
        metadataEditorCancelled = false
        metadataEditorItem = item
        item.status = .editing
        let row = queue.index(of: item)
        if row >= 0 { updateUI(indexes: IndexSet(integer: row)) }

        let editorWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 825, height: 675),
                                    styleMask: [.titled, .closable, .resizable],
                                    backing: .buffered,
                                    defer: false)
        // This ARC-managed window is retained by metadataEditorWindow; prevent NSWindow from releasing itself on close.
        editorWindow.isReleasedWhenClosed = false
        editorWindow.title = "Metadata"
        editorWindow.contentViewController = metadataLoadingController(message: "Reading media metadata…", size: NSSize(width: 825, height: 675))
        editorWindow.delegate = self
        metadataEditorWindow = editorWindow
        guard let parentWindow = window else { return }
        parentWindow.beginSheet(editorWindow)

        DispatchQueue.global(qos: .userInitiated).async { [weak self, weak item] in
            guard let self, let item else { return }
            do {
                try item.prepare(runActions: originalStatus != .completed)
                print("[Moover Metadata Timing] \(item.fileURL.lastPathComponent): preparation finished after \(String(format: "%.2f", Date().timeIntervalSince(editorStart)))s")
                DispatchQueue.main.async {
                    guard self.metadataEditorItem === item,
                          let file = item.mp4File,
                          let editorWindow = self.metadataEditorWindow else { return }
                    if let fetchedMetadata = item.takeFetchedMetadataForEditor() {
                        file.metadata.merge(fetchedMetadata, overwrite: item.metadataPreferencesSnapshot?.overwriteExistingAnnotations ?? MetadataPrefs.overwriteExistingAnnotations)
                    }
                    let metadataController = MovieViewController(mp4: file, metadata: file.metadata.copy() as! MP42Metadata, metadataOnly: true)
                    editorWindow.contentViewController = self.editorContentController(
                        metadataController,
                        size: NSSize(width: 825, height: 675),
                        cancel: #selector(self.cancelMetadataEditor(_:)),
                        buttonsAtTop: false,
                        configureDoneButton: { [weak metadataController] button in
                            button.isEnabled = metadataController?.hasMetadataChanges ?? false
                            metadataController?.onMetadataChanged = { [weak button] in button?.isEnabled = true }
                        }
                    )
                    print("[Moover Metadata Timing] \(item.fileURL.lastPathComponent): editor loaded after \(String(format: "%.2f", Date().timeIntervalSince(editorStart)))s")
                    // Assigning a content view controller sizes the window to the nib's original 769×184 view.
                    editorWindow.setContentSize(NSSize(width: 825, height: 675))
                }
            } catch {
                DispatchQueue.main.async {
                    guard self.metadataEditorItem === item else { return }
                    let loadingWindow = self.metadataEditorWindow
                    if let loadingWindow { self.window?.removeChildWindow(loadingWindow) }
                    self.metadataEditorWindow = nil
                    loadingWindow?.close()
                    item.status = originalStatus
                    self.metadataEditorItem = nil
                    self.metadataEditorOriginalStatus = nil
                    let row = self.queue.index(of: item)
                    if row >= 0 { self.updateUI(indexes: IndexSet(integer: row)) }
                    self.presentError(error)
                }
            }
        }
    }

    private func editorContentController(
        _ editor: NSViewController,
        size: NSSize,
        cancel: Selector,
        buttonsAtTop: Bool = false,
        configureDoneButton: ((NSButton) -> Void)? = nil
    ) -> NSViewController {
        let container = NSViewController()
        let root = NSView(frame: NSRect(origin: .zero, size: size))
        let actionRowHeight: CGFloat = 44
        let editorView = editor.view
        let editorY = buttonsAtTop ? 0 : actionRowHeight
        editorView.frame = NSRect(x: 0, y: editorY, width: size.width, height: size.height - actionRowHeight)
        editorView.autoresizingMask = [.width, .height]
        root.addSubview(editorView)
        container.addChild(editor)

        let cancelButton = NSButton(title: "Cancel", target: self, action: cancel)
        cancelButton.bezelStyle = .rounded
        cancelButton.keyEquivalent = "\u{1b}"
        root.addSubview(cancelButton)

        let doneButton = NSButton(title: "Done", target: self, action: #selector(finishActiveEditor(_:)))
        doneButton.isEnabled = false
        doneButton.bezelStyle = .rounded
        doneButton.keyEquivalent = "\r"
        root.addSubview(doneButton)
        let buttonY = buttonsAtTop ? size.height - 36 : 8
        cancelButton.frame = NSRect(x: size.width - 184, y: buttonY, width: 80, height: 28)
        cancelButton.autoresizingMask = buttonsAtTop ? [.minXMargin, .minYMargin] : [.minXMargin, .maxYMargin]
        doneButton.frame = NSRect(x: size.width - 96, y: buttonY, width: 76, height: 28)
        doneButton.autoresizingMask = buttonsAtTop ? [.minXMargin, .minYMargin] : [.minXMargin, .maxYMargin]
        configureDoneButton?(doneButton)
        container.view = root
        return container
    }

    @objc private func cancelChapterEditor(_ sender: Any?) {
        chapterEditorCancelled = true
        finishActiveEditor(sender)
    }

    @objc private func cancelMetadataEditor(_ sender: Any?) {
        metadataEditorCancelled = true
        finishActiveEditor(sender)
    }

    @objc private func finishActiveEditor(_ sender: Any?) {
        if let sheet = chapterEditorWindow, let parent = sheet.sheetParent {
            _ = sheet.makeFirstResponder(nil)
            parent.endSheet(sheet)
            sheet.close()
        } else if let sheet = metadataEditorWindow, let parent = sheet.sheetParent {
            _ = sheet.makeFirstResponder(nil)
            parent.endSheet(sheet)
            sheet.close()
        }
    }

    private static func replaceMetadata(_ target: MP42Metadata, with source: MP42Metadata) {
        target.removeItems(target.items)
        target.removeAllQuickTimeSourceMetadata()
        target.removeAllFreeformMetadata()
        for item in source.items {
            target.addItem(item.copy() as! MP42MetadataItem)
        }
        target.freeformItems = source.freeformItems
    }

    private func metadataLoadingController(
        message: String,
        size: NSSize,
        showsSpinner: Bool = true,
        closeButton: Bool = false
    ) -> NSViewController {
        let controller = NSViewController()
        let loadingView = NSView(frame: NSRect(origin: .zero, size: size))
        let label = NSTextField(labelWithString: message)
        label.alignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        loadingView.addSubview(label)

        if showsSpinner {
            let spinner = NSProgressIndicator(frame: .zero)
            spinner.style = .spinning
            spinner.controlSize = .regular
            spinner.isDisplayedWhenStopped = false
            spinner.translatesAutoresizingMaskIntoConstraints = false
            spinner.startAnimation(nil)
            loadingView.addSubview(spinner)
            NSLayoutConstraint.activate([
                spinner.centerXAnchor.constraint(equalTo: loadingView.centerXAnchor),
                spinner.centerYAnchor.constraint(equalTo: loadingView.centerYAnchor, constant: -16),
                label.centerXAnchor.constraint(equalTo: loadingView.centerXAnchor),
                label.topAnchor.constraint(equalTo: spinner.bottomAnchor, constant: 12)
            ])
        } else {
            label.centerXAnchor.constraint(equalTo: loadingView.centerXAnchor).isActive = true
            label.centerYAnchor.constraint(equalTo: loadingView.centerYAnchor).isActive = true
        }

        if closeButton {
            let button = NSButton(title: "Close", target: self, action: #selector(closeActiveSheet(_:)))
            button.bezelStyle = .rounded
            button.translatesAutoresizingMaskIntoConstraints = false
            loadingView.addSubview(button)
            NSLayoutConstraint.activate([
                button.centerXAnchor.constraint(equalTo: loadingView.centerXAnchor),
                button.bottomAnchor.constraint(equalTo: loadingView.bottomAnchor, constant: -20),
                button.widthAnchor.constraint(greaterThanOrEqualToConstant: 80)
            ])
        }
        controller.view = loadingView
        return controller
    }

    @objc private func closeActiveSheet(_ sender: Any?) {
        guard let sheet = window?.attachedSheet, let parent = window else { return }
        parent.endSheet(sheet)
        sheet.close()
    }

    func didAddArtworks(metadata: MetadataResult) {
        guard let item = artworkSearchItem else {
            closeArtworkSearchSheet()
            return
        }

        let artworkMetadata = MP42Metadata()
        artworkMetadata.addItems(metadata.artworks.map {
            MP42MetadataItem(identifier: MP42MetadataKeyCoverArt,
                             value: $0,
                             dataType: .image,
                             extendedLanguageTag: nil)
        })
        if !metadata.artworks.isEmpty {
            let preset = MetadataPreset(title: "Selected Artwork",
                                        metadata: artworkMetadata,
                                        replaceArtworks: true,
                                        replaceAnnotations: false)
            item.addAction(QueueSetAction(preset: preset))
            try? saveToDisk()
            let row = queue.index(of: item)
            if row >= 0 { updateUI(indexes: IndexSet(integer: row)) }
        }
        closeArtworkSearchSheet()
    }

    func didCancelArtworkSelection() {
        closeArtworkSearchSheet()
    }

    private func closeArtworkSearchSheet() {
        guard let sheet = artworkSearchSheet else { return }
        let item = artworkSearchItem
        let originalStatus = artworkSearchOriginalStatus
        artworkSearchSheet = nil
        artworkSearchItem = nil
        artworkSearchOriginalStatus = nil
        if let window, sheet.sheetParent === window {
            window.endSheet(sheet)
        }
        sheet.close()
        if let item, let originalStatus { item.status = originalStatus }
        let row = item.map { queue.index(of: $0) } ?? -1
        if row >= 0 { updateUI(indexes: IndexSet(integer: row)) }
    }

    @IBAction func showInFinder(_ sender: Any?) {
        let clickedRow = table.clickedRow
        if clickedRow > -1 {
            let item = queue.item(at: clickedRow)
            NSWorkspace.shared.activateFileViewerSelecting([item.destURL])
        }
    }

    @IBAction func removeSelectedItems(_ sender: Any?) {
        deleteSelection(in: table)
    }

    @IBAction func removeCompletedItems(_ sender: Any?) {
        remove(at: queue.indexesOfItems(with: .completed))
    }

    //MARK: Drag & Drop

    func tableView(_ tableView: NSTableView,
                   pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? {
        let item = PasteboardItem(index: row, type: .tableViewIndex)
        return item
    }

    func tableView(_ tableView: NSTableView,
                   validateDrop info: NSDraggingInfo,
                   proposedRow row: Int,
                   proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
        guard dropOperation == .above else { return [] }

        if let source = info.draggingSource as? NSTableView,
           tableView == source
        {
            return .move
        } else if info.draggingSource == nil {
            return .copy
        } else {
            return []
        }
    }

    func tableView(_ tableView: NSTableView,
                   acceptDrop info: NSDraggingInfo,
                   row: Int,
                   dropOperation: NSTableView.DropOperation) -> Bool {
        guard let pasteboardItems = info.draggingPasteboard.pasteboardItems
                else { return false }

        if let source = info.draggingSource as? NSTableView,
           source == tableView
        {
            let rowIndexes = IndexSet(pasteboardItems.compactMap { $0.integer(forType: .tableViewIndex) })
            let items = queue.items(at: rowIndexes)
            move(items: items, at: row)
            return true
        } else if info.draggingPasteboard.types?.contains(NSPasteboard.PasteboardType.fileURL) ?? false {
            if let items = info.draggingPasteboard.readObjects(forClasses: [NSURL.classForCoder()], options: [:]) as? [URL] {
                insert(contentOf: items, at: row)
            }
            return true
        }

        return false
    }
}
