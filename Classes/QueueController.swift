//
//  QueueController.swift
//  Moover
//
//  Created by Damiano Galassi on 26/01/2019.
//

import Cocoa
import UserNotifications
import MP42Foundation

final class QueueController : NSWindowController, NSWindowDelegate, NSPopoverDelegate, ItemViewDelegate, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate, ExpandedTableViewDelegate, UNUserNotificationCenterDelegate, NSUserInterfaceValidations, ArtworkSelectorControllerDelegate {

    private enum MetadataLookupStatus {
        case waiting
        case parsing
        case searching
        case complete
        case needsReview

        var tooltip: String {
            switch self {
            case .waiting: return "Waiting to parse"
            case .parsing: return "Parsing filename"
            case .searching: return "Downloading metadata"
            case .complete: return "Successful lookup"
            case .needsReview: return "No match; review the title and details"
            }
        }

        var isActive: Bool {
            switch self {
            case .parsing, .searching: return true
            case .waiting, .complete, .needsReview: return false
            }
        }
    }

    static let shared = QueueController()

    private let queue: Queue
    private let prefs = QueuePreferences()
    private var outputPreferenceObservations: [NSKeyValueObservation] = []
    private var defaultsChangeObserver: NSObjectProtocol?
    private var popover: NSPopover?
    private var itemPopover: NSPopover?
    private let toolbarDelegate = QueueToolbarDelegate()
    private var pendingFilenameIdentificationItems: [QueueItem] = []
    private var filenameIdentificationTask: Task<Void, Never>?
    private var metadataLookupStatuses: [ObjectIdentifier: MetadataLookupStatus] = [:]
    private var artworkSearchSheet: NSWindow?
    private var artworkSearchItem: QueueItem?
    private var metadataEditorWindow: NSWindow?
    private var metadataEditorItem: QueueItem?
    private var metadataEditorOriginalStatus: QueueItem.Status?
    private var chapterEditorWindow: NSWindow?
    private var chapterEditorItem: QueueItem?
    private var chapterEditorOriginalStatus: QueueItem.Status?
    private var chapterEditorOriginalValues: [(Double, String)] = []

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
        popover = nil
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

        table.registerForDraggedTypes([NSPasteboard.PasteboardType.fileURL, .tableViewIndex])
        table.target = self
        table.doubleAction = #selector(handleQueueDoubleClick(_:))
        let headerTooltips = [
            "nameColumn": "Source filename.",
            "containerColumn": "Container format readiness.",
            "videoColumn": "Video format readiness.",
            "audioColumn": "Audio format readiness.",
            "textColumn": "Subtitle and text track format. A black ring means no text track is present.",
            "detailsReadinessColumn": "Metadata details readiness.",
            "artworkReadinessColumn": "Artwork readiness.",
            "chapterLookupStatusColumn": "Online chapter names were found for this file.",
            "formatColumn": "Media type: TV, Movie, or Video.",
            "metadataStatusColumn": "Parsing and online metadata lookup status.",
            "mediaNameColumn": "TV show or movie name.",
            "yearColumn": "Release year from the filename identification results.",
            "seasonColumn": "Season number. Editable for TV shows.",
            "episodeColumn": "Episode number. Editable for TV shows.",
            "infoColumn": "Show item details and editing options."
        ]
        for column in table.tableColumns {
            column.headerToolTip = headerTooltips[column.identifier.rawValue]
        }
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

            for script in self.scripts {
                script.resumeExecution(withResult: "Completed")
            }
            self.scripts.removeAll()
        }

        nc.addObserver(forName: Queue.Failed, object: queue, queue: main) { (note) in
            guard let info = note.userInfo,
                let error = info["Error"] as? Error else { return }
            self.presentError(error)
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
            scheduleFileReadinessAnalysis(for: item)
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

    func windowWillClose(_ notification: Notification) {
        guard let closedWindow = notification.object as? NSWindow else { return }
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
        case #selector(toggleOptions(_:)):
            return true
        case #selector(toggleStartStop(_:)):
            return true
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

        defaultsChangeObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: UserDefaults.standard,
            queue: .main
        ) { [weak self] _ in
            self?.refreshOutputSettingsForQueuedItems()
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
                        self.presentError(error)
                    }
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
                        doc.setQueueEditCallbacks(onSave: { [weak self, weak item] in
                            DispatchQueue.main.async {
                                guard let self, let item else { return }
                                let index = self.queue.index(of: item)
                                guard index >= 0 else { return }
                                item.status = originalStatus
                                self.remove(at: index)
                                self.updateState()
                            }
                        }, onCloseWithoutSaving: { [weak self, weak item] in
                            DispatchQueue.main.async {
                                guard let self, let item else { return }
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
                    }
                } catch {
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
        item.beginReadinessIndicatorCheck()
        scheduleFileReadinessAnalysis(for: item)
        item.setParsedMetadataResults(SublerFilenameParser.parse(from: url))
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
        if prefs.subtitles {
            item.addAction(QueueSubtitlesAction())
        }
        if prefs.organize {
            item.addAction(QueueOrganizeGroupsAction())
        }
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
        if prefs.overrideChapterNames {
            item.addAction(QueueOnlineChapterNamesAction(databaseIdentifier: prefs.chapterDatabase,
                                                         onlyIfCountsMatch: prefs.chapterNamesOnlyIfMatch))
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

    private func updateMetadataStatusCell(for item: QueueItem) {
        let row = queue.index(of: item)
        guard row >= 0,
              let column = table.tableColumns.firstIndex(where: { $0.identifier == metadataStatusColumn }) else {
            return
        }
        table.reloadData(
            forRowIndexes: IndexSet(integer: row),
            columnIndexes: IndexSet(integer: column)
        )
    }

    private func scheduleFileReadinessAnalysis(for item: QueueItem) {
        DispatchQueue.global(qos: .utility).async { [weak self, weak item] in
            guard let item else { return }
            let hadChapterData = item.hasChapterData
            item.analyzeFileReadinessForStartup()
            item.updateChapterDataAvailabilityFromFile()
            let foundChapterDataInFile = !hadChapterData && item.hasChapterData
            DispatchQueue.main.async { [weak self, weak item] in
                guard let self, let item else { return }
                let row = self.queue.index(of: item)
                if row >= 0 {
                    self.updateUI(indexes: IndexSet(integer: row))
                }
                if foundChapterDataInFile {
                    try? self.saveToDisk()
                }
            }
        }
    }

    private func scheduleFilenameIdentification(for item: QueueItem) {
        metadataLookupStatuses[ObjectIdentifier(item)] = .parsing
        item.setRemoteMetadataValidation(QueueItem.RemoteMetadataValidation(
            detailsReadiness: .unknown,
            detailsTooltip: "Checking metadata against online sources.\nAction: Wait for the lookup to finish.",
            artworkReadiness: .unknown,
            artworkTooltip: "Checking for artwork on online sources.\nAction: Wait for the lookup to finish."
        ))
        updateMetadataStatusCell(for: item)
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
                pendingFilenameIdentificationItems.removeAll()

                let identifiedItems = await withTaskGroup(of: (Int, [ParsedMediaMetadata]).self) { group in
                    for (index, item) in itemsToIdentify.enumerated() {
                        let url = item.fileURL
                        group.addTask {
                            #if SB_SANDBOX
                            let fileToken = MP42SecurityAccessToken(object: url as NSURL)
                            #endif
                            let results = await MetadataParser.collect(from: url)
                            let sublerRegexResults = results.filter { $0.collector == .sublerRegexParser }
                            let rulesBasedResults = results.filter { $0.collector == .rulesBasedFilename }
                            func describe(_ candidates: [ParsedMediaMetadata]) -> String {
                                guard !candidates.isEmpty else { return "no result" }
                                return candidates.map { candidate in
                                    "\(candidate.title ?? "<no title>") [\(candidate.confidence.rawValue), \(candidate.mediaType.rawValue), year=\(candidate.year.map(String.init) ?? "-"), season=\(candidate.season.map(String.init) ?? "-"), episode=\(candidate.episode.map(String.init) ?? "-")]"
                                }.joined(separator: " | ")
                            }
                            return (index, results)
                        }
                    }

                    var results: [(Int, [ParsedMediaMetadata])] = []
                    for await result in group {
                        results.append(result)
                    }
                    return results
                }

                for (index, results) in identifiedItems.sorted(by: { $0.0 < $1.0 }) {
                    let item = itemsToIdentify[index]
                    item.setParsedMetadataResults(results)
                    let highConfidenceAIResults = results.filter {
                        $0.collector == .appleIntelligence && $0.confidence == .high && $0.isSelectableCandidate
                    }
                    let lookupCandidates: [ParsedMediaMetadata]
                    if !highConfidenceAIResults.isEmpty {
                        lookupCandidates = highConfidenceAIResults
                    } else if let selectedCandidate = item.selectedParsedMetadataResult,
                              selectedCandidate.isConfidentIdentification {
                        lookupCandidates = [selectedCandidate]
                    } else {
                        lookupCandidates = []
                    }

                    if lookupCandidates.isEmpty {
                        item.clearRemoteMetadataValidation()
                    }
                    item.finishMetadataReadinessIndicatorCheck()
                    metadataLookupStatuses[ObjectIdentifier(item)] = lookupCandidates.isEmpty ? .complete : .searching
                    updateMetadataStatusCell(for: item)
                    self.lookupMetadataCandidates(for: item, candidates: lookupCandidates, isManualLookup: false)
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
        let row = queue.index(of: item)
        guard let candidate = item.manualMetadataCandidate,
              let title = candidate.title,
              !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            metadataLookupStatuses[ObjectIdentifier(item)] = .waiting
            updateMetadataStatusCell(for: item)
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
            updateMetadataStatusCell(for: item)
            if row >= 0 { updateUI(indexes: IndexSet(integer: row)) }
            return
        }

        metadataLookupStatuses[ObjectIdentifier(item)] = .searching
        updateMetadataStatusCell(for: item)
        if row >= 0 { updateUI(indexes: IndexSet(integer: row)) }
        lookupMetadataCandidates(for: item, candidates: [candidate], isManualLookup: true)
    }

    private func lookupMetadataCandidates(
        for item: QueueItem,
        candidates: [ParsedMediaMetadata],
        isManualLookup: Bool
    ) {
        guard !candidates.isEmpty else { return }
        item.clearFetchedMetadataForEditor()

        let pendingValidation = QueueItem.RemoteMetadataValidation(
            detailsReadiness: .unknown,
            detailsTooltip: "Checking metadata against online sources.\nAction: Wait for the lookup to finish.",
            artworkReadiness: .unknown,
            artworkTooltip: "Checking for artwork on online sources.\nAction: Wait for the lookup to finish."
        )
        item.setRemoteMetadataValidation(pendingValidation, forManualNameChange: isManualLookup)
        DispatchQueue.main.async { [weak self, weak item] in
            guard let self, let item else { return }
            let row = self.queue.index(of: item)
            if row >= 0 {
                self.updateUI(indexes: IndexSet(integer: row))
            }
        }

        let movieProvider = prefs.movieProvider
        let movieLanguage = prefs.movieProviderLanguage
        let tvProvider = prefs.tvShowProvider
        let tvLanguage = prefs.tvShowProviderLanguage

        DispatchQueue.global(qos: .utility).async { [weak self, weak item] in
            guard let self, let item else { return }
            var detailLines: [String] = []
            var artworkLines: [String] = []
            var detailsMatch = true
            var everyCandidateHasArtwork = true
            var selectedFetchedMetadata: (candidate: ParsedMediaMetadata, metadata: MP42Metadata)?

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
                    artworkLines.append("No artwork could be checked because \(source) returned no matching entry.")
                    continue
                }

                var loadedResult = found
                _ = search.loadAdditionalMetadata(found) { loadedResult = $0 }.run()

                if candidate == item.selectedParsedMetadataResult {
                    let map = loadedResult.mediaKind == .movie
                        ? MetadataPrefs.movieResultMap
                        : MetadataPrefs.tvShowResultMap
                    selectedFetchedMetadata = (
                        candidate,
                        loadedResult.mappedMetadata(to: map, keepEmptyKeys: MetadataPrefs.keepEmptyAnnotations)
                    )
                }

                let issues = self.metadataMismatches(for: loadedResult, candidate: candidate, source: source)
                if issues.isEmpty {
                    detailLines.append("\(source) matches “\(candidate.title ?? "unknown title")”.")
                } else {
                    detailsMatch = false
                    detailLines.append(contentsOf: issues)
                }

                if loadedResult.remoteArtworks.isEmpty {
                    everyCandidateHasArtwork = false
                    artworkLines.append("No artwork found on \(source) for “\(candidate.title ?? "unknown title")”.")
                } else {
                    artworkLines.append("Artwork found on \(source).")
                }
            }

            let detailsReadiness: QueueItem.FormatReadiness = detailsMatch ? .ready : .blocked
            let artworkReadiness: QueueItem.FormatReadiness = everyCandidateHasArtwork ? .ready : .blocked
            let validation = QueueItem.RemoteMetadataValidation(
                detailsReadiness: detailsReadiness,
                detailsTooltip: ((detailLines.isEmpty ? ["No confident metadata candidates were available for online verification."] : detailLines) +
                    ["Action: Review the candidate and correct its title, type, year, season, or episode if needed."])
                    .joined(separator: "\n"),
                artworkReadiness: artworkReadiness,
                artworkTooltip: ((artworkLines.isEmpty ? ["No confident metadata candidates were available for artwork lookup."] : artworkLines) +
                    ["Action: Find and add artwork for candidates with no result."])
                    .joined(separator: "\n")
            )

            if isManualLookup {
                guard item.manualMetadataCandidate == candidates.first else { return }
            } else if item.manualMetadataCandidate != nil {
                return
            }
            let metadataToCache: MP42Metadata?
            if let selectedFetchedMetadata,
               selectedFetchedMetadata.candidate == item.selectedParsedMetadataResult {
                metadataToCache = selectedFetchedMetadata.metadata
            } else {
                metadataToCache = nil
            }
            item.setRemoteMetadataValidation(validation, forManualNameChange: isManualLookup)
            DispatchQueue.main.async {
                if isManualLookup, item.manualMetadataCandidate != candidates.first { return }
                if !isManualLookup, item.manualMetadataCandidate != nil { return }
                if let metadataToCache {
                    item.cacheFetchedMetadataForEditor(metadataToCache)
                    if self.metadataEditorItem === item,
                       let file = item.mp4File,
                       let editor = self.metadataEditorWindow?.contentViewController as? MovieViewController,
                       let fetchedMetadata = item.takeFetchedMetadataForEditor() {
                        file.metadata.merge(fetchedMetadata, overwrite: MetadataPrefs.overwriteExistingAnnotations)
                        editor.metadata = file.metadata
                    }
                }
                self.metadataLookupStatuses[ObjectIdentifier(item)] = detailsMatch ? .complete : .needsReview
                self.updateMetadataStatusCell(for: item)
                let row = self.queue.index(of: item)
                if row >= 0 {
                    self.updateUI(indexes: IndexSet(integer: row))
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

    private func metadataMismatches(for result: MetadataResult, candidate: ParsedMediaMetadata, source: String) -> [String] {
        var issues: [String] = []
        let expectedTitle = candidate.title ?? "unknown title"
        let sourceTitle = candidate.mediaType == .tv
            ? (result[.seriesName] as? String ?? result[.name] as? String)
            : result[.name] as? String

        if let sourceTitle {
            if normalizedMetadataTitle(sourceTitle) != normalizedMetadataTitle(expectedTitle) {
                issues.append("Name differs on \(source): AI says “\(expectedTitle)”; source says “\(sourceTitle)”.")
            }
        } else {
            issues.append("No title was returned by \(source) for “\(expectedTitle)”.")
        }

        let expectedKind: MediaKind = candidate.mediaType == .tv ? .tvShow : .movie
        if result.mediaKind != expectedKind {
            issues.append("Type differs on \(source): AI says \(expectedKind.description); source says \(result.mediaKind.description).")
        }

        if let expectedYear = candidate.year, let sourceYear = metadataYear(result[.releaseDate]), expectedYear != sourceYear {
            issues.append("Year differs on \(source): AI says \(expectedYear); source says \(sourceYear). Is this correct?")
        }
        if let expectedSeason = candidate.season, let sourceSeason = result[.season] as? Int, expectedSeason != sourceSeason {
            issues.append("Season is different on \(source): AI says \(expectedSeason); source says \(sourceSeason). Is this correct?")
        }
        if let expectedEpisode = candidate.episode, let sourceEpisode = result[.episodeNumber] as? Int, expectedEpisode != sourceEpisode {
            issues.append("Episode is different on \(source): AI says \(expectedEpisode); source says \(sourceEpisode). Is this correct?")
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

    private var scripts: [NSScriptCommand] = []

    func add(script: NSScriptCommand) {
        scripts.append(script)
    }

    var status: Queue.Status {
        get {
            return queue.status
        }
    }

    var count: Int {
        get {
            return queue.count
        }
    }

    func items(at indexes: IndexSet) -> [QueueItem] {
        return queue.items(at: indexes)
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

        if !(undo.isUndoing || undo.isRedoing) {
            if prefs.autoStart {
                start(self)
            }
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

    /// Creates a popover with the queue options.
    private func createOptionsPopover() {
        if popover == nil {
            let p = NSPopover()
            p.contentViewController = OptionsViewController(options: prefs)
            p.animates = true
            p.behavior = NSPopover.Behavior.semitransient
            p.delegate = self

            popover = p
        }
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
        return popover == self.popover
    }

    func popoverDidClose(_ notification: Notification) {
        guard let closedPopover = notification.object as? NSPopover
            else { return }

        if popover == closedPopover {
            popover = nil
        }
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

    private func updateUI(indexes: IndexSet) {
        table.reloadData(forRowIndexes: indexes, columnIndexes: IndexSet(integersIn: 0..<table.numberOfColumns))
        updateState()
    }

    private func updateUI() {
        table.reloadData()
        updateState()
    }

    private func updateState() {
        if queue.status != .working {
            if queue.count == 1 {
                statusLabel.stringValue = NSLocalizedString("1 item in queue", comment: "")
            } else {
                statusLabel.stringValue = String.localizedStringWithFormat(NSLocalizedString("%lu items in queue.", comment: ""), queue.count)
            }
        }
        if let startStopItem = window?.toolbar?.items.first(where: { $0.itemIdentifier == .queueStartStop }) {
            startStopItem.isEnabled = queue.status == .working || queue.readyCount > 0
        }
        updateDockTile()
    }

    @IBAction func start(_ sender: Any?) {
        if queue.status == .working {
            return
        }
        guard queue.readyCount > 0 else {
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

        queue.start()
    }

    private func confirmOverwrite(sourceURL: URL, destinationURL: URL) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = NSLocalizedString("A file already exists at the destination.", comment: "Overwrite confirmation")
        alert.informativeText = "\(destinationURL.lastPathComponent)\n\n\(destinationURL.path)\n\n" +
            NSLocalizedString("Do you want to replace it?", comment: "Overwrite confirmation")
        alert.addButton(withTitle: NSLocalizedString("Cancel", comment: "Overwrite confirmation"))
        alert.addButton(withTitle: NSLocalizedString("Overwrite", comment: "Overwrite confirmation"))
        return alert.runModal() == .alertSecondButtonReturn
    }

    @IBAction func stop(_ sender: Any?) {
        queue.stop()
    }

    @IBAction func toggleStartStop(_ sender: Any?) {
        if queue.status == .working {
            stop(self)
        } else {
            start(self)
        }
    }

    @IBAction func toggleOptions(_ sender: Any?) {
        guard let window = self.window else { return }
        createOptionsPopover()

        if let p = popover, p.isShown == false {
            let toolbarItem = window.toolbar?.visibleItems?.first(where: { $0.itemIdentifier == .queueSettings })
            let target = ((toolbarItem?.view?.window) != nil) ? toolbarItem?.view : window.contentView

            if #available(macOS 14, *) {
                if let toolbarItem, let toolbar = window.toolbar, toolbar.isVisible == true {
                    p.show(relativeTo: toolbarItem)
                } else if let target {
                    p.show(relativeTo: target.bounds, of: target, preferredEdge: .maxY)
                }
            } else if let target {
                p.show(relativeTo: target.bounds, of: target, preferredEdge: .maxY)
            }
        } else {
            popover?.close()
            popover = nil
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
    private let metadataStatusColumn = NSUserInterfaceItemIdentifier(rawValue: "metadataStatusColumn")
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
            switch item.status {
            case .ready:
                statusImage = docImg
                statusDescription = "Idle"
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
                statusDescription = "Complete"
                isSpinning = false
            case .failed:
                statusImage = queueStatusSymbol("xmark.circle.fill")
                statusDescription = "Failed"
                isSpinning = false
            case .cancelled:
                statusImage = queueStatusSymbol("xmark.circle.fill")
                statusDescription = "Cancelled"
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
            setStatusIndicatorImage(indicator, in: cell, image: statusImage, spins: isSpinning)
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
            cell?.toolTip = "Original filename: \(item.fileURL.lastPathComponent)"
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
            if columnIdentifier == textColumn && readiness == .notApplicable {
                let ringImage = NSImage(size: NSSize(width: 18, height: 18))
                ringImage.lockFocus()
                let ring = NSBezierPath(ovalIn: NSRect(x: 1.5, y: 1.5, width: 15, height: 15))
                NSColor.white.setFill()
                ring.fill()
                NSColor.black.setStroke()
                ring.lineWidth = 1.25
                ring.stroke()
                ringImage.unlockFocus()
                ringImage.isTemplate = false
                indicator.image = ringImage
                indicator.contentTintColor = nil
            } else {
                let symbolName: String
                switch readiness {
                case .unchanged, .ready, .minorIssues:
                    symbolName = "checkmark.circle.fill"
                case .blocked:
                    symbolName = "xmark.circle.fill"
                case .notApplicable, .unknown:
                    symbolName = "circle.fill"
                }
                indicator.image = queueStatusSymbol(symbolName)
                indicator.contentTintColor = readiness.color
            }
            let indicatorToolTip: String?
            switch columnIdentifier {
            case containerColumn: indicatorToolTip = item.containerFormatTooltip
            case videoColumn: indicatorToolTip = item.videoFormatTooltip
            case audioColumn: indicatorToolTip = item.audioFormatTooltip
            case textColumn: indicatorToolTip = item.subtitleFormatTooltip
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
        if tableColumn?.identifier == metadataStatusColumn {
            guard let cell = tableView.makeView(withIdentifier: metadataStatusColumn, owner: self) as? NSTableCellView else {
                return nil
            }

            let status = metadataLookupStatuses[ObjectIdentifier(queue.item(at: row))] ?? .waiting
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
            let statusImage: NSImage?
            switch status {
            case .waiting:
                statusImage = queueStatusSymbol("magnifyingglass")
                indicator.contentTintColor = .secondaryLabelColor
            case .parsing, .searching:
                statusImage = NSImage(named: "EncodeWorking")
                indicator.contentTintColor = nil
            case .complete:
                statusImage = queueStatusSymbol("checkmark.circle.fill")
                indicator.contentTintColor = .systemGreen
            case .needsReview:
                statusImage = queueStatusSymbol("questionmark.circle")
                indicator.contentTintColor = .systemOrange
            }
            setStatusIndicatorImage(indicator, in: cell, image: statusImage, spins: status.isActive)
            indicator.toolTip = status.tooltip
            cell.toolTip = status.tooltip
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
            let quality = item.chapterNameQuality
            let lookupOutcome = item.chapterLookupOutcome
            switch lookupOutcome {
            case .searching:
                indicator.image = queueStatusSymbol("arrow.triangle.2.circlepath")
                indicator.contentTintColor = .systemOrange
            case .notChecked, .found, .notFound, .failed:
                indicator.image = quality != .none || lookupOutcome == .found
                    ? queueStatusSymbol("checkmark.circle.fill")
                    : queueStatusSymbol("circle")
                switch quality {
                case .none:
                    indicator.contentTintColor = .secondaryLabelColor
                case .medium:
                    indicator.contentTintColor = QueueItem.FormatReadiness.minorIssues.color
                case .high:
                    indicator.contentTintColor = .systemBlue
                }
            }
            let tooltip: String
            switch quality {
            case .none:
                tooltip = "No chapter data found"
            case .medium:
                tooltip = "Chapter data is present, but the names look generic"
            case .high:
                tooltip = "Chapter data has descriptive names"
            }
            let lookupDescription: String
            switch lookupOutcome {
            case .notChecked:
                lookupDescription = "Online chapter lookup has not completed"
            case .searching:
                lookupDescription = "Online chapter lookup is in progress"
            case .found:
                lookupDescription = "Online chapter lookup succeeded"
            case .notFound:
                lookupDescription = "Online chapter lookup found no matching chapters"
            case .failed:
                lookupDescription = "Online chapter lookup failed"
            }
            let fullTooltip = "\(tooltip). \(lookupDescription)."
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
            cell.toolTip = "TV season number. Editable when Format is TV."
            cell.subviews.compactMap { $0 as? NSTextField }.first?.toolTip = cell.toolTip
            return cell
        }
        if tableColumn?.identifier == episodeColumn {
            let item = queue.item(at: row)
            guard let cell = tableView.makeView(withIdentifier: episodeColumn, owner: self) as? NSTableCellView else { return nil }
            configureNumberEditor(in: cell, identifier: episodeEditorIdentifier, row: row, value: item.episodeNumber, isEditable: item.format == .tv)
            cell.toolTip = "TV episode number. Editable when Format is TV."
            cell.subviews.compactMap { $0 as? NSTextField }.first?.toolTip = cell.toolTip
            return cell
        }
        if tableColumn?.identifier == infoColumn {
            let cell = tableView.makeView(withIdentifier: infoColumn, owner: self)
            cell?.toolTip = "Show existing details and open the full editor."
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

        for index in 0..<item.parsedMetadataResultCount {
            guard let candidate = item.parsedMetadataResult(at: index),
                  candidate.isSelectableCandidate && (!item.hasHighConfidenceParsedMetadata || candidate.confidence == .high) else {
                continue
            }
            // Keep the selected combo value focused on the parser's title field.
            // The parser/source details remain available in the candidate list's ordering and logs.
            let menuItem = NSMenuItem(title: candidate.title ?? "", action: nil, keyEquivalent: "")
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
            editor.formatter = numberFormatter()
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
        editor.stringValue = value.map(String.init) ?? ""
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
        editor.stringValue = value
        editor.isEditable = isEditable
        editor.isSelectable = true
    }

    private func numberFormatter() -> NumberFormatter {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.allowsFloats = false
        formatter.usesGroupingSeparator = false
        formatter.minimum = 0
        return formatter
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard let editor = notification.object as? NSTextField,
              editor.tag >= 0,
              editor.tag < queue.count else { return }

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
                    controller.onChapterContentChanged = { [weak self, weak item, weak controller] in
                        guard let self, let item, let controller else { return }
                        item.chapterNameQuality = ChapterNameQuality.classify(chapters: controller.track.chapters.map {
                            (title: $0.title, timestamp: $0.timestamp)
                        })
                        let row = self.queue.index(of: item)
                        if row >= 0 { self.updateUI(indexes: IndexSet(integer: row)) }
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
                        file.metadata.merge(fetchedMetadata, overwrite: MetadataPrefs.overwriteExistingAnnotations)
                    }
                    let metadataController = MovieViewController(mp4: file, metadata: file.metadata, metadataOnly: true)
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
