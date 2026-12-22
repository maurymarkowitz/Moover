import Foundation
import AppKit
import MP42Foundation

/// Transient provider search state; downloaded selections are retained separately by QueueItem.
/// Accessed on the main thread with the rest of the queue's presentation state.
final class QueueSubtitleLookup {
    enum Status {
        case waiting, searching, found, notFound, failed, notConfigured, disabled, cancelled
    }

    private(set) var status: Status = .waiting
    private(set) var results: [SubtitlesResult] = []
    private(set) var foundProviders: [String] = []
    private(set) var message = "Waiting for metadata lookup to finish."
    private(set) var generation = UUID()
    private(set) var cancellation = SubtitleWorkCancellation()

    func reset() {
        cancellation.cancel()
        cancellation = SubtitleWorkCancellation()
        generation = UUID()
        status = .waiting
        results = []
        foundProviders = []
        message = "Waiting for metadata lookup to finish."
    }

    func cancel() {
        reset()
        cancellation.cancel()
        status = .cancelled
        message = "Subtitle lookup was stopped."
    }

    func skip(_ status: Status, message: String) {
        self.status = status
        self.message = message
    }

    func begin() -> UUID {
        status = .searching
        message = "Searching for subtitles."
        return generation
    }

    func finish(_ responses: [(String, SubtitleServiceResponse)], generation: UUID) {
        guard self.generation == generation else { return }
        var found: [SubtitlesResult] = []
        var providers: [String] = []
        var lines: [String] = []
        var failed = false
        for (provider, response) in responses {
            switch response {
            case .results(let results):
                found.append(contentsOf: results)
                if !results.isEmpty && !providers.contains(provider) { providers.append(provider) }
                lines.append("\(provider): \(results.count) subtitle files found.")
            case .noResults:
                lines.append("\(provider): no matching subtitles.")
            case .failure(let error):
                failed = true
                lines.append("\(provider): \(error.localizedDescription)")
            }
        }
        results = found
        foundProviders = providers
        status = !found.isEmpty ? .found : (failed ? .failed : .notFound)
        message = lines.joined(separator: "\n")
        if !found.isEmpty {
            message += "\nSubtitles are available online; no files have been downloaded."
        }
    }

    /// Downloads survive queue restoration and search resets; provider results do not.
    /// The addition indicator must describe queued tracks, independently of a fresh search.
    func hasCurrentSelection(_ pending: [PendingQueueSubtitle]) -> Bool {
        !pending.isEmpty
    }

    static func canSearch(query: SubtitleLookupQuery, metadataCompleted: Bool) -> Bool {
        metadataCompleted || hasIdentifier(query) || query.openSubtitlesHash != nil
    }

    static func hasIdentifier(_ query: SubtitleLookupQuery) -> Bool {
        query.imdbID?.isEmpty == false || query.tmdbID?.isEmpty == false
    }

    /// Reads IDs independently of filename-parser selection, including ID-only metadata.
    static func embeddedQuery(fileURL: URL, metadata: MP42Metadata?, language: String) -> SubtitleLookupQuery? {
        guard let metadata else { return nil }
        func string(_ identifier: String) -> String? {
            metadata.metadataItemsFiltered(byIdentifier: identifier).first?.stringValue
        }
        let originalHash = metadata.freeformStrings(name: "ORIGINAL_HASH").compactMap(SubtitleFileHash.normalized).first
        let query = SubtitleLookupQuery(
            fileURL: fileURL,
            mediaType: metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyMediaKind).first?.numberValue?.intValue == MediaKind.tvShow.rawValue ? .tv : nil,
            language: language,
            imdbID: string(MP42MetadataKeyIMDB),
            tmdbID: string(MP42MetadataKeyTMDB),
            tvdbID: string(MP42MetadataKeyTVDB),
            season: metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyTVSeason).first?.numberValue?.intValue,
            episode: metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyTVEpisodeNumber).first?.numberValue?.intValue,
            videoFileName: metadata.freeformStrings(name: "ORIGINAL_FILENAME").first ?? fileURL.lastPathComponent,
            openSubtitlesHash: originalHash,
            hashCalculationCompleted: originalHash != nil
        )
        return hasIdentifier(query) || originalHash != nil ? query : nil
    }

    static func query(for item: QueueItem, language: String) -> SubtitleLookupQuery {
        let candidate = item.selectedParsedMetadataResult
        return SubtitleLookupQuery(
            fileURL: item.fileURL,
            mediaType: item.format == .tv ? .tv : (item.format == .movie ? .movie : nil),
            title: item.mediaName.isEmpty ? nil : item.mediaName,
            year: item.yearNumber,
            language: language,
            imdbID: candidate?.imdbID,
            tmdbID: candidate?.tmdbID.map(String.init),
            tvdbID: candidate?.tvdbID.map(String.init),
            season: item.seasonNumber,
            episode: item.episodeNumber,
            videoFileName: item.subtitleLookupFilename,
            openSubtitlesHash: item.subtitleFileHash,
            hashCalculationCompleted: true
        )
    }
}

struct QueueSubtitleSettings: Equatable {
    enum Provider: String, CaseIterable {
        case openSubtitles, wyzie, subDL, subSource

        var title: String {
            switch self {
            case .openSubtitles: return "OpenSubtitles"
            case .wyzie: return "Wyzie"
            case .subDL: return "SubDL"
            case .subSource: return "SubSource"
            }
        }
    }

    var enabled: Bool
    var provider: Provider
    var language: String
    var openSubtitlesKey: String
    var wyzieKey: String
    var subDLKey: String = ""
    var subSourceKey: String = ""
    var additionalLanguages: [String] = []
    var removeUnselectedLanguages: Bool = false
    var searchLocalFiles: Bool = true
    var useVobSub: Bool = true
    var keepVobSub: Bool = true
    var removeAllVobSub: Bool = false

    var selectedLanguages: [String] {
        ([language] + additionalLanguages).reduce(into: [String]()) { result, code in
            if !code.isEmpty && !result.contains(code) { result.append(code) }
        }
    }

    var needsMetadataIdentifiers: Bool {
        enabled && !selectedLanguages.isEmpty && provider == .wyzie && !wyzieKey.isEmpty
    }

    var savePolicy: SubtitleSavePolicy {
        SubtitleSavePolicy(mainLanguage: language, languages: selectedLanguages,
            removeAll: false,
            removeUnselected: removeUnselectedLanguages,
            searchLocalFiles: searchLocalFiles, useVobSub: useVobSub, keepVobSub: keepVobSub, removeAllVobSub: removeAllVobSub)
    }

    func applying(_ policy: SubtitleSavePolicy) -> Self {
        var settings = self
        settings.language = policy.mainLanguage
        settings.additionalLanguages = policy.languages.filter { $0 != policy.mainLanguage }
        settings.removeUnselectedLanguages = policy.removeUnselected
        settings.searchLocalFiles = policy.searchLocalFiles
        settings.useVobSub = policy.useVobSub
        settings.keepVobSub = policy.keepVobSub
        settings.removeAllVobSub = policy.removeAllVobSub
        return settings
    }

    private static let credentials = SubtitleCredentialPreferences(defaults: .standard)

    /// Reading a language preference must never trigger credential access.
    static var lookupLanguage: String {
        UserDefaults.standard.string(forKey: "MooverSubtitleLanguage") ?? "en"
    }

    /// Normal lookups read only the selected providers; settings can request every field.
    static func load(includeAllCredentials: Bool = false) -> Self {
        let defaults = UserDefaults.standard
        let environment = ProcessInfo.processInfo.environment
        let enabled = defaults.object(forKey: "MooverSubtitleLookupEnabled") as? Bool ?? true
        let provider = Provider(rawValue: defaults.string(forKey: "MooverSubtitleProvider") ?? "") ?? .openSubtitles
        func key(_ account: String, environmentName: String, selected: Bool) -> String {
            guard includeAllCredentials || (enabled && selected) else { return "" }
            if let value = environment[environmentName] { return value }
            return credentials.value(for: account)
        }
        return Self(
            enabled: enabled,
            provider: provider,
            language: lookupLanguage,
            openSubtitlesKey: key("OpenSubtitles", environmentName: "OPENSUBTITLES_API_KEY", selected: provider == .openSubtitles),
            wyzieKey: key("Wyzie", environmentName: "WYZIE_API_KEY", selected: provider == .wyzie),
            subDLKey: key("SubDL", environmentName: "SUBDL_API_KEY", selected: provider == .subDL),
            subSourceKey: key("SubSource", environmentName: "SUBSOURCE_API_KEY", selected: provider == .subSource),
            additionalLanguages: defaults.stringArray(forKey: "MooverSubtitleAdditionalLanguages") ?? [],
            removeUnselectedLanguages: defaults.bool(forKey: "MooverSubtitleRemoveUnselected"),
            searchLocalFiles: Prefs.subtitleSearchLocalFiles,
            useVobSub: Prefs.subtitleConvertBitmap,
            keepVobSub: Prefs.subtitleKeepVobSub,
            removeAllVobSub: Prefs.subtitleRemoveAllVobSub
        )
    }

    func save() throws {
        let environment = ProcessInfo.processInfo.environment
        func saveKey(_ value: String, account: String, environmentName: String) throws {
            // Environment overrides do not need to be copied into preferences.
            if environment[environmentName] == value { return }
            Self.credentials.set(value, for: account)
        }
        try saveKey(openSubtitlesKey, account: "OpenSubtitles", environmentName: "OPENSUBTITLES_API_KEY")
        try saveKey(wyzieKey, account: "Wyzie", environmentName: "WYZIE_API_KEY")
        try saveKey(subDLKey, account: "SubDL", environmentName: "SUBDL_API_KEY")
        try saveKey(subSourceKey, account: "SubSource", environmentName: "SUBSOURCE_API_KEY")
        let defaults = UserDefaults.standard
        defaults.set(enabled, forKey: "MooverSubtitleLookupEnabled")
        defaults.set(provider.rawValue, forKey: "MooverSubtitleProvider")
        defaults.set(language, forKey: "MooverSubtitleLanguage")
        defaults.set(additionalLanguages.filter { $0 != language }, forKey: "MooverSubtitleAdditionalLanguages")
        defaults.removeObject(forKey: "MooverSubtitleRemoveAll")
        defaults.set(removeUnselectedLanguages, forKey: "MooverSubtitleRemoveUnselected")
        Prefs.subtitleSearchLocalFiles = searchLocalFiles
        Prefs.subtitleConvertBitmap = useVobSub
        Prefs.subtitleKeepVobSub = keepVobSub
        Prefs.subtitleRemoveAllVobSub = removeAllVobSub
    }

    var services: [(String, SubtitleService)] {
        var services: [(String, SubtitleService)] = []
        if provider == .openSubtitles, !openSubtitlesKey.isEmpty {
            services.append(("OpenSubtitles", SubtitlesOpenSubtitles(apiKey: openSubtitlesKey)))
        }
        if provider == .wyzie, !wyzieKey.isEmpty {
            services.append(("Wyzie", SubtitlesWyzie(apiKey: wyzieKey)))
        }
        if provider == .subDL, !subDLKey.isEmpty {
            services.append(("SubDL", SubtitlesSubDL(apiKey: subDLKey)))
        }
        if provider == .subSource, !subSourceKey.isEmpty {
            services.append(("SubSource", SubtitlesSubSource(apiKey: subSourceKey)))
        }
        return services
    }


}


/// Uses the same language-name mapping as the metadata provider preferences.
final class SubtitleLanguageSelectionView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    private let table = NSTableView()
    private let ocrManager = OCRManager.shared
    private var ocrObserver: NSObjectProtocol?
    private var ocrLanguagesByCode: [String: OCRLanguage] {
        Dictionary(ocrManager.languages.map { ($0.langCode, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private enum Row {
        case section(String)
        case language(String)
    }

    private var rows: [Row] = []
    private var selected: Set<String>
    var onSelectionChanged: (([String]) -> Void)?
    var isEnabled = true {
        didSet { table.reloadData() }
    }

    var selectedLanguages: [String] {
        MP42Languages.orderedPracticalLanguageTags(Array(selected), preservingOtherLanguages: true)
    }

    init(selectedLanguages: [String]) {
        selected = Set(selectedLanguages.filter { !$0.isEmpty }.map(SubtitleSavePolicy.normalized))
        super.init(frame: NSRect(x: 0, y: 0, width: 460, height: 260))
        let scroll = NSScrollView(frame: .zero)
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        let languageColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("language"))
        languageColumn.title = NSLocalizedString("Languages", comment: "Subtitle language column")
        languageColumn.width = 307.5
        table.addTableColumn(languageColumn)
        let ocrColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("ocr"))
        ocrColumn.title = NSLocalizedString("OCR data", comment: "OCR language data column")
        ocrColumn.width = 130
        table.addTableColumn(ocrColumn)
        table.frame = NSRect(x: 0, y: 0, width: 440, height: 260)
        table.headerView = NSTableHeaderView(frame: NSRect(x: 0, y: 0, width: 440, height: 24))
        table.rowHeight = 24
        table.dataSource = self
        table.delegate = self
        table.allowsEmptySelection = true
        table.floatsGroupRows = false
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.setAccessibilityLabel("Subtitle languages")
        scroll.documentView = table
        addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        ocrObserver = NotificationCenter.default.addObserver(forName: OCRManager.updateNotification,
                                                              object: nil,
                                                              queue: .main) { [weak self] _ in
            self?.table.reloadData()
        }
        rebuildRows()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        if let ocrObserver { NotificationCenter.default.removeObserver(ocrObserver) }
    }

    private func rebuildRows() {
        let preferred = MP42Languages.preferredPracticalLanguageTags()
        let preferredSet = Set(preferred)
        let unselected = MP42Languages.practicalLanguageTags.filter {
            !selected.contains($0) && !preferredSet.contains($0)
        }
        let unselectedPreferred = preferred.filter { !selected.contains($0) }

        rows = [.section("Selected")]
        rows += selectedLanguages.map(Row.language)
        rows.append(.section("Common"))
        rows += unselectedPreferred.map(Row.language)
        rows += unselected.filter { MP42Languages.practicalLanguagePriority(for: $0) < 2 }.map(Row.language)
        rows.append(.section("Other languages"))
        rows += unselected.filter { MP42Languages.practicalLanguagePriority(for: $0) == 2 }.map(Row.language)
        table.reloadData()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
        if case .section = rows[row] { return true }
        return false
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        if case .section = rows[row] { return 28 }
        return 24
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = NSTableCellView()
        switch rows[row] {
        case .section(let title):
            guard tableColumn?.identifier.rawValue != "ocr" else { return cell }
            let label = NSTextField(labelWithString: title)
            label.font = .boldSystemFont(ofSize: NSFont.smallSystemFontSize)
            label.textColor = .secondaryLabelColor
            let line = NSBox()
            line.boxType = .separator
            for view in [label, line] {
                view.translatesAutoresizingMaskIntoConstraints = false
                cell.addSubview(view)
            }
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 6),
                label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                line.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: 8),
                line.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -6),
                line.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
            ])
        case .language(let code):
            if tableColumn?.identifier.rawValue == "ocr" {
                if let item = ocrLanguagesByCode[code] {
                    let actionCell = OCRLanguageActionCellView(item: item)
                    cell.addSubview(actionCell)
                    actionCell.translatesAutoresizingMaskIntoConstraints = false
                    NSLayoutConstraint.activate([
                        actionCell.leadingAnchor.constraint(equalTo: cell.leadingAnchor),
                        actionCell.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
                        actionCell.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
                    ])
                }
            } else {
                let name = MP42Languages.defaultManager.practicalLanguageName(for: code)
                let button = NSButton(checkboxWithTitle: name, target: self, action: #selector(toggleLanguage(_:)))
                button.isEnabled = isEnabled
                button.identifier = NSUserInterfaceItemIdentifier(code)
                button.state = selected.contains(code) ? .on : .off
                button.translatesAutoresizingMaskIntoConstraints = false
                cell.addSubview(button)
                NSLayoutConstraint.activate([
                    button.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 6),
                    button.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -6),
                    button.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                    button.heightAnchor.constraint(equalToConstant: 20)
                ])
            }
        }
        return cell
    }

    @objc private func toggleLanguage(_ sender: NSButton) {
        guard let code = sender.identifier?.rawValue else { return }
        if sender.state == .on { selected.insert(code) } else { selected.remove(code) }
        rebuildRows()
        onSelectionChanged?(selectedLanguages)
    }
}

private final class OCRLanguageActionCellView: NSView {
    private let item: OCRLanguage
    private let button = NSButton(title: "", target: nil, action: nil)

    init(item: OCRLanguage) {
        self.item = item
        super.init(frame: .zero)
        button.target = self
        button.action = #selector(buttonPressed(_:))
        button.controlSize = .small
        button.translatesAutoresizingMaskIntoConstraints = false
        addSubview(button)
        NSLayoutConstraint.activate([
            button.leadingAnchor.constraint(equalTo: leadingAnchor),
            button.trailingAnchor.constraint(equalTo: trailingAnchor),
            button.topAnchor.constraint(equalTo: topAnchor),
            button.bottomAnchor.constraint(equalTo: bottomAnchor),
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: 100),
            button.heightAnchor.constraint(equalToConstant: 22)
        ])
        updateTitle()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func updateTitle() {
        switch item.status {
        case .available: button.title = NSLocalizedString("Get", comment: "Download OCR language data")
        case .downloading: button.title = NSLocalizedString("Cancel Download", comment: "Cancel OCR language data download")
        case .downloaded: button.title = NSLocalizedString("Remove", comment: "Remove OCR language data")
        }
    }

    @objc private func buttonPressed(_ sender: NSButton) {
        switch item.status {
        case .available: OCRManager.shared.download(item: item)
        case .downloading: OCRManager.shared.cancelDownload(item: item)
        case .downloaded: try? OCRManager.shared.removeDownload(item: item)
        }
        updateTitle()
    }
}

struct SubtitleEditorModel {
    struct Release {
        let name: String
        var results: [SubtitlesResult]
    }

    struct LanguageRow {
        let code: String
        let result: SubtitlesResult?
        let exists: Bool
        let local: Bool
        let downloaded: Bool
        var checked: Bool

        var hasSource: Bool { exists || local || result != nil }
        var hasRetainableSource: Bool { exists || local }
    }

    let releases: [Release]
    let preferredLanguages: [String]
    let existingLanguages: Set<String>
    private let availableSourceLanguageOrder: [String]
    private let pending: [PendingQueueSubtitle]
    private let availablePendingIDs: Set<UUID>
    private let pendingResults: [SubtitlesResult]
    private let sourceSubtitles: [SubtitleSourceSummary]
    private var sourcePolicy: SubtitleSavePolicy
    private var resultSelections: [String: Bool] = [:]
    var removeUnselected: Bool
    private(set) var selectedIndex = 0
    private(set) var rows: [LanguageRow] = []

    init(results: [SubtitlesResult], fileName: String, settings: QueueSubtitleSettings, existingLanguages: [String], sources: [SubtitleSourceSummary] = [], pending: [PendingQueueSubtitle], policy: SubtitleSavePolicy, availablePending: [PendingQueueSubtitle]? = nil) {
        self.pending = pending
        self.availablePendingIDs = Set((availablePending ?? pending).map(\.id))
        self.sourceSubtitles = sources.isEmpty
            ? existingLanguages.map { SubtitleSourceSummary(format: kMP42SubtitleCodecType_3GText, language: $0) }
            : sources
        self.sourcePolicy = policy
        var available = results
        for subtitle in pending where !available.contains(where: { Self.matches(subtitle, result: $0) }) {
            let identity = subtitle.selectionID?.split(separator: ":", maxSplits: 1).map(String.init)
            let source = identity?.count == 2 ? identity?.first ?? "Downloaded" : "Downloaded"
            let id = identity?.count == 2 ? identity?.last ?? subtitle.id.uuidString : subtitle.id.uuidString
            available.append(SubtitlesResult(
                id: id,
                downloadURL: nil, language: subtitle.language, format: subtitle.format,
                source: source,
                release: subtitle.title))
        }
        pendingResults = available.filter { result in pending.contains { Self.matches($0, result: result) } }
        let results = available
        preferredLanguages = settings.selectedLanguages.map(SubtitleSavePolicy.normalized)
        self.existingLanguages = Set((existingLanguages + self.sourceSubtitles.filter { !$0.isLocal }.map(\.language))
            .map(SubtitleSavePolicy.normalized))
        availableSourceLanguageOrder = (existingLanguages + self.sourceSubtitles.map(\.language))
            .map(SubtitleSavePolicy.normalized)
            .reduce(into: [String]()) { ordered, language in
                if !language.isEmpty && !ordered.contains(language) { ordered.append(language) }
            }
        self.removeUnselected = policy.removeUnselected
        let languageOrder = settings.selectedLanguages + results.map(\.language).filter { !settings.selectedLanguages.contains($0) }
        var ordered: [SubtitlesResult] = []
        var seen: Set<String> = []
        for language in languageOrder {
            for result in SubtitleRanking.ordered(results, fileName: fileName, language: language) {
                if seen.insert(Self.selectionID(result)).inserted { ordered.append(result) }
            }
        }
        var grouped: [Release] = []
        var indices: [String: Int] = [:]
        for result in ordered {
            let name = result.release ?? result.fileName ?? result.media ?? result.id
            let key = (result.source ?? "") + ":" + Self.releaseKey(name, language: result.language)
            if let index = indices[key] {
                grouped[index].results.append(result)
            } else {
                indices[key] = grouped.count
                grouped.append(Release(name: name, results: [result]))
            }
        }
        releases = grouped
        let index = grouped.firstIndex { release in
            release.results.contains { result in
                pending.contains { Self.matches($0, result: result) }
            }
        } ?? 0
        selectRelease(index)
    }

    static func selectionID(_ result: SubtitlesResult) -> String {
        (result.source ?? "") + ":" + result.id
    }

    /// Stable IDs let restored downloads be represented without a live or expiring provider URL.
    static func matches(_ pending: PendingQueueSubtitle, result: SubtitlesResult) -> Bool {
        if result.source == "Downloaded", result.id == pending.id.uuidString { return true }
        if let id = pending.selectionID { return id == selectionID(result) }
        return SubtitleSavePolicy.normalized(pending.language) == SubtitleSavePolicy.normalized(result.language)
            && (pending.title == result.release || pending.title == result.fileName)
    }

    private static func releaseKey(_ name: String, language: String) -> String {
        var value = name.lowercased()
        for suffix in [".srt", ".ass", ".ssa"] where value.hasSuffix(suffix) { value.removeLast(suffix.count) }
        // Providers often append a language tag to otherwise identical release names.
        for suffix in ["." + language.lowercased(), "-" + language.lowercased(), "_" + language.lowercased()] where value.hasSuffix(suffix) {
            value.removeLast(suffix.count)
        }
        return value
    }

    mutating func selectRelease(_ index: Int) {
        selectedIndex = index
        let results = releases.indices.contains(index) ? releases[index].results : []
        let codes = Set(preferredLanguages + availableSourceLanguageOrder)
        let selected = preferredLanguages.filter { codes.contains($0) }
        let remaining = codes.subtracting(selected)
        let systemPreferred = MP42Languages.preferredPracticalLanguageTags(available: Array(remaining))
        let practicalOrder = MP42Languages.orderedPracticalLanguageTags(Array(remaining), preservingOtherLanguages: true)
        var orderedCodes = selected + systemPreferred
        for code in practicalOrder where !orderedCodes.contains(code) {
            orderedCodes.append(code)
        }
        rows = orderedCodes.map { code in
            let result = results.first { SubtitleSavePolicy.normalized($0.language) == code }
                ?? pendingResults.first { SubtitleSavePolicy.normalized($0.language) == code }
            let downloaded = result.map { result in pending.contains { Self.matches($0, result: result) } } ?? false
            let deletedDownload = result.map { result in
                pending.contains { Self.matches($0, result: result) && !availablePendingIDs.contains($0.id) }
            } ?? false
            let matchingSources = sourceSubtitles.filter { SubtitleSourceSummary.matches($0.language, code) }
            let exists = matchingSources.contains { !$0.isLocal }
            let local = matchingSources.contains { $0.isLocal }
            let presentSources = matchingSources.filter { !$0.isAvailableOnly }
            let checked: Bool
            if matchingSources.isEmpty {
                let selected = result.flatMap { resultSelections[Self.selectionID($0)] }
                checked = selected ?? (!deletedDownload && (downloaded || (preferredLanguages.contains(code) && result != nil)))
            } else if presentSources.isEmpty {
                checked = preferredLanguages.contains(code) && sourcePolicy.retainsLocal(language: code)
            } else {
                checked = presentSources.allSatisfy { $0.isRetained(by: sourcePolicy) }
            }
            return LanguageRow(code: code, result: result, exists: exists, local: local,
                downloaded: downloaded, checked: checked)
        }
    }

    mutating func setRemoveUnselected(_ value: Bool) {
        removeUnselected = value
        sourcePolicy.removeUnselected = value
        selectRelease(selectedIndex)
    }

    mutating func setChecked(_ checked: Bool, row: Int) {
        guard rows.indices.contains(row), rows[row].hasSource else { return }
        rows[row].checked = checked
        if rows[row].hasRetainableSource {
            sourcePolicy.keepOverrides[rows[row].code] = checked
        } else if let result = rows[row].result {
            resultSelections[Self.selectionID(result)] = checked
        }
    }

    func keepsExisting(_ row: LanguageRow) -> Bool {
        row.exists && row.checked
    }

    var retentionOverrides: [String: Bool] {
        Dictionary(uniqueKeysWithValues: rows.filter(\.hasRetainableSource).map { ($0.code, $0.checked) })
    }

    var selectedResults: [SubtitlesResult] {
        rows.filter { $0.checked && !$0.hasRetainableSource }.compactMap(\.result)
    }
}

final class SubtitleEditorView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    private(set) var model: SubtitleEditorModel
    private let popup = NSPopUpButton()
    private let table = NSTableView()
    private let removeUnused = NSButton(checkboxWithTitle: "Remove any existing languages not selected", target: nil, action: nil)
    private let convertBitmap = NSButton(checkboxWithTitle: "Create text subtitles from VobSub when needed", target: nil, action: nil)
    private let keepBitmap = NSButton(checkboxWithTitle: "Keep VobSub originals used for conversion", target: nil, action: nil)
    private let removeBitmap = NSButton(checkboxWithTitle: "Remove all original VobSub subtitles", target: nil, action: nil)

    var onUserChange: (() -> Void)?

    var useVobSub: Bool { convertBitmap.state == .on }
    var keepVobSub: Bool { keepBitmap.state == .on }
    var removeAllVobSub: Bool { removeBitmap.state == .on }

    init(model: SubtitleEditorModel, policy: SubtitleSavePolicy) {
        self.model = model
        super.init(frame: NSRect(x: 0, y: 0, width: 520, height: 357))
        popup.frame = NSRect(x: 0, y: 0, width: bounds.width, height: 26)
        popup.autoresizingMask = [.width]
        popup.addItems(withTitles: model.releases.isEmpty ? ["No online subtitle releases"] : model.releases.enumerated().map { index, release in
            Self.fittedTitle("\(index + 1). " + release.name, width: bounds.width - 45)
        })
        for (index, release) in model.releases.enumerated() {
            popup.item(at: index)?.toolTip = release.name
        }
        popup.selectItem(at: model.selectedIndex)
        popup.isEnabled = !model.releases.isEmpty
        popup.target = self
        popup.action = #selector(releaseChanged(_:))
        popup.setAccessibilityLabel("Ranked subtitle releases")
        addSubview(popup)
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 142, width: bounds.width, height: 215))
        scroll.autoresizingMask = [.width]
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("language"))
        column.width = bounds.width - 20
        table.addTableColumn(column)
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.intercellSpacing = NSSize(width: 0, height: 2)
        table.headerView = nil
        table.rowHeight = 26
        table.dataSource = self
        table.delegate = self
        table.setAccessibilityLabel("Subtitle languages")
        scroll.documentView = table
        addSubview(scroll)
        removeUnused.frame = NSRect(x: 0, y: 106, width: bounds.width, height: 26)
        removeUnused.autoresizingMask = [.width]
        removeUnused.state = model.removeUnselected ? .on : .off
        removeUnused.target = self
        removeUnused.action = #selector(removalChanged(_:))
        addSubview(removeUnused)
        for (button, y, enabled) in [
            (removeBitmap, 82.0, policy.removeAllVobSub),
            (convertBitmap, 58.0, policy.useVobSub),
            (keepBitmap, 34.0, policy.keepVobSub)
        ] {
            let indent: CGFloat = button === keepBitmap ? 18 : 0
            button.frame = NSRect(x: indent, y: y, width: bounds.width - indent, height: 24)
            button.autoresizingMask = [.width]
            button.state = enabled ? .on : .off
            addSubview(button)
        }
        convertBitmap.target = self
        convertBitmap.action = #selector(bitmapSettingsChanged(_:))
        keepBitmap.target = self
        keepBitmap.action = #selector(bitmapSettingsChanged(_:))
        removeBitmap.target = self
        removeBitmap.action = #selector(bitmapSettingsChanged(_:))
        updateBitmapControls()
        table.reloadData()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func bitmapSettingsChanged(_ sender: NSButton) {
        updateBitmapControls()
        onUserChange?()
    }

    private func updateBitmapControls() {
        keepBitmap.isEnabled = convertBitmap.state == .on && removeBitmap.state != .on
    }

    private static func fittedTitle(_ title: String, width: CGFloat) -> String {
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: NSFont.systemFontSize)]
        var result = title
        while (result as NSString).size(withAttributes: attributes).width > width && result.count > 1 { result.removeLast() }
        return result == title ? title : result + "..."
    }

    @objc private func releaseChanged(_ sender: NSPopUpButton) {
        model.selectRelease(sender.indexOfSelectedItem)
        table.reloadData()
        onUserChange?()
    }

    @objc private func removalChanged(_ sender: NSButton) {
        model.setRemoveUnselected(sender.state == .on)
        table.reloadData()
        onUserChange?()
    }

    @objc private func languageChanged(_ sender: NSButton) {
        model.setChecked(sender.state == .on, row: sender.tag)
        table.reloadData()
        onUserChange?()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { model.rows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let entry = model.rows[row]
        let name = LanguageType.ISO.displayName(language: entry.code)
        let cell = NSTableCellView()
        let checkbox = NSButton(checkboxWithTitle: "", target: self, action: #selector(languageChanged(_:)))
        checkbox.tag = row
        checkbox.state = entry.checked ? .on : .off
        checkbox.isEnabled = entry.hasSource
        checkbox.setAccessibilityLabel((entry.hasRetainableSource ? "Keep or remove " : "Add ") + name + " subtitles")

        let indicator = NSImageView()
        let existing = entry.exists
        let local = !existing && entry.local
        let online = !existing && !entry.local && entry.result != nil
        let symbol = existing ? "checkmark.circle.fill" : ((local || online) ? "plus.circle.fill" : "circle")
        indicator.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 18, weight: .medium))
        indicator.imageScaling = .scaleProportionallyUpOrDown
        indicator.imageAlignment = .alignCenter
        indicator.contentTintColor = existing || local ? .systemBlue : (online ? .systemGreen : .secondaryLabelColor)
        let status = existing ? (model.keepsExisting(entry) ? "In the file and selected to keep" : "In the file and selected for removal")
            : (local ? (entry.checked ? "Found beside the media file and selected to keep" : "Found beside the media file and not selected")
                : (online ? (entry.downloaded ? "Downloaded and available to add" : "Found online and available to add")
                    : "Selected in settings but not found"))
        indicator.toolTip = status
        indicator.setAccessibilityLabel(name + ": " + status)
        let label = NSTextField(labelWithString: name)
        label.lineBreakMode = .byTruncatingTail
        for view in [checkbox, indicator, label] {
            view.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(view)
        }
        NSLayoutConstraint.activate([
            checkbox.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 6),
            checkbox.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            checkbox.widthAnchor.constraint(equalToConstant: 20),
            checkbox.heightAnchor.constraint(equalToConstant: 20),
            indicator.leadingAnchor.constraint(equalTo: checkbox.trailingAnchor, constant: 6),
            indicator.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            indicator.widthAnchor.constraint(equalToConstant: 18),
            indicator.heightAnchor.constraint(equalToConstant: 18),
            label.leadingAnchor.constraint(equalTo: indicator.trailingAnchor, constant: 6),
            label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -6)
        ])
        return cell
    }
}


final class SubtitleLookupPanel: NSWindowController, NSWindowDelegate {
    private weak var applyButton: NSButton?

    init(editor: SubtitleEditorView) {
        let width = editor.frame.width + 40
        let height = editor.frame.height + 110
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        panel.title = "Subtitle lookup"
        super.init(window: panel)
        panel.delegate = self
        guard let content = panel.contentView else { return }
        let description = NSTextField(labelWithString: "Choose subtitle languages and conversion options.")
        description.frame = NSRect(x: 20, y: height - 42, width: width - 40, height: 22)
        description.autoresizingMask = [.width, .minYMargin]
        content.addSubview(description)
        editor.frame.origin = NSPoint(x: 20, y: 50)
        editor.autoresizingMask = [.width]
        content.addSubview(editor)
        for (title, x, buttonWidth, response) in [
            ("Search Again", 20.0, 110.0, NSApplication.ModalResponse.alertFirstButtonReturn.rawValue + 3),
            ("Close", width - 190, 80.0, NSApplication.ModalResponse.alertSecondButtonReturn.rawValue),
            ("Apply", width - 100, 80.0, NSApplication.ModalResponse.alertFirstButtonReturn.rawValue)
        ] {
            let button = NSButton(title: title, target: self, action: #selector(selectAction(_:)))
            button.bezelStyle = .rounded
            button.frame = NSRect(x: x, y: 12, width: buttonWidth, height: 28)
            button.tag = response
            if title == "Apply" {
                button.isEnabled = false
                applyButton = button
                button.keyEquivalent = "\r"
                panel.defaultButtonCell = button.cell as? NSButtonCell
            } else if title == "Close" {
                button.keyEquivalent = "\u{1b}"
            }
            content.addSubview(button)
        }
        editor.onUserChange = { [weak self] in self?.applyButton?.isEnabled = true }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func beginSheet(for parent: NSWindow, completion: @escaping (NSApplication.ModalResponse) -> Void) {
        guard let window else {
            completion(.alertSecondButtonReturn)
            return
        }
        parent.beginSheet(window) { response in
            window.close()
            completion(response)
        }
    }

    @objc private func selectAction(_ sender: NSButton) {
        guard let window, let parent = window.sheetParent else { return }
        parent.endSheet(window, returnCode: NSApplication.ModalResponse(rawValue: sender.tag))
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard let parent = sender.sheetParent else { return true }
        parent.endSheet(sender, returnCode: .alertSecondButtonReturn)
        return false
    }
}

/// Shared cancellation for synchronous directory/service work that cannot use Task cancellation.
final class SubtitleWorkCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var handlers: [UUID: @Sendable () -> Void] = [:]

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let callbacks = Array(handlers.values)
        handlers.removeAll()
        lock.unlock()
        callbacks.forEach { $0() }
    }

    func onCancel(_ handler: @escaping @Sendable () -> Void) -> UUID {
        let id = UUID()
        lock.lock()
        if cancelled {
            lock.unlock()
            handler()
        } else {
            handlers[id] = handler
            lock.unlock()
        }
        return id
    }

    func removeHandler(_ id: UUID) {
        lock.lock()
        handlers.removeValue(forKey: id)
        lock.unlock()
    }

    /// Only the small model commit holds the lock; scanning and networking remain cancellable.
    @discardableResult
    func commitIfActive(_ body: () -> Void) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !cancelled else { return false }
        body()
        return true
    }
}
