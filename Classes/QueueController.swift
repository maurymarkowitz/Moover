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
    private enum QueueItemSettingsSection {
        case output
        case video
        case audio
        case metadata
        case subtitles
        case chapters
    }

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
    private var rowSettingsWindow: NSWindow?
    private let toolbarDelegate = QueueToolbarDelegate()
    private let queueStatusHeaders = [
        "containerColumn": "File", "videoColumn": "Video", "audioColumn": "Audio",
        "detailsReadinessColumn": "Info", "artworkReadinessColumn": "Art",
        "textColumn": "Subs", "chapterLookupStatusColumn": "Chap"
    ]
    private var pendingFilenameIdentificationItems: [QueueItem] = []
    private var filenameIdentificationTask: Task<Void, Never>?
    private var metadataLookupStatuses: [ObjectIdentifier: MetadataLookupStatus] = [:]
    private var metadataLookupGenerations: [ObjectIdentifier: UUID] = [:]
    private var subtitleDownloadItems = Set<ObjectIdentifier>()
    private var subtitleDownloadTasks: [ObjectIdentifier: Task<Void, Never>] = [:]
    private var subtitleRefreshTasks: [ObjectIdentifier: Task<Void, Never>] = [:]
    private var pendingSubtitleSettings: [ObjectIdentifier: QueueSubtitleSettings] = [:]
    private var lastSubtitleSettings: QueueSubtitleSettings?
    private var subtitleSettingsRefreshScheduled = false
    private var chapterPreparationItems = Set<ObjectIdentifier>()
    private var startRequestedAfterLookups = false
    private var tableReloadDeferredUntilEditingEnds = false
    private var unattendedStartRequested = false
    private var scriptedInsertionInProgress = false
    private var artworkSearchSheet: NSWindow?
    private var artworkSearchItem: QueueItem?
    private var metadataEditorWindow: NSWindow?
    private var metadataEditorItem: QueueItem?
    private var metadataEditorOriginalStatus: QueueItem.Status?
    private var chapterEditorWindow: NSWindow?
    private var chapterEditorItem: QueueItem?
    private var chapterEditorOriginalStatus: QueueItem.Status?
    private var chapterEditorOriginalValues: [(Double, String)] = []
    private weak var rowOutputPathField: NSTextField?
    private var rowOutputPathDefaultURL: URL?
    private weak var rowOutputFormatPopup: NSPopUpButton?
    private var rowMetadataMaps: (movie: MetadataResultMap, tvShow: MetadataResultMap)?
    private weak var rowAudioDefaultsCheckbox: NSButton?
    private weak var rowMetadataDefaultsCheckbox: NSButton?
    private weak var rowSubtitleDefaultsCheckbox: NSButton?
    private weak var rowVideoCompatibilityCheckbox: NSButton?
    private weak var row4KMetadataCheckbox: NSButton?
    private weak var rowChapterNamesOnlyCheckbox: NSButton?
    private weak var rowChapterMatchingCountsCheckbox: NSButton?
    private var rowChapterPreferenceControls: [Int: (checkbox: NSButton, appDefault: Bool, status: NSTextField)] = [:]
    private var rowForceHvc1ResetToDefault = false
    private var row4KMetadataResetToDefault = false
    private var rowAudioOverrideControls: [NSControl] = []
    private var rowMetadataOverrideControls: [NSControl] = []
    private var rowSubtitleOverrideControls: [NSControl] = []
    private var rowResettableValueFields: [Int: (field: NSTextField, appDefault: String, status: NSTextField)] = [:]
    private var rowFilenameTokens: (movie: [Token], tvShow: [Token])?
    private var rowFilenameTokensAtOpen: (movie: [Token], tvShow: [Token])?
    private var rowFilenameFormatResetToDefaults = false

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

        // Remove the former settings item from saved toolbar layouts.
        for index in toolbar.items.indices.reversed() where toolbar.items[index].itemIdentifier.rawValue == "QueueSettings" {
            toolbar.removeItem(at: index)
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

        // Put row settings first in the action group, even when an older toolbar layout saved it after Go.
        for index in toolbar.items.indices.reversed() where toolbar.items[index].itemIdentifier == .queueItemSettings {
            toolbar.removeItem(at: index)
        }
        let firstActionIndex = toolbar.items.firstIndex(where: {
            [.queueAdd, .queueRemove, .queueStartStop].contains($0.itemIdentifier)
        }) ?? toolbar.items.count
        toolbar.insertItem(withItemIdentifier: .queueItemSettings, at: firstActionIndex)
        updateQueueItemSettingsToolbarState()

        table.registerForDraggedTypes([NSPasteboard.PasteboardType.fileURL, .tableViewIndex])
        table.target = self
        table.doubleAction = #selector(handleQueueDoubleClick(_:))
        let headerTooltips = [
            "nameColumn": "Source filename.",
            "containerColumn": "Container format readiness. Double click to edit this item's output settings.",
            "videoColumn": "Video format readiness. Double click to edit this item's video settings.",
            "audioColumn": "Audio format readiness. Double click to edit this item's audio settings.",
            "textColumn": "Subtitle format and online lookup. Double click for subtitle choices and row settings.",
            "detailsReadinessColumn": "Metadata details readiness. Double click to edit this item's metadata settings.",
            "artworkReadinessColumn": "Artwork readiness. Double click to edit this item's metadata settings.",
            "chapterLookupStatusColumn": "Online chapter names were found for this file. Double click to edit this item's chapter settings.",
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
            item.chapterLookupOutcome = .notChecked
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
                scheduleFilenameIdentification(for: item)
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
            self.table.layoutSubtreeIfNeeded()
            self.applyQueueStatusColumnWidths()
        }
    }

    func windowWillClose(_ notification: Notification) {
        guard let closedWindow = notification.object as? NSWindow else { return }
        if closedWindow === rowSettingsWindow {
            NSApp.stopModal(withCode: .cancel)
            return
        }
        if closedWindow === chapterEditorWindow {
            let item = chapterEditorItem
            let originalStatus = chapterEditorOriginalStatus
            let originalValues = chapterEditorOriginalValues
            let currentValues = (chapterEditorWindow?.contentViewController as? ChapterViewController)?.track.chapters.map {
                (Double($0.timestamp), $0.title)
            } ?? []
            chapterEditorWindow = nil
            chapterEditorItem = nil
            chapterEditorOriginalStatus = nil
            chapterEditorOriginalValues = []

            DispatchQueue.main.async { [weak self, weak item] in
                guard let self, let item else { return }
                if let originalStatus { item.status = originalStatus }
                if !originalValues.elementsEqual(currentValues, by: { $0.0 == $1.0 && $0.1 == $1.1 }) {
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
        let metadataWasChanged = (metadataEditorWindow?.contentViewController as? MovieViewController)?.hasMetadataChanges ?? false
        metadataEditorWindow = nil
        metadataEditorItem = nil
        metadataEditorOriginalStatus = nil

        DispatchQueue.main.async { [weak self, weak item] in
            guard let self, let item else { return }
            if let originalStatus {
                item.status = originalStatus
            }
            if metadataWasChanged {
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
        case #selector(openSelectedItemSettings(_:)):
            guard let row = table?.selectedRow, row >= 0, row < queue.count else { return false }
            return queue.item(at: row).status == .ready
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
            self?.scheduleSubtitleSettingsRefresh()
        }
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
    internal func editSettings(item: QueueItem) {
        editSettings(item: item, focusedSection: .output)
    }

    private func editSettings(item: QueueItem, focusedSection: QueueItemSettingsSection) {
        guard item.status == .ready
                || (item.status == .editing && chapterEditorItem === item)
                || (item.status == .editing && metadataEditorItem === item) else { return }

        struct ActionOption {
            let title: String
            let rank: Int
            let matches: (QueueActionProtocol) -> Bool
            let make: () -> QueueActionProtocol
            let available: Bool
        }

        let options: [ActionOption] = [
            ActionOption(title: "Clear existing metadata", rank: 0,
                         matches: { $0 is QueueClearExistingMetadataAction },
                         make: { QueueClearExistingMetadataAction() }, available: true),
            ActionOption(title: "Search online metadata", rank: 1,
                         matches: { $0 is QueueMetadataAction },
                         make: {
                            QueueMetadataAction(
                                movieLanguage: self.prefs.movieProviderLanguage,
                                tvShowLanguage: self.prefs.tvShowProviderLanguage,
                                movieProvider: self.prefs.movieProvider,
                                tvShowProvider: self.prefs.tvShowProvider,
                                preferredArtwork: self.prefs.providerArtwork,
                                preferredArtworkSize: self.prefs.providerArtworkSize
                            )
                         }, available: true),
            ActionOption(title: "Set output filename", rank: 2,
                         matches: { $0 is QueueSetOutputFilenameAction },
                         make: { QueueSetOutputFilenameAction() }, available: true),
            ActionOption(title: "Fix audio fallbacks", rank: 6,
                         matches: { $0 is QueueFixFallbacksAction },
                         make: { QueueFixFallbacksAction() }, available: true),
            ActionOption(title: "Clear track names", rank: 7,
                         matches: { $0 is QueueClearTrackNameAction },
                         make: { QueueClearTrackNameAction() }, available: true),
            ActionOption(title: "Prettify audio track names", rank: 8,
                         matches: { $0 is QueuePrettifyAudioTrackNameAction },
                         make: { QueuePrettifyAudioTrackNameAction() }, available: true),
            ActionOption(title: "Rename chapters", rank: 9,
                         matches: { $0 is QueueRenameChaptersAction },
                         make: { QueueRenameChaptersAction() }, available: true),
            ActionOption(title: "Look up online chapter names", rank: 10,
                         matches: { $0 is QueueOnlineChapterNamesAction },
                         make: {
                            QueueOnlineChapterNamesAction(
                                databaseIdentifier: self.prefs.chapterDatabase,
                                namesOnly: self.prefs.overrideChapterNames,
                                onlyIfCountsMatch: self.prefs.chapterNamesOnlyIfMatch
                            )
                         }, available: true),
            ActionOption(title: "Add default chapters", rank: 11,
                         matches: { $0 is QueueDefaultChaptersAction },
                         make: { QueueDefaultChaptersAction(intervalMinutes: self.prefs.defaultChapterInterval) },
                         available: true),
            ActionOption(title: "Rename unknown track languages", rank: 12,
                         matches: { $0 is QueueSetLanguageAction },
                         make: { QueueSetLanguageAction(language: self.prefs.fixTrackLanguageValue) },
                         available: true),
            ActionOption(title: "Apply color space", rank: 13,
                         matches: { $0 is QueueColorSpaceAction },
                         make: {
                            QueueColorSpaceAction(tag: QueueColorSpaceActionTag(rawValue: UInt16(self.prefs.applyColorSpaceValue))!)
                         }, available: prefs.applyColorSpace
                            && QueueColorSpaceActionTag(rawValue: UInt16(prefs.applyColorSpaceValue)) != nil),
            ActionOption(title: "Apply metadata set", rank: 14,
                         matches: { $0 is QueueSetAction },
                         make: { QueueSetAction(preset: self.prefs.metadataSet!) },
                         available: prefs.metadataSet != nil),
            ActionOption(title: "Optimize", rank: 15,
                         matches: { $0 is QueueOptimizeAction },
                         make: { QueueOptimizeAction() }, available: true),
            ActionOption(title: "Send completed file to Apple TV", rank: 16,
                         matches: { $0 is QueueSendToiTunesAction },
                         make: { QueueSendToiTunesAction() }, available: true),
            ActionOption(title: "Change audio language", rank: 17,
                         matches: { $0 is QueueChangeAudioLanguageAction },
                         make: { QueueChangeAudioLanguageAction(language: self.prefs.changeAudioLanguageValue) },
                         available: true),
            ActionOption(title: "Change subtitle language", rank: 18,
                         matches: { $0 is QueueChangeSubtitleLanguageAction },
                         make: { QueueChangeSubtitleLanguageAction(language: self.prefs.changeSubtitleLanguageValue) },
                         available: true)
        ].filter { option in
            option.available || item.actions.contains(where: option.matches)
        }.sorted { left, right in
            let leftSection = actionSectionOrder(left.title)
            let rightSection = actionSectionOrder(right.title)
            return leftSection == rightSection ? left.rank < right.rank : leftSection < rightSection
        }

        func actionSectionOrder(_ title: String) -> Int {
            switch title {
            case "Clear existing metadata", "Search online metadata", "Apply metadata set":
                return 0
            case "Set output filename", "Optimize", "Send completed file to Apple TV":
                return 1
            case "Fix audio fallbacks", "Prettify audio track names", "Change audio language":
                return 2
            case "Clear track names", "Rename unknown track languages", "Apply color space":
                return 3
            case "Rename chapters", "Look up online chapter names", "Add default chapters":
                return 4
            case "Change subtitle language":
                return 5
            default:
                return 6
            }
        }

        func actionSectionTitle(_ order: Int) -> String {
            switch order {
            case 0: return NSLocalizedString("Metadata", comment: "Per-item action section")
            case 1: return NSLocalizedString("Output", comment: "Per-item action section")
            case 2: return NSLocalizedString("Audio", comment: "Per-item action section")
            case 3: return NSLocalizedString("Track and video", comment: "Per-item action section")
            case 4: return NSLocalizedString("Chapters", comment: "Per-item action section")
            case 5: return NSLocalizedString("Subtitles", comment: "Per-item action section")
            default: return NSLocalizedString("Other actions", comment: "Per-item action section")
            }
        }

        let originalActions = item.actions
        let existingFilenameAction = originalActions.compactMap { $0 as? QueueSetOutputFilenameAction }.first
        rowFilenameTokens = (
            movie: existingFilenameAction?.movieFormatTokens ?? MetadataPrefs.movieFormatTokens,
            tvShow: existingFilenameAction?.tvShowFormatTokens ?? MetadataPrefs.tvShowFormatTokens
        )
        rowFilenameTokensAtOpen = rowFilenameTokens
        rowFilenameFormatResetToDefaults = false
        let subtitlePolicy = item.subtitleSavePolicy ?? QueueSubtitleSettings.load().savePolicy
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.setContentCompressionResistancePriority(.required, for: .vertical)

        let outputPathRow = NSStackView()
        outputPathRow.orientation = .horizontal
        outputPathRow.alignment = .centerY
        outputPathRow.spacing = 8
        let outputPathLabel = NSTextField(labelWithString: NSLocalizedString("Output path", comment: "Per-item output path"))
        outputPathLabel.widthAnchor.constraint(equalToConstant: 100).isActive = true
        let outputPathField = NSTextField(string: item.destURL.path)
        outputPathField.widthAnchor.constraint(equalToConstant: 220).isActive = true
        outputPathField.lineBreakMode = .byTruncatingMiddle
        rowOutputPathDefaultURL = destination(for: item.fileURL)
        let chooseOutputFolderButton = NSButton(
            title: NSLocalizedString("Choose…", comment: "Choose a per-item output folder"),
            target: self,
            action: #selector(chooseRowOutputFolder(_:))
        )
        chooseOutputFolderButton.bezelStyle = .rounded
        chooseOutputFolderButton.controlSize = .small
        let resetOutputPathButton = NSButton(
            title: NSLocalizedString("Use app default", comment: "Reset per-item output location"),
            target: self,
            action: #selector(resetRowOutputPath(_:))
        )
        resetOutputPathButton.bezelStyle = .rounded
        resetOutputPathButton.controlSize = .small
        outputPathRow.addArrangedSubview(outputPathLabel)
        outputPathRow.addArrangedSubview(outputPathField)
        outputPathRow.addArrangedSubview(chooseOutputFolderButton)
        outputPathRow.addArrangedSubview(resetOutputPathButton)
        stack.addArrangedSubview(outputPathRow)
        let originalOutputExtension = item.destURL.pathExtension.lowercased()
        let outputFormatRow = NSStackView()
        outputFormatRow.orientation = .horizontal
        outputFormatRow.alignment = .centerY
        outputFormatRow.spacing = 8
        let outputFormatLabel = NSTextField(labelWithString: NSLocalizedString("Output format", comment: "Per-item output format"))
        outputFormatLabel.widthAnchor.constraint(equalToConstant: 100).isActive = true
        let outputFormatPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        outputFormatPopup.addItems(withTitles: ["mp4", "m4v"])
        outputFormatPopup.selectItem(withTitle: originalOutputExtension == "m4v" ? "m4v" : "mp4")
        rowOutputFormatPopup = outputFormatPopup
        outputFormatRow.addArrangedSubview(outputFormatLabel)
        outputFormatRow.addArrangedSubview(outputFormatPopup)
        stack.addArrangedSubview(outputFormatRow)
        let outputPathSourceLabel = NSTextField(labelWithString: NSLocalizedString(
            item.hasOutputPathOverride ? "Item override" : "App default",
            comment: "Per-item preference source indicator"
        ))
        outputPathSourceLabel.textColor = .secondaryLabelColor
        outputPathSourceLabel.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        stack.addArrangedSubview(outputPathSourceLabel)

        var checkboxes: [NSButton] = []
        var currentActionSection: Int?
        for option in options {
            let sectionOrder = actionSectionOrder(option.title)
            if sectionOrder != currentActionSection {
                let title = NSTextField(labelWithString: actionSectionTitle(sectionOrder))
                title.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
                stack.addArrangedSubview(title)
                currentActionSection = sectionOrder
            }
            let checkbox = NSButton(checkboxWithTitle: NSLocalizedString(option.title, comment: "Per-item queue action"),
                                    target: nil,
                                    action: nil)
            checkbox.state = originalActions.contains(where: option.matches) ? .on : .off
            checkbox.isEnabled = option.available || originalActions.contains(where: option.matches)
            if option.title == "Set output filename" {
                let row = NSStackView()
                row.orientation = .horizontal
                row.alignment = .centerY
                row.spacing = 8
                let status = NSTextField(labelWithString: NSLocalizedString(
                    (item.hasOutputFilenameActionOverride || existingFilenameAction?.hasFormatTokenOverride == true)
                        ? "Item override" : "App default",
                    comment: "Per-item preference source indicator"
                ))
                status.textColor = .secondaryLabelColor
                status.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
                let editFormatButton = NSButton(
                    title: NSLocalizedString("Edit filename format…", comment: "Per-item output filename setting"),
                    target: self,
                    action: #selector(editRowOutputFilenameFormat(_:))
                )
                editFormatButton.bezelStyle = .rounded
                editFormatButton.controlSize = .small
                row.addArrangedSubview(checkbox)
                let resetFormatButton = NSButton(
                    title: NSLocalizedString("Use app default", comment: "Reset per-item output filename format"),
                    target: self,
                    action: #selector(resetRowOutputFilenameFormat(_:))
                )
                resetFormatButton.bezelStyle = .rounded
                resetFormatButton.controlSize = .small
                row.addArrangedSubview(editFormatButton)
                row.addArrangedSubview(resetFormatButton)
                row.addArrangedSubview(status)
                stack.addArrangedSubview(row)
            } else {
                stack.addArrangedSubview(checkbox)
            }
            checkboxes.append(checkbox)
        }

        let trackOrganizationTitle = NSTextField(labelWithString: NSLocalizedString("Track organization", comment: "Per-item settings section"))
        trackOrganizationTitle.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        stack.addArrangedSubview(trackOrganizationTitle)
        let existingOrganization = originalActions.compactMap { $0 as? QueueOrganizeGroupsAction }.first
        let organizeAlternateGroupsCheckbox = NSButton(
            checkboxWithTitle: NSLocalizedString("Organize alternate track groups", comment: "Per-item track organization setting"),
            target: nil,
            action: nil
        )
        organizeAlternateGroupsCheckbox.state = (existingOrganization?.organizeAlternateGroups ?? Prefs.organizeAlternateGroups) ? .on : .off
        stack.addArrangedSubview(organizeAlternateGroupsCheckbox)
        let inferMediaCharacteristicsCheckbox = NSButton(
            checkboxWithTitle: NSLocalizedString("Infer track languages and media characteristics", comment: "Per-item track organization setting"),
            target: nil,
            action: nil
        )
        inferMediaCharacteristicsCheckbox.state = (existingOrganization?.inferMediaCharacteristics ?? Prefs.inferMediaCharacteristics) ? .on : .off
        stack.addArrangedSubview(inferMediaCharacteristicsCheckbox)

        let metadataPreferences = item.metadataPreferencesSnapshot ?? .current
        rowMetadataMaps = (
            movie: copyMetadataMap(metadataPreferences.movieResultMap),
            tvShow: copyMetadataMap(metadataPreferences.tvShowResultMap)
        )
        rowMetadataOverrideControls = []
        let metadataHandlingTitle = NSTextField(labelWithString: NSLocalizedString("Metadata handling", comment: "Per-item settings section"))
        metadataHandlingTitle.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        stack.addArrangedSubview(metadataHandlingTitle)
        let customizeMetadataCheckbox = NSButton(
            checkboxWithTitle: NSLocalizedString("Customize metadata for this item", comment: "Per-item preference override"),
            target: self,
            action: #selector(rowPreferenceScopeChanged(_:))
        )
        customizeMetadataCheckbox.state = item.hasMetadataPreferencesOverride ? .on : .off
        stack.addArrangedSubview(customizeMetadataCheckbox)
        rowMetadataDefaultsCheckbox = customizeMetadataCheckbox
        func metadataCheckbox(_ title: String, isOn: Bool) -> NSButton {
            let checkbox = NSButton(checkboxWithTitle: NSLocalizedString(title, comment: "Per-item metadata setting"),
                                    target: nil,
                                    action: nil)
            checkbox.state = isOn ? .on : .off
            stack.addArrangedSubview(checkbox)
            rowMetadataOverrideControls.append(checkbox)
            return checkbox
        }
        let keepEmptyAnnotationsCheckbox = metadataCheckbox(
            "Keep empty metadata fields",
            isOn: metadataPreferences.keepEmptyAnnotations
        )
        let overwriteAnnotationsCheckbox = metadataCheckbox(
            "Overwrite existing annotations",
            isOn: metadataPreferences.overwriteExistingAnnotations
        )
        let addOriginalHashCheckbox = metadataCheckbox(
            "Add original file hash",
            isOn: metadataPreferences.addOriginalHash
        )
        let addOriginalFilenameCheckbox = metadataCheckbox(
            "Add original filename",
            isOn: metadataPreferences.addOriginalFilename
        )
        let editMetadataMappingsButton = NSButton(
            title: NSLocalizedString("Edit metadata field mappings…", comment: "Per-item metadata settings"),
            target: self,
            action: #selector(editRowMetadataMappings(_:))
        )
        editMetadataMappingsButton.bezelStyle = .rounded
        editMetadataMappingsButton.controlSize = .small
        stack.addArrangedSubview(editMetadataMappingsButton)
        rowMetadataOverrideControls.append(editMetadataMappingsButton)

        let videoSettingsTitle = NSTextField(labelWithString: NSLocalizedString("Video", comment: "Per-item settings section"))
        videoSettingsTitle.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        stack.addArrangedSubview(videoSettingsTitle)
        func addPreferenceStatusCheckbox(_ title: String, isOn: Bool, isOverridden: Bool, resetTag: Int) -> NSButton {
            let row = NSStackView()
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = 8
            let checkbox = NSButton(
                checkboxWithTitle: NSLocalizedString(title, comment: "Per-item video setting"),
                target: nil,
                action: nil
            )
            checkbox.state = isOn ? .on : .off
            let status = NSTextField(labelWithString: NSLocalizedString(
                isOverridden ? "Item override" : "App default",
                comment: "Per-item preference source indicator"
            ))
            status.textColor = .secondaryLabelColor
            status.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
            let resetButton = NSButton(
                title: NSLocalizedString("Use app default", comment: "Reset per-item video preference"),
                target: self,
                action: #selector(resetRowVideoPreference(_:))
            )
            resetButton.tag = resetTag
            resetButton.bezelStyle = .rounded
            resetButton.controlSize = .small
            row.addArrangedSubview(checkbox)
            row.addArrangedSubview(status)
            row.addArrangedSubview(resetButton)
            stack.addArrangedSubview(row)
            return checkbox
        }
        let videoCompatibilityCheckbox = addPreferenceStatusCheckbox(
            "Force HEVC video to use hvc1",
            isOn: item.forceHvc1ForQueue,
            isOverridden: item.hasForceHvc1Override,
            resetTag: 0
        )
        rowVideoCompatibilityCheckbox = videoCompatibilityCheckbox
        let set4KMetadataCheckbox = addPreferenceStatusCheckbox(
            "Add 4K HD metadata",
            isOn: item.set4KHDVideoMetadataForQueue,
            isOverridden: item.has4KHDVideoMetadataOverride,
            resetTag: 1
        )
        row4KMetadataCheckbox = set4KMetadataCheckbox

        let subtitleSettingsTitle = NSTextField(labelWithString: NSLocalizedString("Subtitle conversion", comment: "Per-item settings section"))
        subtitleSettingsTitle.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        stack.addArrangedSubview(subtitleSettingsTitle)
        let customizeSubtitlesCheckbox = NSButton(
            checkboxWithTitle: NSLocalizedString("Customize subtitles for this item", comment: "Per-item preference override"),
            target: self,
            action: #selector(rowPreferenceScopeChanged(_:))
        )
        customizeSubtitlesCheckbox.state = item.hasSubtitlePreferencesOverride ? .on : .off
        stack.addArrangedSubview(customizeSubtitlesCheckbox)
        rowSubtitleDefaultsCheckbox = customizeSubtitlesCheckbox
        rowForceHvc1ResetToDefault = false
        row4KMetadataResetToDefault = false
        rowSubtitleOverrideControls = []
        let convertBitmapSubtitlesCheckbox = NSButton(
            checkboxWithTitle: NSLocalizedString("Convert VobSub subtitles to text", comment: "Per-item subtitle conversion setting"),
            target: nil,
            action: nil
        )
        convertBitmapSubtitlesCheckbox.state = subtitlePolicy.useVobSub ? .on : .off
        stack.addArrangedSubview(convertBitmapSubtitlesCheckbox)
        rowSubtitleOverrideControls.append(convertBitmapSubtitlesCheckbox)
        let keepVobSubCheckbox = NSButton(
            checkboxWithTitle: NSLocalizedString("Keep original VobSub subtitles", comment: "Per-item subtitle retention setting"),
            target: nil,
            action: nil
        )
        keepVobSubCheckbox.state = subtitlePolicy.keepVobSub ? .on : .off
        stack.addArrangedSubview(keepVobSubCheckbox)
        rowSubtitleOverrideControls.append(keepVobSubCheckbox)
        let removeAllVobSubCheckbox = NSButton(
            checkboxWithTitle: NSLocalizedString("Remove all original VobSub subtitles", comment: "Per-item subtitle retention setting"),
            target: nil,
            action: nil
        )
        removeAllVobSubCheckbox.state = subtitlePolicy.removeAllVobSub ? .on : .off
        stack.addArrangedSubview(removeAllVobSubCheckbox)
        rowSubtitleOverrideControls.append(removeAllVobSubCheckbox)

        let audioPreferences = item.audioPreferencesSnapshot ?? .current
        rowAudioOverrideControls = []
        let audioConversionTitle = NSTextField(labelWithString: NSLocalizedString("Audio conversion", comment: "Per-item settings section"))
        audioConversionTitle.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        stack.addArrangedSubview(audioConversionTitle)
        let customizeAudioCheckbox = NSButton(
            checkboxWithTitle: NSLocalizedString("Customize audio for this item", comment: "Per-item preference override"),
            target: self,
            action: #selector(rowPreferenceScopeChanged(_:))
        )
        customizeAudioCheckbox.state = item.hasAudioPreferencesOverride ? .on : .off
        stack.addArrangedSubview(customizeAudioCheckbox)
        rowAudioDefaultsCheckbox = customizeAudioCheckbox
        let convertAC3Checkbox = NSButton(
            checkboxWithTitle: NSLocalizedString("Convert AC-3 to AAC", comment: "Per-item audio setting"),
            target: nil,
            action: nil
        )
        convertAC3Checkbox.state = audioPreferences.convertAC3 ? .on : .off
        stack.addArrangedSubview(convertAC3Checkbox)
        rowAudioOverrideControls.append(convertAC3Checkbox)
        let keepAC3Checkbox = NSButton(
            checkboxWithTitle: NSLocalizedString("Keep the original AC-3 track", comment: "Per-item audio setting"),
            target: nil,
            action: nil
        )
        keepAC3Checkbox.state = audioPreferences.keepAC3 ? .on : .off
        stack.addArrangedSubview(keepAC3Checkbox)
        rowAudioOverrideControls.append(keepAC3Checkbox)
        let convertDTSCheckbox = NSButton(
            checkboxWithTitle: NSLocalizedString("Convert DTS audio", comment: "Per-item audio setting"),
            target: nil,
            action: nil
        )
        convertDTSCheckbox.state = audioPreferences.convertDts ? .on : .off
        stack.addArrangedSubview(convertDTSCheckbox)
        rowAudioOverrideControls.append(convertDTSCheckbox)

        func addAudioChoiceRow(_ title: String, choices: [(String, Int)], selectedValue: Int) -> NSPopUpButton {
            let row = NSStackView()
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = 8
            let label = NSTextField(labelWithString: NSLocalizedString(title, comment: "Per-item audio setting"))
            label.widthAnchor.constraint(equalToConstant: 190).isActive = true
            let popup = NSPopUpButton(frame: .zero, pullsDown: false)
            for (choiceTitle, tag) in choices {
                popup.addItem(withTitle: NSLocalizedString(choiceTitle, comment: "Per-item audio setting option"))
                popup.lastItem?.tag = tag
            }
            popup.selectItem(withTag: selectedValue)
            row.addArrangedSubview(label)
            row.addArrangedSubview(popup)
            stack.addArrangedSubview(row)
            rowAudioOverrideControls.append(popup)
            return popup
        }

        let dtsOptionsPopup = addAudioChoiceRow("When converting DTS:",
            choices: [("Discard the DTS", 0), ("Convert it to AC-3", 1), ("Keep the DTS", 2)],
            selectedValue: Int(audioPreferences.dtsOptions))
        let mixdownPopup = addAudioChoiceRow("Downmix audio to:",
            choices: [("Dolby Pro Logic II", 1), ("Dolby Pro Logic", 2), ("Stereo", 3), ("Mono", 4), ("Multi-Channel", 5)],
            selectedValue: Int(audioPreferences.mixdown))
        let bitratePopup = addAudioChoiceRow("Bitrate per channel:",
            choices: [("64 kbps", 64), ("80 kbps", 80), ("96 kbps", 96), ("112 kbps", 112),
                      ("128 kbps", 128), ("144 kbps", 144), ("160 kbps", 160), ("192 kbps", 192),
                      ("224 kbps", 224), ("256 kbps", 256), ("288 kbps", 288), ("320 kbps", 320)],
            selectedValue: Int(audioPreferences.bitrate))
        let drcPopup = addAudioChoiceRow("Dynamic range compression:",
            choices: [("Off", 0), ("1", 1), ("2", 2), ("3", 3), ("4", 4)],
            selectedValue: Int(audioPreferences.drc))

        rowResettableValueFields = [:]
        func rowDefaultButton(tag: Int) -> NSButton {
            let button = NSButton(
                title: NSLocalizedString("Use app default", comment: "Reset per-item queue setting"),
                target: self,
                action: #selector(resetRowChapterPreference(_:))
            )
            button.tag = tag
            button.bezelStyle = .rounded
            button.controlSize = .small
            return button
        }
        func addValueRow(_ title: String, value: String, appDefaultValue: String) -> NSTextField {
            let row = NSStackView()
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = 8
            let label = NSTextField(labelWithString: NSLocalizedString(title, comment: "Per-item action value"))
            label.widthAnchor.constraint(equalToConstant: 160).isActive = true
            let field = NSTextField(string: value)
            field.widthAnchor.constraint(equalToConstant: 110).isActive = true
            field.delegate = self
            let resetButton = NSButton(
                title: NSLocalizedString("Use app default", comment: "Reset per-item queue action value"),
                target: self,
                action: #selector(resetRowValueField(_:))
            )
            resetButton.tag = rowResettableValueFields.count
            resetButton.bezelStyle = .rounded
            resetButton.controlSize = .small
            let status = NSTextField(labelWithString: "")
            status.textColor = .secondaryLabelColor
            status.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
            rowResettableValueFields[resetButton.tag] = (field, appDefaultValue, status)
            updateRowResettableValueStatus(resetButton.tag)
            row.addArrangedSubview(label)
            row.addArrangedSubview(field)
            row.addArrangedSubview(resetButton)
            row.addArrangedSubview(status)
            stack.addArrangedSubview(row)
            return field
        }

        let existingMetadataAction = originalActions.compactMap { $0 as? QueueMetadataAction }.first
        let isTVShow = item.format == .tv
        let movieProviderField: NSTextField?
        let movieLanguageField: NSTextField?
        let tvProviderField: NSTextField?
        let tvLanguageField: NSTextField?
        if isTVShow {
            movieProviderField = nil
            movieLanguageField = nil
            tvProviderField = addValueRow(
                "TV metadata provider",
                value: existingMetadataAction?.tvShowProvider ?? prefs.tvShowProvider,
                appDefaultValue: prefs.tvShowProvider
            )
            tvLanguageField = addValueRow(
                "TV metadata language",
                value: existingMetadataAction?.tvShowLanguage ?? prefs.tvShowProviderLanguage,
                appDefaultValue: prefs.tvShowProviderLanguage
            )
        } else {
            movieProviderField = addValueRow(
                "Movie metadata provider",
                value: existingMetadataAction?.movieProvider ?? prefs.movieProvider,
                appDefaultValue: prefs.movieProvider
            )
            movieLanguageField = addValueRow(
                "Movie metadata language",
                value: existingMetadataAction?.movieLanguage ?? prefs.movieProviderLanguage,
                appDefaultValue: prefs.movieProviderLanguage
            )
            tvProviderField = nil
            tvLanguageField = nil
        }

        let existingChapterAction = originalActions.compactMap { $0 as? QueueOnlineChapterNamesAction }.first
        let chapterDatabaseField = addValueRow(
            "Online chapter database",
            value: existingChapterAction?.databaseIdentifier ?? prefs.chapterDatabase,
            appDefaultValue: prefs.chapterDatabase
        )
        func addChapterPreferenceRow(_ title: String, value: Bool, appDefault: Bool, tag: Int) -> NSButton {
            let checkbox = NSButton(
                checkboxWithTitle: NSLocalizedString(title, comment: "Per-item online chapter setting"),
                target: self,
                action: #selector(rowChapterPreferenceChanged(_:))
            )
            checkbox.tag = tag
            checkbox.state = value ? .on : .off
            let status = NSTextField(labelWithString: "")
            status.textColor = .secondaryLabelColor
            status.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
            let row = NSStackView(views: [
                checkbox,
                status,
                rowDefaultButton(tag: tag)
            ])
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = 8
            stack.addArrangedSubview(row)
            rowChapterPreferenceControls[tag] = (checkbox, appDefault, status)
            updateRowChapterPreferenceStatus(tag)
            return checkbox
        }
        rowChapterPreferenceControls = [:]
        let namesOnlyCheckbox = addChapterPreferenceRow(
            "Update names only",
            value: existingChapterAction?.namesOnly ?? prefs.overrideChapterNames,
            appDefault: prefs.overrideChapterNames,
            tag: 0
        )
        rowChapterNamesOnlyCheckbox = namesOnlyCheckbox
        let matchingCountsCheckbox = addChapterPreferenceRow(
            "Require matching chapter counts",
            value: existingChapterAction?.onlyIfCountsMatch ?? prefs.chapterNamesOnlyIfMatch,
            appDefault: prefs.chapterNamesOnlyIfMatch,
            tag: 1
        )
        rowChapterMatchingCountsCheckbox = matchingCountsCheckbox

        let chapterIntervalField = addValueRow(
            "Default chapter interval (minutes)",
            value: "\(originalActions.compactMap { ($0 as? QueueDefaultChaptersAction)?.intervalMinutes }.first ?? prefs.defaultChapterInterval)",
            appDefaultValue: "\(prefs.defaultChapterInterval)"
        )
        let unknownLanguageField = addValueRow(
            "Language for unknown tracks",
            value: originalActions.compactMap { ($0 as? QueueSetLanguageAction)?.language }.first ?? prefs.fixTrackLanguageValue,
            appDefaultValue: prefs.fixTrackLanguageValue
        )
        let audioLanguageField = addValueRow(
            "Preferred audio language",
            value: originalActions.compactMap { ($0 as? QueueChangeAudioLanguageAction)?.language }.first ?? prefs.changeAudioLanguageValue,
            appDefaultValue: prefs.changeAudioLanguageValue
        )
        let subtitleLanguageField = addValueRow(
            "Preferred subtitle language",
            value: originalActions.compactMap { ($0 as? QueueChangeSubtitleLanguageAction)?.language }.first ?? prefs.changeSubtitleLanguageValue,
            appDefaultValue: prefs.changeSubtitleLanguageValue
        )

        rowPreferenceScopeChanged(customizeMetadataCheckbox)
        rowPreferenceScopeChanged(customizeAudioCheckbox)
        rowPreferenceScopeChanged(customizeSubtitlesCheckbox)

        let scrollView = NSScrollView()
        scrollView.documentView = stack
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: scrollView.contentView.centerXAnchor),
            stack.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor, constant: 8),
            stack.widthAnchor.constraint(equalToConstant: 640)
        ])

        let selectedSectionIndex: Int
        switch focusedSection {
        case .output: selectedSectionIndex = 0
        case .video: selectedSectionIndex = 1
        case .audio: selectedSectionIndex = 2
        case .metadata: selectedSectionIndex = 3
        case .subtitles: selectedSectionIndex = 4
        case .chapters: selectedSectionIndex = 5
        }
        func labels(in view: NSView) -> [String] {
            let ownLabel = (view as? NSTextField).map { [$0.stringValue] } ?? []
            return ownLabel + view.subviews.flatMap(labels(in:))
        }
        let localizedSectionHeaders: [String: Int] = [
            actionSectionTitle(0): 3,
            actionSectionTitle(1): 0,
            actionSectionTitle(2): 2,
            actionSectionTitle(3): 1,
            actionSectionTitle(4): 5,
            actionSectionTitle(5): 4,
            NSLocalizedString("Track organization", comment: "Per-item settings section"): 1,
            NSLocalizedString("Metadata handling", comment: "Per-item settings section"): 3,
            NSLocalizedString("Video", comment: "Per-item settings section"): 1,
            NSLocalizedString("Subtitle conversion", comment: "Per-item settings section"): 4,
            NSLocalizedString("Audio conversion", comment: "Per-item settings section"): 2
        ]
        func category(for view: NSView, fallback: Int) -> Int {
            let viewLabels = labels(in: view)
            if view === outputPathRow || view === outputFormatRow || view === outputPathSourceLabel {
                return 0
            }
            if let heading = view as? NSTextField,
               let section = localizedSectionHeaders[heading.stringValue] {
                return section
            }
            let combined = viewLabels.joined(separator: " ").lowercased()
            if combined.contains("metadata") || combined.contains("artwork") { return 3 }
            if combined.contains("subtitle") || combined.contains("vobsub") { return 4 }
            if combined.contains("chapter") { return 5 }
            if combined.contains("audio") || combined.contains("dts") || combined.contains("ac-3")
                || combined.contains("bitrate") || combined.contains("mixdown")
                || combined.contains("dynamic range") { return 2 }
            if combined.contains("video") || combined.contains("track organization")
                || combined.contains("hvc1") || combined.contains("4k")
                || combined.contains("language for unknown tracks")
                || combined.contains("track names") || combined.contains("color space") { return 1 }
            return fallback
        }
        var rowSettingsSections: [Int: [NSView]] = [:]
        var currentCategory = 0
        for arrangedView in stack.arrangedSubviews {
            if let heading = arrangedView as? NSTextField,
               let section = localizedSectionHeaders[heading.stringValue] {
                currentCategory = section
            } else {
                currentCategory = category(for: arrangedView, fallback: currentCategory)
            }
            rowSettingsSections[currentCategory, default: []].append(arrangedView)
        }
        for (section, sectionViews) in rowSettingsSections {
            sectionViews.forEach { $0.isHidden = section != selectedSectionIndex }
        }

        let sectionTitle: String
        switch focusedSection {
        case .output: sectionTitle = NSLocalizedString("Output Settings", comment: "Per-item settings window title")
        case .video: sectionTitle = NSLocalizedString("Video Settings", comment: "Per-item settings window title")
        case .audio: sectionTitle = NSLocalizedString("Audio Settings", comment: "Per-item settings window title")
        case .metadata: sectionTitle = NSLocalizedString("Metadata Settings", comment: "Per-item settings window title")
        case .subtitles: sectionTitle = NSLocalizedString("Subtitle Settings", comment: "Per-item settings window title")
        case .chapters: sectionTitle = NSLocalizedString("Chapter Settings", comment: "Per-item settings window title")
        }

        let visibleScreenHeight = NSScreen.main?.visibleFrame.height ?? 900
        let preferredWindowHeight = max(240, stack.fittingSize.height + 150)
        let settingsWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: min(preferredWindowHeight, visibleScreenHeight - 60)),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        settingsWindow.title = sectionTitle
        settingsWindow.delegate = self
        settingsWindow.isReleasedWhenClosed = false
        rowSettingsWindow = settingsWindow

        let contentView = NSView()
        let displayName = item.mediaName.isEmpty ? item.fileURL.lastPathComponent : item.mediaName
        let conversionHeader = NSTextField(
            labelWithString: String.localizedStringWithFormat(
                NSLocalizedString("Conversion settings for %@", comment: "Per-item conversion settings heading"),
                displayName
            )
        )
        conversionHeader.font = .boldSystemFont(ofSize: 14)
        conversionHeader.lineBreakMode = .byTruncatingMiddle
        conversionHeader.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(conversionHeader)

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(scrollView)

        let buttonRow = NSStackView()
        buttonRow.orientation = .horizontal
        buttonRow.alignment = .centerY
        buttonRow.spacing = 8
        buttonRow.translatesAutoresizingMaskIntoConstraints = false
        let cancelButton = NSButton(
            title: NSLocalizedString("Cancel", comment: ""),
            target: self,
            action: #selector(finishRowSettingsModal(_:))
        )
        cancelButton.tag = 0
        cancelButton.bezelStyle = .rounded
        cancelButton.keyEquivalent = "\u{1b}"
        let saveButton = NSButton(
            title: NSLocalizedString("Save", comment: ""),
            target: self,
            action: #selector(finishRowSettingsModal(_:))
        )
        saveButton.tag = 1
        saveButton.bezelStyle = .rounded
        saveButton.keyEquivalent = "\r"
        buttonRow.addArrangedSubview(cancelButton)
        buttonRow.addArrangedSubview(saveButton)
        contentView.addSubview(buttonRow)
        settingsWindow.contentView = contentView

        NSLayoutConstraint.activate([
            conversionHeader.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 24),
            conversionHeader.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -24),
            conversionHeader.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 20),
            scrollView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            scrollView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            scrollView.topAnchor.constraint(equalTo: conversionHeader.bottomAnchor, constant: 14),
            scrollView.bottomAnchor.constraint(equalTo: buttonRow.topAnchor, constant: -12),
            stack.widthAnchor.constraint(equalToConstant: 640),
            stack.centerXAnchor.constraint(equalTo: scrollView.contentView.centerXAnchor),
            buttonRow.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -24),
            buttonRow.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -16)
        ])
        rowOutputPathField = outputPathField
        settingsWindow.center()
        settingsWindow.makeKeyAndOrderFront(self)
        NSApp.activate(ignoringOtherApps: true)
        let modalResponse = NSApp.runModal(for: settingsWindow)
        rowSettingsWindow = nil
        settingsWindow.delegate = nil
        settingsWindow.close()
        rowOutputPathField = nil
        rowResettableValueFields = [:]
        rowOutputPathDefaultURL = nil
        rowOutputFormatPopup = nil
        rowAudioDefaultsCheckbox = nil
        rowMetadataDefaultsCheckbox = nil
        rowSubtitleDefaultsCheckbox = nil
        rowVideoCompatibilityCheckbox = nil
        row4KMetadataCheckbox = nil
        rowChapterNamesOnlyCheckbox = nil
        rowChapterMatchingCountsCheckbox = nil
        rowChapterPreferenceControls = [:]
        rowAudioOverrideControls = []
        rowMetadataOverrideControls = []
        rowSubtitleOverrideControls = []
        guard modalResponse == .OK else {
            rowFilenameTokens = nil
            rowFilenameTokensAtOpen = nil
            rowFilenameFormatResetToDefaults = false
            rowMetadataMaps = nil
            return
        }

        var selectedActions: [(rank: Int, action: QueueActionProtocol)] = []
        for (index, option) in options.enumerated() where checkboxes[index].state == .on {
            let existing = originalActions.first(where: option.matches)
            let action: QueueActionProtocol
            switch option.title {
            case "Search online metadata":
                let movieProvider = movieProviderField?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                    ?? existingMetadataAction?.movieProvider ?? prefs.movieProvider
                let movieLanguage = movieLanguageField?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                    ?? existingMetadataAction?.movieLanguage ?? prefs.movieProviderLanguage
                let tvProvider = tvProviderField?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                    ?? existingMetadataAction?.tvShowProvider ?? prefs.tvShowProvider
                let tvLanguage = tvLanguageField?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                    ?? existingMetadataAction?.tvShowLanguage ?? prefs.tvShowProviderLanguage
                let preferredArtwork = existingMetadataAction?.preferredArtwork.rawValue ?? prefs.providerArtwork
                let preferredArtworkSize = existingMetadataAction?.preferredArtworkSize.rawValue ?? prefs.providerArtworkSize
                if let existing = existing as? QueueMetadataAction,
                   existing.movieProvider == movieProvider,
                   existing.movieLanguage == movieLanguage,
                   existing.tvShowProvider == tvProvider,
                   existing.tvShowLanguage == tvLanguage {
                    action = existing
                } else {
                    action = QueueMetadataAction(
                        movieLanguage: movieLanguage.isEmpty ? prefs.movieProviderLanguage : movieLanguage,
                        tvShowLanguage: tvLanguage.isEmpty ? prefs.tvShowProviderLanguage : tvLanguage,
                        movieProvider: movieProvider.isEmpty ? prefs.movieProvider : movieProvider,
                        tvShowProvider: tvProvider.isEmpty ? prefs.tvShowProvider : tvProvider,
                        preferredArtwork: preferredArtwork,
                        preferredArtworkSize: preferredArtworkSize
                    )
                }
            case "Look up online chapter names":
                let database = ChapterDatabase(rawValue: chapterDatabaseField.stringValue)
                    ?? ChapterDatabase(rawValue: prefs.chapterDatabase)
                    ?? .chaptersDBCom
                let namesOnly = namesOnlyCheckbox.state == .on
                let onlyIfCountsMatch = matchingCountsCheckbox.state == .on
                if let existing = existing as? QueueOnlineChapterNamesAction,
                   existing.databaseIdentifier == database.rawValue,
                   existing.namesOnly == namesOnly,
                   existing.onlyIfCountsMatch == onlyIfCountsMatch {
                    action = existing
                } else {
                    action = QueueOnlineChapterNamesAction(
                        databaseIdentifier: database.rawValue,
                        namesOnly: namesOnly,
                        onlyIfCountsMatch: onlyIfCountsMatch
                    )
                }
            case "Add default chapters":
                let interval = max(1, Int(chapterIntervalField.stringValue) ?? prefs.defaultChapterInterval)
                if let existing = existing as? QueueDefaultChaptersAction, existing.intervalMinutes == interval {
                    action = existing
                } else {
                    action = QueueDefaultChaptersAction(intervalMinutes: interval)
                }
            case "Rename unknown track languages":
                let language = unknownLanguageField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                if let existing = existing as? QueueSetLanguageAction, existing.language == language {
                    action = existing
                } else {
                    action = QueueSetLanguageAction(language: language.isEmpty ? prefs.fixTrackLanguageValue : language)
                }
            case "Change audio language":
                let language = audioLanguageField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                if let existing = existing as? QueueChangeAudioLanguageAction, existing.language == language {
                    action = existing
                } else {
                    action = QueueChangeAudioLanguageAction(language: language.isEmpty ? prefs.changeAudioLanguageValue : language)
                }
            case "Change subtitle language":
                let language = subtitleLanguageField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                if let existing = existing as? QueueChangeSubtitleLanguageAction, existing.language == language {
                    action = existing
                } else {
                    action = QueueChangeSubtitleLanguageAction(language: language.isEmpty ? prefs.changeSubtitleLanguageValue : language)
                }
            case "Set output filename":
                let tokens = rowFilenameTokens ?? (MetadataPrefs.movieFormatTokens, MetadataPrefs.tvShowFormatTokens)
                let initialTokens = rowFilenameTokensAtOpen ?? tokens
                let tokensChangedForItem = !Self.filenameTokensMatch(
                    movie: tokens.movie,
                    tvShow: tokens.tvShow,
                    otherMovie: initialTokens.movie,
                    otherTVShow: initialTokens.tvShow
                )
                let hasFormatOverride = !rowFilenameFormatResetToDefaults
                    && ((existing as? QueueSetOutputFilenameAction)?.hasFormatTokenOverride == true
                        || tokensChangedForItem)
                if let existing = existing as? QueueSetOutputFilenameAction,
                   existing.matchesFormatTokens(movie: tokens.movie, tvShow: tokens.tvShow),
                   existing.hasFormatTokenOverride == hasFormatOverride {
                    action = existing
                } else {
                    action = QueueSetOutputFilenameAction(
                        movieFormatTokens: tokens.movie,
                        tvShowFormatTokens: tokens.tvShow,
                        formatTokensOverridden: hasFormatOverride
                    )
                }
            default:
                action = existing ?? option.make()
            }
            selectedActions.append((option.rank, action))
        }
        rowFilenameTokens = nil
        rowFilenameTokensAtOpen = nil
        rowFilenameFormatResetToDefaults = false

        let preservedActions = originalActions.enumerated().filter { _, action in
            !options.contains(where: { $0.matches(action) })
        }
        var rankedActions = selectedActions
        for (index, action) in preservedActions {
            let rank: Int
            if action is QueueMetadataAction { rank = 1 }
            else if action is QueueSubtitlesAction { rank = 3 }
            else if let organization = action as? QueueOrganizeGroupsAction {
                rank = 4
                let organizeGroups = organizeAlternateGroupsCheckbox.state == .on
                let inferCharacteristics = inferMediaCharacteristicsCheckbox.state == .on
                if organization.organizeAlternateGroups == organizeGroups
                    && organization.inferMediaCharacteristics == inferCharacteristics {
                    rankedActions.append((rank, organization))
                } else {
                    rankedActions.append((rank, QueueOrganizeGroupsAction(
                        organizeAlternateGroups: organizeGroups,
                        inferMediaCharacteristics: inferCharacteristics
                    )))
                }
                continue
            }
            else if action is QueueOnlineChapterNamesAction { rank = 10 }
            else { rank = 100 + index }
            rankedActions.append((rank, action))
        }
        let updatedActions = rankedActions.sorted { $0.rank < $1.rank }.map(\.action)
        let updatedAudioPreferences = QueueAudioPreferencesSnapshot(
            mixdown: UInt(mixdownPopup.selectedItem?.tag ?? Int(audioPreferences.mixdown)),
            bitrate: UInt32(bitratePopup.selectedItem?.tag ?? Int(audioPreferences.bitrate)),
            drc: Float(drcPopup.selectedItem?.tag ?? Int(audioPreferences.drc)),
            convertAC3: convertAC3Checkbox.state == .on,
            keepAC3: keepAC3Checkbox.state == .on,
            convertDts: convertDTSCheckbox.state == .on,
            dtsOptions: UInt(dtsOptionsPopup.selectedItem?.tag ?? Int(audioPreferences.dtsOptions))
        )
        let customizeAudioForItem = customizeAudioCheckbox.state == .on
        let audioSettingsChanged = item.hasAudioPreferencesOverride != customizeAudioForItem
            || (customizeAudioForItem && item.audioPreferencesSnapshot != updatedAudioPreferences)
        let forceHvc1Value = videoCompatibilityCheckbox.state == .on
        let set4KMetadataValue = set4KMetadataCheckbox.state == .on
        let shouldResetForceHvc1 = rowForceHvc1ResetToDefault && forceHvc1Value == Prefs.forceHvc1
        let shouldReset4KMetadata = row4KMetadataResetToDefault && set4KMetadataValue == Prefs.set4KHDVideoMetadata
        let videoSettingsChanged = item.forceHvc1ForQueue != forceHvc1Value
            || (shouldResetForceHvc1 && item.hasForceHvc1Override)
        let fourKMetadataSettingChanged = item.set4KHDVideoMetadataForQueue != set4KMetadataValue
            || (shouldReset4KMetadata && item.has4KHDVideoMetadataOverride)
        rowForceHvc1ResetToDefault = false
        row4KMetadataResetToDefault = false
        let customizeSubtitlesForItem = customizeSubtitlesCheckbox.state == .on
        var updatedSubtitlePolicy = subtitlePolicy
        updatedSubtitlePolicy.useVobSub = convertBitmapSubtitlesCheckbox.state == .on
        updatedSubtitlePolicy.keepVobSub = keepVobSubCheckbox.state == .on
        updatedSubtitlePolicy.removeAllVobSub = removeAllVobSubCheckbox.state == .on
        if !customizeSubtitlesForItem {
            updatedSubtitlePolicy = QueueSubtitleSettings.load().savePolicy
        }
        let subtitleSettingsChanged = item.hasSubtitlePreferencesOverride != customizeSubtitlesForItem
            || updatedSubtitlePolicy != subtitlePolicy
        let customizeMetadataForItem = customizeMetadataCheckbox.state == .on
        let editedMaps = rowMetadataMaps ?? (
            movie: metadataPreferences.movieResultMap,
            tvShow: metadataPreferences.tvShowResultMap
        )
        let updatedMetadataPreferences = QueueMetadataPreferencesSnapshot(
            movieResultMap: editedMaps.movie,
            tvShowResultMap: editedMaps.tvShow,
            keepEmptyAnnotations: keepEmptyAnnotationsCheckbox.state == .on,
            overwriteExistingAnnotations: overwriteAnnotationsCheckbox.state == .on,
            addOriginalHash: addOriginalHashCheckbox.state == .on,
            addOriginalFilename: addOriginalFilenameCheckbox.state == .on
        )
        let metadataValuesChanged = !metadataMapsAreEqual(metadataPreferences.movieResultMap, editedMaps.movie)
            || !metadataMapsAreEqual(metadataPreferences.tvShowResultMap, editedMaps.tvShow)
            || metadataPreferences.keepEmptyAnnotations != updatedMetadataPreferences.keepEmptyAnnotations
            || metadataPreferences.overwriteExistingAnnotations != updatedMetadataPreferences.overwriteExistingAnnotations
            || metadataPreferences.addOriginalHash != updatedMetadataPreferences.addOriginalHash
            || metadataPreferences.addOriginalFilename != updatedMetadataPreferences.addOriginalFilename
        let metadataSettingsChanged = item.hasMetadataPreferencesOverride != customizeMetadataForItem
            || (customizeMetadataForItem && metadataValuesChanged)
        rowMetadataMaps = nil
        let outputPath = (outputPathField.stringValue as NSString).expandingTildeInPath
        var updatedOutputURL = outputPath.isEmpty ? item.destURL : URL(fileURLWithPath: outputPath).standardizedFileURL
        let selectedOutputExtension = outputFormatPopup.titleOfSelectedItem?.lowercased() ?? originalOutputExtension
        if selectedOutputExtension != originalOutputExtension {
            updatedOutputURL.deletePathExtension()
            updatedOutputURL.appendPathExtension(selectedOutputExtension)
        }
        let outputPathChanged = updatedOutputURL.standardizedFileURL != item.destURL.standardizedFileURL
        let outputMatchesAppDefault = rowOutputPathDefaultURL?.standardizedFileURL == updatedOutputURL.standardizedFileURL
        let outputPathOverrideValue = outputMatchesAppDefault
            ? false
            : (item.hasOutputPathOverride || outputPathChanged)
        let outputPathOverrideChanged = item.hasOutputPathOverride != outputPathOverrideValue
        guard updatedActions.count != originalActions.count
                || zip(updatedActions, originalActions).contains(where: { $0.0 !== $0.1 })
                || outputPathChanged
                || outputPathOverrideChanged
                || audioSettingsChanged
                || videoSettingsChanged
                || fourKMetadataSettingChanged
                || subtitleSettingsChanged
                || metadataSettingsChanged else { return }

        if outputPathChanged {
            item.destURL = updatedOutputURL
            _ = item.retryAfterOutputSettingsChangeIfNeeded()
        }
        if outputPathOverrideChanged {
            item.setOutputPathOverridden(outputPathOverrideValue)
        }
        if audioSettingsChanged {
            item.setAudioPreferencesSnapshot(customizeAudioForItem ? updatedAudioPreferences : .current)
            item.setAudioPreferencesOverridden(customizeAudioForItem)
        }
        if videoSettingsChanged {
            if shouldResetForceHvc1 {
                item.resetForceHvc1ToAppDefault()
            } else {
                item.setForceHvc1ForQueue(forceHvc1Value)
            }
        }
        if fourKMetadataSettingChanged {
            if shouldReset4KMetadata {
                item.reset4KHDVideoMetadataToAppDefault()
            } else {
                item.set4KHDVideoMetadataForQueue(set4KMetadataValue)
            }
        }
        if subtitleSettingsChanged {
            item.configureSubtitleSavePolicy(updatedSubtitlePolicy)
            item.setSubtitlePreferencesOverridden(customizeSubtitlesForItem)
        }
        if metadataSettingsChanged {
            item.setMetadataPreferencesSnapshot(customizeMetadataForItem ? updatedMetadataPreferences : .current)
            item.setMetadataPreferencesOverridden(customizeMetadataForItem)
        }

        if originalActions.contains(where: { $0 is QueueSetOutputFilenameAction })
            != updatedActions.contains(where: { $0 is QueueSetOutputFilenameAction }) {
            item.markOutputFilenameActionOverridden()
        }
        let previousMetadataAction = originalActions.compactMap { $0 as? QueueMetadataAction }.first
        let updatedMetadataAction = updatedActions.compactMap { $0 as? QueueMetadataAction }.first
        let metadataLookupConfigChanged: Bool = {
            guard let previousMetadataAction, let updatedMetadataAction else {
                return (previousMetadataAction != nil) != (updatedMetadataAction != nil)
            }
            return previousMetadataAction !== updatedMetadataAction
        }()
        item.replaceActions(updatedActions)

        if metadataLookupConfigChanged {
            refreshMetadataLookupAfterActionChange(for: item)
        }

        let row = queue.index(of: item)
        if row >= 0 { updateUI(indexes: IndexSet(integer: row)) }
        try? saveToDisk()
    }

    @objc private func rowPreferenceScopeChanged(_ sender: NSButton) {
        let controls: [NSControl]
        if sender === rowAudioDefaultsCheckbox {
            controls = rowAudioOverrideControls
        } else if sender === rowMetadataDefaultsCheckbox {
            controls = rowMetadataOverrideControls
        } else if sender === rowSubtitleDefaultsCheckbox {
            controls = rowSubtitleOverrideControls
        } else {
            return
        }
        let isCustomized = sender.state == .on
        controls.forEach { $0.isEnabled = isCustomized }
    }

    private static func filenameTokensMatch(
        movie: [Token],
        tvShow: [Token],
        otherMovie: [Token],
        otherTVShow: [Token]
    ) -> Bool {
        guard let movieData = try? JSONEncoder().encode(movie),
              let otherMovieData = try? JSONEncoder().encode(otherMovie),
              let tvShowData = try? JSONEncoder().encode(tvShow),
              let otherTVShowData = try? JSONEncoder().encode(otherTVShow) else {
            return false
        }
        return movieData == otherMovieData && tvShowData == otherTVShowData
    }

    private func copyMetadataMap(_ map: MetadataResultMap) -> MetadataResultMap {
        let items = map.items.map { MetadataResultMapItem(key: $0.key, value: $0.value) }
        return MetadataResultMap(items: items, type: map.type)
    }

    private func metadataMapsAreEqual(_ lhs: MetadataResultMap, _ rhs: MetadataResultMap) -> Bool {
        guard let lhsData = try? JSONEncoder().encode(lhs),
              let rhsData = try? JSONEncoder().encode(rhs) else {
            return false
        }
        return lhsData == rhsData
    }

    @objc private func resetRowOutputFilenameFormat(_ sender: Any) {
        rowFilenameTokens = (
            movie: MetadataPrefs.movieFormatTokens,
            tvShow: MetadataPrefs.tvShowFormatTokens
        )
        rowFilenameTokensAtOpen = rowFilenameTokens
        rowFilenameFormatResetToDefaults = true
    }

    @objc private func editRowOutputFilenameFormat(_ sender: Any) {
        guard let tokens = rowFilenameTokens else { return }
        let editor = OutputPrefsViewController(
            rowMovieTokens: tokens.movie,
            rowTVShowTokens: tokens.tvShow
        )
        let alert = NSAlert()
        alert.messageText = NSLocalizedString("Output filename format", comment: "Per-item output filename settings")
        alert.informativeText = NSLocalizedString("These formats apply only to this queue item.", comment: "Per-item output filename settings")
        alert.accessoryView = editor.view
        NSLayoutConstraint.activate([
            editor.view.widthAnchor.constraint(equalToConstant: 520),
            editor.view.heightAnchor.constraint(equalToConstant: 350)
        ])
        alert.addButton(withTitle: NSLocalizedString("Save", comment: ""))
        alert.addButton(withTitle: NSLocalizedString("Cancel", comment: ""))
        if alert.runModal() == .alertFirstButtonReturn {
            rowFilenameTokens = (movie: editor.editedMovieTokens, tvShow: editor.editedTVShowTokens)
            rowFilenameFormatResetToDefaults = Self.filenameTokensMatch(
                movie: editor.editedMovieTokens,
                tvShow: editor.editedTVShowTokens,
                otherMovie: MetadataPrefs.movieFormatTokens,
                otherTVShow: MetadataPrefs.tvShowFormatTokens
            )
        }
    }

    @objc private func editRowMetadataMappings(_ sender: Any) {
        guard let maps = rowMetadataMaps else { return }
        let editor = MetadataPrefsViewController(
            movieMap: copyMetadataMap(maps.movie),
            tvShowMap: copyMetadataMap(maps.tvShow),
            savesToPreferences: false
        )
        let alert = NSAlert()
        alert.messageText = NSLocalizedString("Metadata field mappings", comment: "Per-item metadata settings")
        alert.informativeText = NSLocalizedString("These mappings apply only to this queue item.", comment: "Per-item metadata settings")
        alert.accessoryView = editor.view
        NSLayoutConstraint.activate([
            editor.view.widthAnchor.constraint(equalToConstant: 550),
            editor.view.heightAnchor.constraint(equalToConstant: 330)
        ])
        alert.addButton(withTitle: NSLocalizedString("Save", comment: ""))
        alert.addButton(withTitle: NSLocalizedString("Cancel", comment: ""))
        if alert.runModal() == .alertFirstButtonReturn {
            rowMetadataMaps = (
                movie: copyMetadataMap(editor.movieMap),
                tvShow: copyMetadataMap(editor.tvShowMap)
            )
        }
    }

    @objc private func finishRowSettingsModal(_ sender: NSButton) {
        NSApp.stopModal(withCode: sender.tag == 1 ? .OK : .cancel)
    }

    @objc private func resetRowVideoPreference(_ sender: NSButton) {
        switch sender.tag {
        case 0:
            rowVideoCompatibilityCheckbox?.state = Prefs.forceHvc1 ? .on : .off
            rowForceHvc1ResetToDefault = true
        case 1:
            row4KMetadataCheckbox?.state = Prefs.set4KHDVideoMetadata ? .on : .off
            row4KMetadataResetToDefault = true
        default:
            break
        }
    }

    @objc private func rowChapterPreferenceChanged(_ sender: NSButton) {
        updateRowChapterPreferenceStatus(sender.tag)
    }

    private func updateRowChapterPreferenceStatus(_ tag: Int) {
        guard let entry = rowChapterPreferenceControls[tag] else { return }
        let isDefault = (entry.checkbox.state == .on) == entry.appDefault
        entry.status.stringValue = NSLocalizedString(
            isDefault ? "App default" : "Item override",
            comment: "Per-item chapter preference source indicator"
        )
    }

    @objc private func resetRowChapterPreference(_ sender: NSButton) {
        switch sender.tag {
        case 0:
            rowChapterNamesOnlyCheckbox?.state = prefs.overrideChapterNames ? .on : .off
        case 1:
            rowChapterMatchingCountsCheckbox?.state = prefs.chapterNamesOnlyIfMatch ? .on : .off
        default:
            break
        }
        updateRowChapterPreferenceStatus(sender.tag)
    }

    @objc private func resetRowValueField(_ sender: NSButton) {
        guard let entry = rowResettableValueFields[sender.tag] else { return }
        entry.field.stringValue = entry.appDefault
        updateRowResettableValueStatus(sender.tag)
    }

    private func updateRowResettableValueStatus(_ tag: Int) {
        guard let entry = rowResettableValueFields[tag] else { return }
        let isDefault = entry.field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) == entry.appDefault
        entry.status.stringValue = NSLocalizedString(
            isDefault ? "App default" : "Item override",
            comment: "Per-item action value source indicator"
        )
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSTextField else { return }
        for (tag, entry) in rowResettableValueFields where entry.field === field {
            updateRowResettableValueStatus(tag)
        }
    }

    @objc private func resetRowOutputPath(_ sender: Any) {
        guard let outputPathField = rowOutputPathField,
              let defaultURL = rowOutputPathDefaultURL else { return }
        outputPathField.stringValue = defaultURL.path
        rowOutputFormatPopup?.selectItem(withTitle: defaultURL.pathExtension.lowercased() == "m4v" ? "m4v" : "mp4")
    }

    @objc private func chooseRowOutputFolder(_ sender: Any) {
        guard let outputPathField = rowOutputPathField else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = NSLocalizedString("Choose Folder", comment: "Choose a per-item output folder")
        panel.directoryURL = URL(fileURLWithPath: outputPathField.stringValue).deletingLastPathComponent()
        guard panel.runModal() == .OK, let folderURL = panel.url else { return }
        let filename = URL(fileURLWithPath: outputPathField.stringValue).lastPathComponent
        outputPathField.stringValue = folderURL.appendingPathComponent(filename).path
    }

    private func refreshMetadataLookupAfterActionChange(for item: QueueItem) {
        let identity = ObjectIdentifier(item)
        metadataLookupGenerations[identity] = UUID()

        let subtitleSettings = QueueSubtitleSettings.load()
            .applying(item.subtitleSavePolicy ?? QueueSubtitleSettings.load().savePolicy)
        let needsMetadataForSubtitles = subtitleSettings.needsMetadataIdentifiers
        guard item.actions.contains(where: { $0 is QueueMetadataAction }) || needsMetadataForSubtitles else {
            item.metadataLookupFinished = true
            item.clearRemoteMetadataValidation()
            metadataLookupStatuses[identity] = .complete
            scheduleSubtitleLookup(for: item)
            return
        }

        let candidates = item.defaultMetadataLookupCandidates()

        guard !candidates.isEmpty else {
            item.metadataLookupFinished = true
            item.clearRemoteMetadataValidation()
            metadataLookupStatuses[identity] = .complete
            scheduleSubtitleLookup(for: item)
            return
        }

        item.metadataLookupFinished = false
        metadataLookupStatuses[identity] = .searching
        lookupMetadataCandidates(for: item, candidates: candidates, isManualLookup: false)
    }

    internal func edit(item: QueueItem) {
        let originalStatus = item.status
        item.status = .editing

        updateUI(indexes: IndexSet(integer: queue.index(of: item)))

        DispatchQueue.global().async {
            if originalStatus != .completed {
                do {
                    try item.prepare()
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
                                item.mp4File = nil
                                self.updateUI(indexes: IndexSet(integer: index))
                                try? self.saveToDisk()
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
        if prefs.lookupChaptersOnline {
            item.addAction(QueueOnlineChapterNamesAction(databaseIdentifier: prefs.chapterDatabase,
                                                         namesOnly: prefs.overrideChapterNames,
                                                         onlyIfCountsMatch: prefs.chapterNamesOnlyIfMatch))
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

    private func scheduleFilenameIdentification(for item: QueueItem) {
        item.lookupPreparationPending = true
        item.metadataLookupFinished = false
        item.subtitleLookup.reset()
        item.embeddedSubtitleQuery = nil
        print("[Moover Subtitle Debug] Queue setup: \(item.fileURL.lastPathComponent). Waiting for the file scan and metadata lookup.")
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
        pendingFilenameIdentificationItems.append(item)
        guard filenameIdentificationTask == nil else { return }

        filenameIdentificationTask = Task { [weak self] in
            guard let self else { return }
            await Task.yield()
            while !pendingFilenameIdentificationItems.isEmpty {
                let itemsToIdentify = pendingFilenameIdentificationItems
                let subtitlePolicy = QueueSubtitleSettings.load().savePolicy
                for item in itemsToIdentify { item.configureSubtitleSavePolicyIfAbsent(subtitlePolicy) }
                pendingFilenameIdentificationItems.removeAll()

                let identifiedItems = await withTaskGroup(of: (Int, ParsedMediaCollection).self) { group in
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
                            catch { print("[Moover Subtitle Debug] Local import failed for \(url.lastPathComponent): \(error.localizedDescription)") }
                            let foundChapterDataInFile = !hadChapterData && item.hasChapterData
                            let embeddedSubtitleQuery = QueueSubtitleLookup.embeddedQuery(
                                fileURL: url, metadata: mediaRead.metadata, language: QueueSubtitleSettings.lookupLanguage
                            )
                            await MainActor.run {
                                print("[Moover Subtitle Debug] File scan: \(url.lastPathComponent), hash=\(item.subtitleFileHash ?? "<unavailable>"), embedded lookup IDs=\(embeddedSubtitleQuery != nil)")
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
                            let results = await MetadataParser.collect(from: url, mediaRead: mediaRead) {
                                let identity = ObjectIdentifier(item)
                                self.metadataLookupStatuses[identity] = .usingAppleIntelligence
                                let row = self.queue.index(of: item)
                                if row >= 0 {
                                    self.updateUI(indexes: IndexSet(integer: row))
                                }
                            }
                            return (index, results)
                        }
                    }

                    var results: [(Int, ParsedMediaCollection)] = []
                    for await result in group {
                        results.append(result)
                    }
                    return results
                }

                for (index, results) in identifiedItems.sorted(by: { $0.0 < $1.0 }) {
                    let item = itemsToIdentify[index]
                    item.setTechnicalMediaProperties(results.technicalProperties)
                    item.setParsedMetadataResults(results.candidates)

                    let highConfidenceAIResults = results.candidates.filter {
                        $0.collector == .appleIntelligence && $0.confidence == .high && $0.isSelectableCandidate
                    }
                    var lookupCandidates: [ParsedMediaMetadata]
                    if !highConfidenceAIResults.isEmpty {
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
                    metadataLookupStatuses[ObjectIdentifier(item)] = lookupCandidates.isEmpty ? .complete : .searching
                    if lookupCandidates.isEmpty {
                        scheduleSubtitleLookup(for: item)
                    } else {
                        lookupMetadataCandidates(for: item, candidates: lookupCandidates, isManualLookup: false)
                    }
                    let row = self.queue.index(of: item)
                    if row >= 0 && !item.isEditingMediaName {
                        self.updateUI(indexes: IndexSet(integer: row))
                    }
                    try? self.saveToDisk()
                }
            }
            filenameIdentificationTask = nil
        }
    }

    private func scheduleManualMetadataLookup(for item: QueueItem) {
        item.metadataLookupFinished = false
        metadataLookupGenerations[ObjectIdentifier(item)] = UUID()
        subtitleDownloadTasks[ObjectIdentifier(item)]?.cancel()
        item.setPendingSubtitle(nil)
        item.subtitleLookup.reset()
        item.embeddedSubtitleQuery = nil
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

                let issues = self.metadataMismatches(for: loadedResult, candidate: candidate, source: source)
                if candidate == item.selectedParsedMetadataResult {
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
                if issues.isEmpty {
                    detailLines.append("\(source) found data for this file.")
                } else if isOnlyMovieYearMismatch {
                    detailLines.append(contentsOf: issues)
                    if candidate.collector == .appleIntelligence && candidate.year != nil {
                        detailsStatusSymbol = "questionmark.circle.fill"
                    } else if detailsStatusSymbol == nil {
                        detailsStatusSymbol = "circle.fill"
                    }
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
                    item.cacheFetchedMetadataForEditor(metadataToCache)
                    if self.metadataEditorItem === item,
                       let file = item.mp4File,
                       let editor = self.metadataEditorWindow?.contentViewController as? MovieViewController,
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
            print("[Moover Subtitle Debug] Skipped: item is no longer in the queue.")
            return
        }
        let identity = ObjectIdentifier(item)
        guard pendingSubtitleSettings[identity] == nil, subtitleRefreshTasks[identity] == nil else { return }
        guard item.subtitleLookup.status == .waiting else {
            print("[Moover Subtitle Debug] \(item.fileURL.lastPathComponent): lookup already \(item.subtitleLookup.status).")
            return
        }
        defer { updateState() }
        var settings = QueueSubtitleSettings.load()
        let policy = item.subtitleSavePolicy ?? settings.savePolicy
        settings = settings.applying(policy)
        item.configureSubtitleSavePolicyIfAbsent(policy)
        print("[Moover Subtitle Debug] \(item.fileURL.lastPathComponent): enabled=\(settings.enabled), provider=\(settings.provider.title), language=\(settings.language), OpenSubtitles key configured=\(!settings.openSubtitlesKey.isEmpty), Wyzie key configured=\(!settings.wyzieKey.isEmpty), SubDL key configured=\(!settings.subDLKey.isEmpty), SubSource key configured=\(!settings.subSourceKey.isEmpty)")
        guard settings.enabled else {
            print("[Moover Subtitle Debug] Skipped: online subtitle lookup is disabled.")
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
        for provider in selectedProviders where provider.key.isEmpty {
            print("[Moover Subtitle Debug] \(item.fileURL.lastPathComponent): \(provider.name) skipped — no API key configured. Double-click the subtitle cell, then choose Settings.")
        }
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
            print("[Moover Subtitle Debug] Deferred: waiting for metadata lookup to finish for \(item.fileURL.lastPathComponent).")
            return
        }
        print("""
        [Moover Subtitle Debug] Lookup: \(item.fileURL.lastPathComponent)
        Metadata lookup completed: \(metadataCompleted)
        IMDb: \(query.imdbID ?? "<none>"), TMDB: \(query.tmdbID ?? "<none>"), TVDB: \(query.tvdbID ?? "<none>")
        Season: \(query.season.map(String.init) ?? "<none>"), episode: \(query.episode.map(String.init) ?? "<none>")
        Filename: \(query.videoFileName ?? "<none>"), hash: \(query.openSubtitlesHash ?? "<unavailable>")
        """)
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
                    print("[Moover Subtitle Debug] Calling \(name) for \(query.fileURL.lastPathComponent), language=\(language).")
                    let response = service.searchDetailed(query: query)
                    switch response {
                    case .results(let results):
                        print("[Moover Subtitle Debug] \(name): decoded \(results.count) subtitle results for \(query.fileURL.lastPathComponent).")
                    case .noResults:
                        print("[Moover Subtitle Debug] \(name): no subtitle results for \(query.fileURL.lastPathComponent).")
                    case .failure(let error):
                        let message = SubtitleServiceDebug.redacted(error.localizedDescription, secrets: [settings.openSubtitlesKey, settings.wyzieKey, settings.subDLKey, settings.subSourceKey].filter { !$0.isEmpty })
                        print("[Moover Subtitle Debug] \(name) failed for \(query.fileURL.lastPathComponent): \(message)")
                    }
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
        let policy = item.subtitleSavePolicy ?? QueueSubtitleSettings.load().savePolicy
        let settings = QueueSubtitleSettings.load().applying(policy)
        let editor = SubtitleEditorView(model: SubtitleEditorModel(
            results: item.subtitleLookup.results, fileName: item.fileURL.lastPathComponent,
            settings: settings, existingLanguages: item.existingSubtitleLanguages,
            sources: item.sourceSubtitles, pending: item.pendingSubtitles, policy: policy))
        let panel = SubtitleLookupPanel(editor: editor)
        let response = panel.runModal()
        if response == .alertFirstButtonReturn {
            var updatedPolicy = policy
            updatedPolicy.removeUnselected = editor.model.removeUnselected
            updatedPolicy.keepOverrides = editor.model.retentionOverrides
            let selected = editor.model.selectedResults
            updatedPolicy.languages = (settings.selectedLanguages + selected.map(\.language)).reduce(into: [String]()) { languages, language in
                if !languages.contains(where: { SubtitleSavePolicy.normalized($0) == SubtitleSavePolicy.normalized(language) }) {
                    languages.append(language)
                }
            }
            let reusable = item.pendingSubtitles.filter { pending in
                selected.contains { SubtitleEditorModel.matches(pending, result: $0) }
            }
            item.setPendingSubtitle(nil)
            item.configureSubtitleSavePolicy(updatedPolicy)
            item.setSubtitlePreferencesOverridden(true)
            for pending in reusable { item.addPendingSubtitle(pending) }
            let downloads = selected.filter { result in
                !reusable.contains { SubtitleEditorModel.matches($0, result: result) }
            }
            if let first = downloads.first {
                downloadSubtitle(first, for: item, additionalResults: Array(downloads.dropFirst()))
            } else {
                do { try item.prepare(runActions: false) }
                catch { NSAlert(error: error).runModal() }
            }
            try? saveToDisk()
            let row = queue.index(of: item)
            if row >= 0 { updateUI(indexes: IndexSet(integer: row)) }
        } else if response == .alertThirdButtonReturn {
            showSubtitleLookupSettings(for: item)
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
                    print("[Moover Subtitle Debug] Downloaded subtitle imported into working file: \(subtitle.title)")
                } catch {
                    guard !Task.isCancelled, queue.index(of: item) >= 0,
                          item.subtitleLookup.generation == generation else { return }
                    let safeMessage = SubtitleServiceDebug.redacted(error.localizedDescription, secrets: [settings.openSubtitlesKey, settings.wyzieKey, settings.subDLKey, settings.subSourceKey].filter { !$0.isEmpty })
                    if automatically {
                        guard item.subtitleLookup.generation == generation else { return }
                        downloadFailures.append(safeMessage)
                        print("[Moover Subtitle Debug] Automatic subtitle download failed: \(safeMessage)")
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

    private func showSubtitleLookupSettings(for item: QueueItem) {
        editSettings(item: item, focusedSection: .subtitles)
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
        let initialPreparation = filenameIdentificationTask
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

    private func metadataMismatches(for result: MetadataResult, candidate: ParsedMediaMetadata, source: String) -> [String] {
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
        return issues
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

    func tableViewSelectionDidChange(_ notification: Notification) {
        updateQueueItemSettingsToolbarState()
    }

    private func updateQueueItemSettingsToolbarState() {
        let canEditSelection: Bool
        if let row = table?.selectedRow, row >= 0, row < queue.count {
            canEditSelection = queue.item(at: row).status == .ready
        } else {
            canEditSelection = false
        }
        window?.toolbar?.items.first(where: { $0.itemIdentifier == .queueItemSettings })?.isEnabled = canEditSelection
    }

    @objc func openSelectedItemSettings(_ sender: Any?) {
        let row = table.selectedRow
        guard row >= 0, row < queue.count else { return }
        editSettings(item: queue.item(at: row), focusedSection: .output)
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
            if !busy, item.status == .ready, item.needsChapterLookupPreparation {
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
            panel.allowedContentTypes = MP42FileImporter.supportedContentTypes()
        } else {
            panel.allowedFileTypes = MP42FileImporter.supportedFileFormats()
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
            } else if columnIdentifier == textColumn, item.subtitleLookup.hasCurrentSelection(item.pendingSubtitles) {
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
            let onlineChapterLookupEnabled = UserDefaults.standard.bool(forKey: "SBQueueLookupChaptersOnline")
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
                case .medium, .high:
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
            } else {
                switch lookupOutcome {
                case .notChecked:
                    lookupDescription = "Online chapter lookup has not completed"
                case .searching:
                    lookupDescription = "Online chapter lookup is in progress"
                case .found:
                    lookupDescription = "Chapters were found online"
                case .notFound:
                    lookupDescription = "Online chapter lookup found no matching chapters"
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
            cell.toolTip = "Choose a title from the identification results or select Edit to enter one."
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

        popup.menu?.addItem(.separator())
        let editItem = NSMenuItem(title: "Edit…", action: nil, keyEquivalent: "")
        editItem.tag = -2
        popup.menu?.addItem(editItem)

        if let selectedIndex = item.selectedMetadataResultIndex,
           let menuItem = popup.itemArray.first(where: { $0.tag == selectedIndex }) {
            popup.select(menuItem)
        } else if let matchingCandidate = (0..<item.parsedMetadataResultCount).first(where: { index in
            item.parsedMetadataResult(at: index)?.title?.localizedCaseInsensitiveCompare(item.mediaName) == .orderedSame &&
                popup.itemArray.contains(where: { $0.tag == index })
        }), let menuItem = popup.itemArray.first(where: { $0.tag == matchingCandidate }) {
            popup.select(menuItem)
        } else if !item.hasHighConfidenceParsedMetadata,
                  let placeholder = popup.itemArray.first(where: { $0.tag == -1 }) {
            popup.select(placeholder)
        } else if let firstCandidate = popup.itemArray.first(where: { $0.tag >= 0 }) {
            popup.select(firstCandidate)
        }
    }

    private func sameDisplayedIdentification(_ first: ParsedMediaMetadata, _ second: ParsedMediaMetadata) -> Bool {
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
        case -1:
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
        case containerColumn:
            editSettings(item: item, focusedSection: .output)
        case videoColumn:
            editSettings(item: item, focusedSection: .video)
        case audioColumn:
            editSettings(item: item, focusedSection: .audio)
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

        artworkSearchItem = item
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
            }) else { return }
            var loadedResult = found
            _ = search.loadAdditionalMetadata(found) { loadedResult = $0 }.run()

            DispatchQueue.main.async {
                guard let window = self.window, self.artworkSearchItem === item else { return }
                let controller = ArtworkSelectorController(metadata: loadedResult, delegate: self)
                let sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 560),
                                     styleMask: [.titled, .closable], backing: .buffered, defer: false)
                sheet.title = "Choose Artwork"
                sheet.contentViewController = controller
                self.artworkSearchSheet = sheet
                window.beginSheet(sheet)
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
        editorWindow.contentViewController = metadataLoadingController()
        editorWindow.delegate = self
        chapterEditorWindow = editorWindow
        editorWindow.center()
        editorWindow.makeKeyAndOrderFront(self)
        NSApp.activate(ignoringOtherApps: true)

        DispatchQueue.global(qos: .userInitiated).async { [weak self, weak item] in
            guard let self, let item else { return }
            do {
                try item.prepare(runActions: false)
                DispatchQueue.main.async {
                    guard self.chapterEditorItem === item,
                          let file = item.mp4File,
                          let editorWindow = self.chapterEditorWindow else { return }
                    let track = file.chapters ?? {
                        let newTrack = MP42ChapterTrack()
                        file.addTrack(newTrack)
                        return newTrack
                    }()
                    self.chapterEditorOriginalValues = track.chapters.map { (Double($0.timestamp), $0.title) }
                    let controller = ChapterViewController(track: track)
                    controller.onSettingsRequested = { [weak self, weak item] in
                        guard let self, let item else { return }
                        self.editSettings(item: item, focusedSection: .chapters)
                    }
                    let queueControllerReference = WeakReference(self)
                    let itemReference = WeakReference(item)
                    let controllerReference = WeakReference(controller)
                    controller.onChapterContentChanged = {
                        guard let self = queueControllerReference.value,
                              let item = itemReference.value,
                              let controller = controllerReference.value else { return }
                        item.chapterNameQuality = ChapterNameQuality.classify(chapters: controller.track.chapters.map {
                            (title: $0.title, timestamp: $0.timestamp)
                        })
                        let row = self.queue.index(of: item)
                        if row >= 0 { self.updateUI(indexes: IndexSet(integer: row)) }
                    }
                    controller.onInsertDefaultChapters = { [weak controller, weak item] in
                        guard let controller, let item, let file = item.mp4File else { return }
                        let interval = UserDefaults.standard.integer(forKey: "SBQueueDefaultChapterInterval") * 60 * 1000
                        guard interval > 0 else { return }
                        for (index, timestamp) in stride(from: 0, to: file.duration, by: interval).enumerated() {
                            controller.track.addChapter("Chapter \(index + 1)", timestamp: UInt64(timestamp))
                        }
                    }
                    editorWindow.contentViewController = controller
                    editorWindow.setContentSize(NSSize(width: 600, height: 420))
                    editorWindow.center()
                    editorWindow.makeKeyAndOrderFront(self)
                    NSApp.activate(ignoringOtherApps: true)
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
        guard item.status != .working, item.status != .editing else { return }
        if let existingWindow = metadataEditorWindow {
            existingWindow.makeKeyAndOrderFront(self)
            return
        }

        let originalStatus = item.status
        metadataEditorOriginalStatus = originalStatus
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
        editorWindow.contentViewController = metadataLoadingController()
        editorWindow.delegate = self
        metadataEditorWindow = editorWindow
        editorWindow.center()
        editorWindow.makeKeyAndOrderFront(self)
        NSApp.activate(ignoringOtherApps: true)

        DispatchQueue.global(qos: .userInitiated).async { [weak self, weak item] in
            guard let self, let item else { return }
            do {
                try item.prepare(runActions: false)
                DispatchQueue.main.async {
                    guard self.metadataEditorItem === item,
                          let file = item.mp4File,
                          let editorWindow = self.metadataEditorWindow else { return }
                    if let fetchedMetadata = item.takeFetchedMetadataForEditor() {
                        file.metadata.merge(fetchedMetadata, overwrite: item.metadataPreferencesSnapshot?.overwriteExistingAnnotations ?? MetadataPrefs.overwriteExistingAnnotations)
                    }
                    let metadataController = MovieViewController(mp4: file, metadata: file.metadata, metadataOnly: true)
                    let queueControllerReference = WeakReference(self)
                    let itemReference = WeakReference(item)
                    metadataController.onSettingsRequested = {
                        guard let queueController = queueControllerReference.value,
                              let item = itemReference.value else { return }
                        queueController.editSettings(item: item, focusedSection: .metadata)
                    }
                    editorWindow.contentViewController = metadataController
                    // Assigning a content view controller sizes the window to the nib's original 769×184 view.
                    editorWindow.setContentSize(NSSize(width: 825, height: 675))
                    editorWindow.center()
                    editorWindow.makeKeyAndOrderFront(self)
                    NSApp.activate(ignoringOtherApps: true)
                }
            } catch {
                DispatchQueue.main.async {
                    guard self.metadataEditorItem === item else { return }
                    let loadingWindow = self.metadataEditorWindow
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

    private func metadataLoadingController() -> NSViewController {
        let controller = NSViewController()
        let loadingView = NSView(frame: NSRect(x: 0, y: 0, width: 825, height: 675))
        let spinner = NSProgressIndicator(frame: .zero)
        spinner.style = .spinning
        spinner.controlSize = .regular
        spinner.isDisplayedWhenStopped = false
        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.startAnimation(nil)

        let label = NSTextField(labelWithString: "Reading media metadata…")
        label.translatesAutoresizingMaskIntoConstraints = false
        loadingView.addSubview(spinner)
        loadingView.addSubview(label)
        NSLayoutConstraint.activate([
            spinner.centerXAnchor.constraint(equalTo: loadingView.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: loadingView.centerYAnchor, constant: -16),
            label.centerXAnchor.constraint(equalTo: loadingView.centerXAnchor),
            label.topAnchor.constraint(equalTo: spinner.bottomAnchor, constant: 12)
        ])
        controller.view = loadingView
        return controller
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

    private func closeArtworkSearchSheet() {
        if let sheet = artworkSearchSheet, let window {
            window.endSheet(sheet)
        }
        artworkSearchSheet = nil
        artworkSearchItem = nil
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
