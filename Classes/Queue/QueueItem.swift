//
//  QueueItem.swift
//  Moover
//
//  Created by Damiano Galassi on 28/01/2019.
//

import Cocoa
import MP42Foundation

struct QueueAudioPreferencesSnapshot: Codable, Equatable {
    let mixdown: UInt
    let bitrate: UInt32
    let drc: Float
    let convertAC3: Bool
    let keepAC3: Bool
    let convertDts: Bool
    let dtsOptions: UInt

    static var current: Self {
        Self(
            mixdown: Prefs.audioMixdown,
            bitrate: Prefs.audioBitrate,
            drc: Prefs.audioDRC,
            convertAC3: Prefs.audioConvertAC3,
            keepAC3: Prefs.audioKeepAC3,
            convertDts: Prefs.audioConvertDts,
            dtsOptions: Prefs.audioDtsOptions
        )
    }
}

struct QueueMetadataPreferencesSnapshot: Codable {
    let movieResultMap: MetadataResultMap
    let tvShowResultMap: MetadataResultMap
    let keepEmptyAnnotations: Bool
    let overwriteExistingAnnotations: Bool
    let addOriginalHash: Bool
    let addOriginalFilename: Bool

    static var current: Self {
        Self(
            movieResultMap: MetadataResultMap(
                items: MetadataPrefs.movieResultMap.items.map { MetadataResultMapItem(key: $0.key, value: $0.value) },
                type: MetadataPrefs.movieResultMap.type
            ),
            tvShowResultMap: MetadataResultMap(
                items: MetadataPrefs.tvShowResultMap.items.map { MetadataResultMapItem(key: $0.key, value: $0.value) },
                type: MetadataPrefs.tvShowResultMap.type
            ),
            keepEmptyAnnotations: MetadataPrefs.keepEmptyAnnotations,
            overwriteExistingAnnotations: MetadataPrefs.overwriteExistingAnnotations,
            addOriginalHash: Prefs.addOriginalHash,
            addOriginalFilename: Prefs.addOriginalFilename
        )
    }
}

/// Versioned, item-owned settings snapshots. Legacy queue archives are migrated
/// from their existing per-setting archive keys when this value is absent.
struct QueueItemSettings: Codable {
    static let currentSchemaVersion = 1

    var schemaVersion: Int
    var audio: QueueAudioPreferencesSnapshot?
    var metadata: QueueMetadataPreferencesSnapshot?
    var subtitles: SubtitleSavePolicy?
    var audioIsOverridden: Bool
    var metadataIsOverridden: Bool
    var subtitlesAreOverridden: Bool
    var forceHvc1: Bool
    var forceHvc1IsOverridden: Bool
    var set4KHDMetadata: Bool
    var set4KHDMetadataIsOverridden: Bool
    var outputPathIsOverridden: Bool
    var outputFilenameActionIsOverridden: Bool

    init(
        schemaVersion: Int = Self.currentSchemaVersion,
        audio: QueueAudioPreferencesSnapshot? = nil,
        metadata: QueueMetadataPreferencesSnapshot? = nil,
        subtitles: SubtitleSavePolicy? = nil,
        audioIsOverridden: Bool = false,
        metadataIsOverridden: Bool = false,
        subtitlesAreOverridden: Bool = false,
        forceHvc1: Bool = Prefs.forceHvc1,
        forceHvc1IsOverridden: Bool = false,
        set4KHDMetadata: Bool = Prefs.set4KHDVideoMetadata,
        set4KHDMetadataIsOverridden: Bool = false,
        outputPathIsOverridden: Bool = false,
        outputFilenameActionIsOverridden: Bool = false
    ) {
        self.schemaVersion = schemaVersion
        self.audio = audio
        self.metadata = metadata
        self.subtitles = subtitles
        self.audioIsOverridden = audioIsOverridden
        self.metadataIsOverridden = metadataIsOverridden
        self.subtitlesAreOverridden = subtitlesAreOverridden
        self.forceHvc1 = forceHvc1
        self.forceHvc1IsOverridden = forceHvc1IsOverridden
        self.set4KHDMetadata = set4KHDMetadata
        self.set4KHDMetadataIsOverridden = set4KHDMetadataIsOverridden
        self.outputPathIsOverridden = outputPathIsOverridden
        self.outputFilenameActionIsOverridden = outputFilenameActionIsOverridden
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, audio, metadata, subtitles, audioIsOverridden, metadataIsOverridden, subtitlesAreOverridden
        case forceHvc1, forceHvc1IsOverridden, set4KHDMetadata, set4KHDMetadataIsOverridden
        case outputPathIsOverridden, outputFilenameActionIsOverridden
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try values.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 0
        audio = try values.decodeIfPresent(QueueAudioPreferencesSnapshot.self, forKey: .audio)
        metadata = try values.decodeIfPresent(QueueMetadataPreferencesSnapshot.self, forKey: .metadata)
        subtitles = try values.decodeIfPresent(SubtitleSavePolicy.self, forKey: .subtitles)
        audioIsOverridden = try values.decodeIfPresent(Bool.self, forKey: .audioIsOverridden) ?? false
        metadataIsOverridden = try values.decodeIfPresent(Bool.self, forKey: .metadataIsOverridden) ?? false
        subtitlesAreOverridden = try values.decodeIfPresent(Bool.self, forKey: .subtitlesAreOverridden) ?? false
        forceHvc1 = try values.decodeIfPresent(Bool.self, forKey: .forceHvc1) ?? Prefs.forceHvc1
        forceHvc1IsOverridden = try values.decodeIfPresent(Bool.self, forKey: .forceHvc1IsOverridden) ?? false
        set4KHDMetadata = try values.decodeIfPresent(Bool.self, forKey: .set4KHDMetadata) ?? Prefs.set4KHDVideoMetadata
        set4KHDMetadataIsOverridden = try values.decodeIfPresent(Bool.self, forKey: .set4KHDMetadataIsOverridden) ?? false
        outputPathIsOverridden = try values.decodeIfPresent(Bool.self, forKey: .outputPathIsOverridden) ?? false
        outputFilenameActionIsOverridden = try values.decodeIfPresent(Bool.self, forKey: .outputFilenameActionIsOverridden) ?? false
        schemaVersion = Self.currentSchemaVersion
    }
}

enum ChapterNameQuality: String {
    case none
    case medium
    case high

    private static let simpleNameRegex: Regex<AnyRegexOutput>? = try? Regex(
        "(?i)^(?:chapter\\s*\\d+|\\d+\\s+chapter(?:\\s+\\d+)?)$"
    )
    private static let numericNameRegex: Regex<AnyRegexOutput>? = try? Regex("^\\d+$")
    private static let timeNameRegex: Regex<AnyRegexOutput>? = try? Regex(
        "^\\d{1,2}:\\d{2}(?::\\d{2})?(?:[.,]\\d+)?$"
    )

    static func classify(chapters: [(title: String, timestamp: UInt64)]) -> ChapterNameQuality {
        guard !chapters.isEmpty else { return .none }

        if areSequentialNumberNames(chapters.map(\.title)) {
            return .medium
        }

        for chapter in chapters {
            let name = chapter.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return .medium }

            if let simpleNameRegex, name.wholeMatch(of: simpleNameRegex) != nil {
                return .medium
            }

            if let timeNameRegex,
               name.wholeMatch(of: timeNameRegex) != nil,
               let namedTime = seconds(fromTimeName: name),
               abs(namedTime - Double(chapter.timestamp) / 1000) <= 2 {
                return .medium
            }
        }

        return .high
    }

    private static func areSequentialNumberNames(_ names: [String]) -> Bool {
        guard let numericNameRegex else { return false }
        let numbers = names.compactMap { name -> Int? in
            let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmedName.wholeMatch(of: numericNameRegex) != nil else { return nil }
            return Int(trimmedName)
        }
        guard numbers.count == names.count else { return false }
        return numbers.enumerated().allSatisfy { $0.element == $0.offset + 1 }
            || numbers.enumerated().allSatisfy { $0.element == $0.offset }
    }

    private static func seconds(fromTimeName name: String) -> Double? {
        let decimalParts = name.replacingOccurrences(of: ",", with: ".").split(separator: ".", maxSplits: 1)
        let clockParts = decimalParts[0].split(separator: ":").compactMap { Int($0) }
        guard clockParts.count == 2 || clockParts.count == 3 else { return nil }
        let wholeSeconds: Int
        if clockParts.count == 3 {
            wholeSeconds = clockParts[0] * 3600 + clockParts[1] * 60 + clockParts[2]
        } else {
            wholeSeconds = clockParts[0] * 60 + clockParts[1]
        }
        let fraction = decimalParts.count == 2 ? Double("0." + decimalParts[1]) ?? 0 : 0
        return Double(wholeSeconds) + fraction
    }
}

enum ChapterLookupOutcome: String {
    case notChecked
    case searching
    case found
    case notFound
    case failed
}

@objc(SBQueueItem) final class QueueItem: NSObject, NSSecureCoding {

    enum Format: Int, CaseIterable {
        case tv
        case movie
        case video
    }

    enum FormatReadiness {
        case unchanged
        case ready
        case minorIssues
        case blocked
        case notApplicable
        case unknown

        var color: NSColor {
            switch self {
            case .unchanged: return .systemBlue
            case .ready: return .systemGreen
            case .minorIssues: return NSColor(calibratedRed: 0.84, green: 0.72, blue: 0.05, alpha: 1.0)
            case .blocked: return .systemRed
            case .notApplicable, .unknown: return .black
            }
        }
    }

    private struct VideoFormatAnalysis {
        let readiness: FormatReadiness
        let tooltip: String
    }

    private struct AudioFormatAnalysis {
        let readiness: FormatReadiness
        let tooltip: String
    }

    private struct SubtitleFormatAnalysis {
        let readiness: FormatReadiness
        let tooltip: String
    }

    private struct ExistingMetadataAnalysis {
        let hasDetails: Bool
        let hasArtwork: Bool
        let hasName: Bool
        let hasYear: Bool
        let hasTVShow: Bool
        let hasSeason: Bool
        let hasEpisode: Bool
        let populatedFieldIdentifiers: Set<String>
        var hasAnyDetails: Bool = false
    }

    struct RemoteMetadataValidation {
        let detailsReadiness: FormatReadiness
        let detailsTooltip: String
        let artworkReadiness: FormatReadiness
        let artworkTooltip: String
        var detailsStatusSymbol: String? = nil
        var detailsStatusColor: NSColor? = nil
        var onlineArtworkFound: Bool = false
    }

    @objc enum Status: Int {
        case ready
        case editing
        case working
        case completed
        case failed
        case cancelled
    }

    enum FailureReason {
        case outputPathConflict
        case sourceUnavailable
        case insufficientSpace
        case other
    }

    private var destURLInternal: URL
    #if SB_SANDBOX
    private let destURLInternalBookmark: Data?
    #endif

    @objc dynamic let fileURL: URL
    #if SB_SANDBOX
    private let fileURLBookmark: Data?
    #endif

    @objc dynamic var destURL: URL {
        get {
            return queue.sync { destURLInternal }
        }
        set (value) {
            queue.sync { destURLInternal = value }
            containerReadinessLock.lock()
            cachedContainerFormatReadiness = nil
            containerReadinessLock.unlock()
            videoFormatAnalysisLock.lock()
            cachedVideoFormatAnalysis = nil
            videoFormatAnalysisLock.unlock()
            audioFormatAnalysisLock.lock()
            cachedAudioFormatAnalysis = nil
            audioFormatAnalysisLock.unlock()
            subtitleFormatAnalysisLock.lock()
            cachedSubtitleFormatAnalysis = nil
            subtitleFormatAnalysisLock.unlock()
        }
    }

    var hasChapterData: Bool {
        get { chapterNameQuality != .none }
        set {
            chapterNameQuality = newValue ? .medium : .none
        }
    }

    var chapterNameQuality: ChapterNameQuality {
        get {
            if let file = mp4File {
                return ChapterNameQuality.classify(chapters: (file.chapters?.chapters ?? []).map {
                    (title: $0.title, timestamp: $0.timestamp)
                })
            }
            return queue.sync {
                if let rawValue = attributes["MooverQueueItemChapterNameQuality"] as? String,
                   let quality = ChapterNameQuality(rawValue: rawValue) {
                    return quality
                }
                let legacyValue = attributes["MooverQueueItemHasChapterData"] as? Bool
                    ?? attributes["MooverQueueItemChaptersFoundOnline"] as? Bool
                    ?? false
                return legacyValue ? .medium : .none
            }
        }
        set {
            queue.sync {
                attributes["MooverQueueItemChapterNameQuality"] = newValue.rawValue
                attributes["MooverQueueItemHasChapterData"] = newValue != .none
                attributes.removeValue(forKey: "MooverQueueItemChaptersFoundOnline")
            }
        }
    }

    var chapterLookupOutcome: ChapterLookupOutcome {
        get {
            queue.sync {
                guard let rawValue = attributes["MooverQueueItemChapterLookupOutcome"] as? String else {
                    return .notChecked
                }
                return ChapterLookupOutcome(rawValue: rawValue) ?? .notChecked
            }
        }
        set {
            queue.sync {
                attributes["MooverQueueItemChapterLookupOutcome"] = newValue.rawValue
                if newValue == .notChecked {
                    attributes["MooverQueueItemChapterLookupCompletedProviders"] = 0
                    attributes["MooverQueueItemChapterLookupFailedProviders"] = 0
                }
            }
        }
    }

    var appliedOnlineChapterChange: String? {
        get { queue.sync { attributes["MooverQueueItemOnlineChapterChange"] as? String } }
        set { queue.sync { attributes["MooverQueueItemOnlineChapterChange"] = newValue } }
    }

    func beginChapterLookup() {
        queue.sync {
            attributes["MooverQueueItemChapterLookupOutcome"] = ChapterLookupOutcome.searching.rawValue
            attributes["MooverQueueItemChapterLookupCompletedProviders"] = 0
            attributes["MooverQueueItemChapterLookupFailedProviders"] = 0
        }
    }

    func recordChapterLookupResult(_ response: ChapterServiceResponse, totalProviders: Int) {
        queue.sync {
            if case .results(let results) = response, !results.isEmpty {
                attributes["MooverQueueItemChapterLookupOutcome"] = ChapterLookupOutcome.found.rawValue
                return
            }

            let completedProviders = (attributes["MooverQueueItemChapterLookupCompletedProviders"] as? Int ?? 0) + 1
            attributes["MooverQueueItemChapterLookupCompletedProviders"] = completedProviders
            if case .failure = response {
                let failedProviders = (attributes["MooverQueueItemChapterLookupFailedProviders"] as? Int ?? 0) + 1
                attributes["MooverQueueItemChapterLookupFailedProviders"] = failedProviders
            }
            if completedProviders >= totalProviders,
               ChapterLookupOutcome(rawValue: attributes["MooverQueueItemChapterLookupOutcome"] as? String ?? "") != .found {
                let failedProviders = attributes["MooverQueueItemChapterLookupFailedProviders"] as? Int ?? 0
                attributes["MooverQueueItemChapterLookupOutcome"] = (failedProviders > 0
                    ? ChapterLookupOutcome.failed
                    : ChapterLookupOutcome.notFound).rawValue
            }
        }
    }

    var mp4File: MP42File?
    var localizedWorkingDescription: String?
    private(set) var technicalMediaProperties: TechnicalMediaProperties?

    weak var delegate: Queue?

    private var statusInternal: Status
    private var failureReasonInternal: FailureReason?
    private var failureOutputFingerprint: String?
    // Keep readiness cells neutral until the background startup scan finishes.
    // QueueController's first table layout can ask for these values while the
    // queue window is still loading, before it has a chance to schedule analysis.
    private var fileReadinessIndicatorsPending = true
    private var metadataReadinessIndicatorsPending = true
    private var hasTruncatedNCLXColorAtom = false
    @objc private let uniqueID: String
    private static let identificationSourceAttributeKey = "MooverQueueItemIdentificationSource"
    private var attributes: [String : Any]
    private var actionsInternal: [QueueActionProtocol]
    private var settingsInternal = QueueItemSettings()
    private var completedPreActionIDs = Set<ObjectIdentifier>()
    private var optimizationRetry: (url: URL, fileAttributes: NSDictionary, configuration: NSDictionary)?
    // Source-file identity survives changes to the selected metadata candidate.
    private var originalSubtitleHashValues: [MP42FreeformValue]?
    private var originalSubtitleFilenameValues: [MP42FreeformValue]?
    private var cachedOriginalSubtitleFilename: String?
    private var cachedSubtitleFileHash: String?
    private var subtitleFileHashCalculationCompleted = false

    var subtitleFileHash: String? {
        queue.sync {
            let values = originalSubtitleHashValues ?? mp4File?.metadata.freeformItems(forNamespace: "com.moover", name: "ORIGINAL_HASH").flatMap(\.values) ?? []
            return values.compactMap(\.stringValue).compactMap(SubtitleFileHash.normalized).first ?? cachedSubtitleFileHash
        }
    }

    var subtitleLookupFilename: String {
        queue.sync { cachedOriginalSubtitleFilename ?? mp4File?.metadata.freeformStrings(name: "ORIGINAL_FILENAME").first ?? fileURL.lastPathComponent }
    }

    /// Called by the background startup scan; caches unsuccessful attempts as well.
    func cacheSubtitleFileHash(metadata: MP42Metadata? = nil,
                               calculate: (URL) throws -> String? = SubtitleFileHash.calculate) {
        // UI callers may arrive before prepare() has opened the working file.
        // Inspect embedded metadata before deciding whether hashing is necessary.
        let sourceMetadata = metadata ?? mp4File?.metadata ?? QueueItemMediaRead(url: fileURL).metadata
        queue.sync {
            if cachedOriginalSubtitleFilename == nil {
                cachedOriginalSubtitleFilename = sourceMetadata?.freeformStrings(name: "ORIGINAL_FILENAME").first
            }
            let metadata = sourceMetadata
            if originalSubtitleFilenameValues == nil, let metadata,
               !metadata.freeformItems(forNamespace: "com.moover", name: "ORIGINAL_FILENAME").isEmpty {
                originalSubtitleFilenameValues = metadata.freeformItems(forNamespace: "com.moover", name: "ORIGINAL_FILENAME").flatMap(\.values)
            }
            if originalSubtitleHashValues == nil, let metadata,
               !metadata.freeformItems(forNamespace: "com.moover", name: "ORIGINAL_HASH").isEmpty {
                originalSubtitleHashValues = metadata.freeformItems(forNamespace: "com.moover", name: "ORIGINAL_HASH").flatMap(\.values)
            }
            guard !subtitleFileHashCalculationCompleted else { return }
            if originalSubtitleHashValues?.compactMap(\.stringValue).compactMap(SubtitleFileHash.normalized).isEmpty != false {
                cachedSubtitleFileHash = try? calculate(fileURL)
            }
            subtitleFileHashCalculationCompleted = true
        }
    }

    private var existingSubtitleLanguagesInternal: [String] = []
    private var sourceSubtitlesInternal: [SubtitleSourceSummary] = []
    private var discoveredLocalSubtitleSourcesInternal: [SubtitleSourceSummary] = []
    private var localSubtitleDiscoveryCompletedInternal = false
    var sourceSubtitles: [SubtitleSourceSummary] { queue.sync { sourceSubtitlesInternal } }

    var discoveredLocalSubtitleSources: [SubtitleSourceSummary]? {
        queue.sync { localSubtitleDiscoveryCompletedInternal ? discoveredLocalSubtitleSourcesInternal : nil }
    }

    func cacheDiscoveredLocalSubtitleSources(_ sources: [SubtitleSourceSummary]) {
        queue.sync {
            discoveredLocalSubtitleSourcesInternal = sources
            localSubtitleDiscoveryCompletedInternal = true
        }
    }

    /// The source scan is useful before preparation; afterward the editor's
    /// working tracks are authoritative, including reversible policy removals.
    var displayedSubtitleSources: [SubtitleSourceSummary] {
        guard let file = mp4File else { return sourceSubtitles }
        let state = file.queueSubtitleWorkingState
        let managed = Set((state?.managedTracks ?? []).map(ObjectIdentifier.init))
        let local = Set((state?.localTracks ?? []).map(ObjectIdentifier.init))
        var tracks = file.tracks.filter { $0 is MP42SubtitleTrack && !managed.contains(ObjectIdentifier($0)) }
        for track in (state?.removedOriginals ?? []) + (state?.removedVobSub ?? []) {
            if !tracks.contains(where: { $0 === track }) { tracks.append(track) }
        }
        return tracks.compactMap { track in
            guard let subtitle = track as? MP42SubtitleTrack else { return nil }
            let outputFormat = subtitle.conversionSettings?.format ?? subtitle.format
            return SubtitleSourceSummary(format: outputFormat, language: subtitle.language,
                                         isLocal: local.contains(ObjectIdentifier(track)))
        }
    }

    func recordSubtitleSources(_ tracks: [MP42Track], append: Bool = false) {
        let summaries = tracks.compactMap { track -> SubtitleSourceSummary? in
            guard let subtitle = track as? MP42SubtitleTrack else { return nil }
            return SubtitleSourceSummary(format: subtitle.format, language: subtitle.language, isLocal: append)
        }
        queue.sync {
            if !append { sourceSubtitlesInternal = [] }
            sourceSubtitlesInternal += summaries
            existingSubtitleLanguagesInternal = sourceSubtitlesInternal.map(\.language)
        }
    }

    var missingSubtitleLanguages: [String] {
        let policy = subtitleSavePolicy
        return SubtitleSourceSummary.missingLanguages(
            selected: policy?.languages ?? [], sources: displayedSubtitleSources,
            policy: policy, added: availablePendingSubtitles.map(\.language))
    }

    /// Addition switches never replace a value already present, including empty/binary values.
    /// Captured source values can be restored after an explicit metadata-clear action.
    func stageOriginalFileIdentity() {
        guard let metadata = mp4File?.metadata else { return }
        let preferences = metadataPreferencesSnapshot ?? .current
        func recordProvenance(_ key: String, source: String) {
            let existing = metadata.freeformItems(forNamespace: "com.moover", name: "RELEASE_PROVENANCE")
            let decoded = metadata.freeformStrings(name: "RELEASE_PROVENANCE").first
                .flatMap { $0.data(using: .utf8) }
                .flatMap { try? JSONDecoder().decode([String: String].self, from: $0) }
            guard existing.isEmpty || decoded != nil else { return }
            var provenance = decoded ?? [:]
            provenance[key] = source
            if let data = try? JSONEncoder().encode(provenance), let text = String(data: data, encoding: .utf8) {
                metadata.setFreeformString(text, name: "RELEASE_PROVENANCE")
            }
        }
        if metadata.freeformItems(forNamespace: "com.moover", name: "ORIGINAL_FILENAME").isEmpty {
            if let originalSubtitleFilenameValues {
                metadata.setFreeformValues(originalSubtitleFilenameValues, forNamespace: "com.moover", name: "ORIGINAL_FILENAME")
            } else if preferences.addOriginalFilename {
                let name = cachedOriginalSubtitleFilename ?? fileURL.lastPathComponent
                metadata.setFreeformString(name, name: "ORIGINAL_FILENAME")
                originalSubtitleFilenameValues = [MP42FreeformValue(string: name)]
                recordProvenance("ORIGINAL_FILENAME", source: "sourceFile")
            }
        }
        guard metadata.freeformItems(forNamespace: "com.moover", name: "ORIGINAL_HASH").isEmpty else { return }
        if let originalSubtitleHashValues {
            metadata.setFreeformValues(originalSubtitleHashValues, forNamespace: "com.moover", name: "ORIGINAL_HASH")
        } else if preferences.addOriginalHash, let hash = subtitleFileHash {
            metadata.setFreeformString(hash, name: "ORIGINAL_HASH")
            originalSubtitleHashValues = [MP42FreeformValue(string: hash)]
            recordProvenance("ORIGINAL_HASH", source: "sourceFile:opensubtitlesHash")
        }
    }

    /// Retained embedded/local tracks take precedence over earlier queued downloads.
    func discardRedundantSubtitleDownloads() {
        let retained = displayedSubtitleSources.filter { $0.providesLanguage(by: subtitleSavePolicy) }
        queue.sync {
            pendingSubtitlesInternal.removeAll { pending in
                retained.contains { SubtitleSourceSummary.matches($0.language, pending.language) }
            }
        }
    }

    func prepareLocalSubtitles(cancellation: SubtitleWorkCancellation? = nil) throws {
        if cancellation?.isCancelled == true { throw CancellationError() }
        let localActions = actions.filter { $0 is QueueSubtitlesAction }
        discardRedundantSubtitleDownloads()
        guard !localActions.isEmpty else {
            try mp4File?.applyQueueSubtitles(pendingSubtitles, policy: subtitleSavePolicy)
            return
        }
        try prepare(runActions: false)
        for action in localActions {
            let id = ObjectIdentifier(action)
            guard !queue.sync(execute: { completedPreActionIDs.contains(id) }) else { continue }
            if let action = action as? QueueSubtitlesAction {
                _ = action.runAction(self, cancellation: cancellation)
            }
            if cancellation?.isCancelled == true { throw CancellationError() }
            _ = queue.sync { completedPreActionIDs.insert(id) }
        }
        stageOriginalFileIdentity()
        discardRedundantSubtitleDownloads()
        try mp4File?.applyQueueSubtitles(pendingSubtitles, policy: subtitleSavePolicy)
    }

    /// Preserve valid staged selections while making newly selected languages discoverable.
    func refreshSubtitleSettings(_ policy: SubtitleSavePolicy, cancellation: SubtitleWorkCancellation) throws {
        if cancellation.isCancelled { throw CancellationError() }
        configureSubtitleSavePolicy(policy)
        queue.sync {
            pendingSubtitlesInternal.removeAll { pending in
                !policy.languages.contains { SubtitleSourceSummary.matches(pending.language, $0) }
            }
            sourceSubtitlesInternal.removeAll { source in
                source.isLocal && !source.isRetained(by: policy)
            }
            for action in actionsInternal where action is QueueSubtitlesAction {
                completedPreActionIDs.remove(ObjectIdentifier(action))
            }
        }
        if let file = mp4File, let state = file.queueSubtitleWorkingState {
            let removed = state.localTracks.filter { track in
                !policy.searchLocalFiles || !policy.languages.contains { SubtitleSourceSummary.matches(track.language, $0) }
            }
            for index in state.vobSubOriginals.indices.reversed()
                where removed.contains(where: { $0 === state.vobSubOriginals[index] }) {
                if index < state.vobSubGenerated.count {
                    let generated = state.vobSubGenerated.remove(at: index)
                    file.removeTracks(file.tracks.filter { $0 === generated })
                }
                state.vobSubOriginals.remove(at: index)
                if index < state.vobSubOriginalEnabled.count { state.vobSubOriginalEnabled.remove(at: index) }
            }
            file.removeTracks(removed.filter { track in file.tracks.contains { $0 === track } })
            state.removedVobSub.removeAll { track in removed.contains { $0 === track } }
            state.localTracks.removeAll { track in removed.contains { $0 === track } }
            state.localImporters.removeAll { importer in
                !importer.tracks.contains { track in state.localTracks.contains { $0 === track } }
            }
        }
        try prepareLocalSubtitles(cancellation: cancellation)
    }

    func rollbackSubtitleImport(_ id: UUID, previous: [PendingQueueSubtitle]) throws {
        // An identity change may already have cleared selections. Do not resurrect them.
        if pendingSubtitles.contains(where: { $0.id == id }) {
            setPendingSubtitle(nil)
            for subtitle in previous { addPendingSubtitle(subtitle) }
        }
        try mp4File?.applyQueueSubtitles(pendingSubtitles, policy: subtitleSavePolicy)
    }

    func replaceLocalSubtitleSources(_ tracks: [MP42Track]) {
        queue.sync { sourceSubtitlesInternal.removeAll(where: \.isLocal) }
        recordSubtitleSources(tracks, append: true)
    }

    var existingSubtitleLanguages: [String] {
        let policy = subtitleSavePolicy
        return displayedSubtitleSources.filter { $0.providesLanguage(by: policy) }.map(\.language)
    }

    private var selectedSubtitleLanguageCoverage: (selected: [String], inFile: [String], online: [String]) {
        let policy = subtitleSavePolicy
        let selected = policy?.languages ?? []
        let inFile = selected.filter { wanted in
            displayedSubtitleSources.contains { $0.providesLanguage(by: policy) && SubtitleSourceSummary.matches($0.language, wanted) }
        }
        let online = selected.filter { wanted in
            !inFile.contains(where: { SubtitleSourceSummary.matches($0, wanted) })
                && availablePendingSubtitles.contains { SubtitleSourceSummary.matches($0.language, wanted) }
        }
        return (selected, inFile, online)
    }

    var allSelectedSubtitleLanguagesAvailableInFile: Bool {
        let coverage = selectedSubtitleLanguageCoverage
        return !coverage.selected.isEmpty && coverage.inFile.count == coverage.selected.count
    }

    var hasSelectedSubtitleLanguageInFile: Bool {
        !selectedSubtitleLanguageCoverage.inFile.isEmpty
    }

    private var lookupPreparationPendingInternal = false
    var lookupPreparationPending: Bool {
        get { queue.sync { lookupPreparationPendingInternal } }
        set { queue.sync { lookupPreparationPendingInternal = newValue } }
    }
    private var metadataLookupFinishedInternal = false
    var metadataLookupFinished: Bool {
        get { queue.sync { metadataLookupFinishedInternal } }
        set { queue.sync { metadataLookupFinishedInternal = newValue } }
    }

    func retryUnrecordedChapterLookupIfNeeded() {
        guard chapterLookupOutcome == .notChecked else { return }
        queue.sync {
            for action in actionsInternal where action is QueueOnlineChapterNamesAction {
                completedPreActionIDs.remove(ObjectIdentifier(action))
            }
        }
    }

    var needsChapterLookupPreparation: Bool {
        let chapterActions = actions.filter { $0 is QueueOnlineChapterNamesAction }
        return !chapterActions.isEmpty && (mp4File == nil || queue.sync {
            chapterActions.contains { !completedPreActionIDs.contains(ObjectIdentifier($0)) }
        })
    }

    func prepareChapterLookups() throws {
        try prepare(runActions: false)
        for action in actions where action is QueueOnlineChapterNamesAction {
            let identity = ObjectIdentifier(action)
            guard !queue.sync(execute: { completedPreActionIDs.contains(identity) }) else { continue }
            _ = action.runAction(self)
            _ = queue.sync { completedPreActionIDs.insert(identity) }
        }
    }

    private var pendingSubtitlesInternal: [PendingQueueSubtitle] = []

    var pendingSubtitles: [PendingQueueSubtitle] { queue.sync { pendingSubtitlesInternal } }

    /// A downloaded selection whose working tracks were deleted in the editor
    /// must not count as an output subtitle, even though its data is retained.
    var availablePendingSubtitles: [PendingQueueSubtitle] {
        let pending = pendingSubtitles
        guard let file = mp4File, let state = file.queueSubtitleWorkingState else { return pending }
        var archivedTracks: [UUID: [MP42Track]] = [:]
        if state.needsRestoration {
            var offset = 0
            for (id, count) in zip(state.archivedSelectionIDs, state.archivedTrackCounts) {
                let end = min(offset + max(0, count), state.managedTracks.count)
                guard offset <= end else { continue }
                archivedTracks[id] = Array(state.managedTracks[offset..<end])
                offset = end
            }
        }
        return pending.filter { subtitle in
            let knownTracks = state.resources[subtitle.id]?.tracks.map { $0 as MP42Track } ?? archivedTracks[subtitle.id]
            guard let knownTracks else { return true }
            return knownTracks.contains { candidate in file.tracks.contains { $0 === candidate } }
        }
    }

    var subtitleSavePolicy: SubtitleSavePolicy? { queue.sync { settingsInternal.subtitles } }

    func configureSubtitleSavePolicy(_ policy: SubtitleSavePolicy) {
        queue.sync { settingsInternal.subtitles = policy }
    }

    func configureSubtitleSavePolicyIfAbsent(_ policy: SubtitleSavePolicy) {
        queue.sync {
            if settingsInternal.subtitles == nil { settingsInternal.subtitles = policy }
        }
    }

    func addPendingSubtitle(_ subtitle: PendingQueueSubtitle) {
        guard !displayedSubtitleSources.contains(where: {
            $0.providesLanguage(by: subtitleSavePolicy) && SubtitleSourceSummary.matches($0.language, subtitle.language)
        }) else { return }
        queue.sync {
            pendingSubtitlesInternal.removeAll { $0.language == subtitle.language }
            pendingSubtitlesInternal.append(subtitle)
        }
    }

    var pendingSubtitle: PendingQueueSubtitle? {
        queue.sync { pendingSubtitlesInternal.first }
    }

    func setPendingSubtitle(_ subtitle: PendingQueueSubtitle?) {
        queue.sync {
            pendingSubtitlesInternal = subtitle.map { [$0] } ?? []
            if statusInternal == .completed || statusInternal == .failed || statusInternal == .cancelled {
                statusInternal = .ready
                failureReasonInternal = nil
                failureOutputFingerprint = nil
            }
        }
    }

    let subtitleLookup = QueueSubtitleLookup()
    var embeddedSubtitleQuery: SubtitleLookupQuery?
    private var parsedMetadataResults: [ParsedMediaMetadata] = []
    private var fetchedEpisodeTitles: [Int: String] = [:]
    private var embeddedEpisodeTitle: String?
    private weak var releaseMetadataFile: MP42File?

    private(set) var selectedMetadataResultIndex: Int?
    private(set) var isEditingMediaName = false
    private var metadataWasManuallyEdited = false
    var hasManualMetadataEdit: Bool { metadataWasManuallyEdited }

    private var cancelled: Bool
    private let queue: DispatchQueue
    private let containerReadinessLock = NSLock()
    private var cachedContainerFormatReadiness: FormatReadiness?
    private let videoFormatAnalysisLock = NSLock()
    private var cachedVideoFormatAnalysis: VideoFormatAnalysis?
    private var cachedVideoForceHvc1: Bool?
    private let audioFormatAnalysisLock = NSLock()
    private var cachedAudioFormatAnalysis: AudioFormatAnalysis?
    private let subtitleFormatAnalysisLock = NSLock()
    private var cachedSubtitleFormatAnalysis: SubtitleFormatAnalysis?
    private let existingMetadataAnalysisLock = NSLock()
    private var cachedExistingMetadataAnalysis: ExistingMetadataAnalysis?
    private let remoteMetadataValidationLock = NSLock()
    private var remoteMetadataValidation: RemoteMetadataValidation?
    private let fetchedMetadataForEditorLock = NSLock()
    private var fetchedMetadataForEditor: MP42Metadata?
    private var fetchedMetadataForProcessing: MP42Metadata?

    func shouldApplyFetchedMetadata(isManualLookup: Bool) -> Bool {
        isManualLookup || actions.contains { $0 is QueueMetadataAction }
    }

    var metadataLookupResultForProcessing: MP42Metadata? {
        fetchedMetadataForEditorLock.lock()
        defer { fetchedMetadataForEditorLock.unlock() }
        return fetchedMetadataForProcessing
    }

    private static let formatAttributeKey = "MooverQueueItemFormat"
    private static let yearAttributeKey = "MooverQueueItemYear"
    private static let seasonAttributeKey = "MooverQueueItemSeason"
    private static let episodeAttributeKey = "MooverQueueItemEpisode"
    private static let mediaNameAttributeKey = "MooverQueueItemMediaName"

    private init(fileURL: URL, destURL: URL) {
        statusInternal = .ready
        uniqueID = UUID().uuidString
        actionsInternal = []
        attributes = [:]
        cancelled = false
        self.fileURL = fileURL
        self.destURLInternal = destURL
        #if SB_SANDBOX
        fileURLBookmark = nil
        destURLInternalBookmark = nil
        #endif
        queue = DispatchQueue(label: "org.moover.itemQueue")
    }

    convenience init(fileURL: URL, destination: URL) {
        self.init(fileURL: fileURL, destURL: destination)

        var url = fileURL
        url.removeCachedResourceValue(forKey: URLResourceKey.fileSizeKey)
        let value = try? url.resourceValues(forKeys: [URLResourceKey.fileSizeKey])

        if let fileSize = value?.fileSize, fileSize > 3800000000 {
            attributes[MP4264BitData] = true
        }

        if Prefs.chaptersPreviewTrack {
            attributes[MP42GenerateChaptersPreviewTrack] = true
            attributes[MP42ChaptersPreviewPosition] = Prefs.chaptersPreviewPosition
        }

        VideoFormatPolicy.applySaveOption(to: &attributes, forceHvc1: Prefs.forceHvc1)
        attributes["MooverQueueItemSet4KHDVideoMetadata"] = Prefs.set4KHDVideoMetadata
    }

    convenience init(mp4: MP42File) {
        self.init(fileURL: mp4.url!, destURL: mp4.url!)
        mp4File = mp4

        if Prefs.chaptersPreviewTrack {
            attributes[MP42GenerateChaptersPreviewTrack] = true
            attributes[MP42ChaptersPreviewPosition] = Prefs.chaptersPreviewPosition
        }
    }

    convenience init(mp4: MP42File, destURL: URL, attributes: [String : Any] = [:], optimize: Bool = false) {
        self.init(fileURL: destURL, destURL: destURL)
        self.mp4File = mp4
        self.attributes = attributes

        if optimize {
            addAction(QueueOptimizeAction())
        }
    }

    // MARK: Public properties

    @objc dynamic var status: Status {
        get {
            return queue.sync { statusInternal }
        }
        set (newStatus) {
            queue.sync {
                statusInternal = newStatus
                if newStatus == .ready {
                    cancelled = false
                    failureReasonInternal = nil
                    failureOutputFingerprint = nil
                }
            }
        }
    }

    var format: Format {
        get {
            queue.sync {
                Format(rawValue: (attributes[Self.formatAttributeKey] as? NSNumber)?.intValue ?? Format.video.rawValue) ?? .video
            }
        }
        set {
            queue.sync {
                attributes[Self.formatAttributeKey] = NSNumber(value: newValue.rawValue)
            }
        }
    }

    var hasFormat: Bool {
        queue.sync { attributes[Self.formatAttributeKey] != nil }
    }

    var yearNumber: Int? {
        get {
            queue.sync { (attributes[Self.yearAttributeKey] as? NSNumber)?.intValue }
        }
        set {
            queue.sync {
                if let newValue {
                    attributes[Self.yearAttributeKey] = NSNumber(value: newValue)
                } else {
                    attributes.removeValue(forKey: Self.yearAttributeKey)
                }
            }
        }
    }

    var seasonNumber: Int? {
        get {
            queue.sync { (attributes[Self.seasonAttributeKey] as? NSNumber)?.intValue }
        }
        set {
            queue.sync {
                if let newValue {
                    attributes[Self.seasonAttributeKey] = NSNumber(value: newValue)
                } else {
                    attributes.removeValue(forKey: Self.seasonAttributeKey)
                }
            }
        }
    }

    var episodeNumber: Int? {
        get {
            queue.sync { (attributes[Self.episodeAttributeKey] as? NSNumber)?.intValue }
        }
        set {
            queue.sync {
                if let newValue {
                    attributes[Self.episodeAttributeKey] = NSNumber(value: newValue)
                } else {
                    attributes.removeValue(forKey: Self.episodeAttributeKey)
                }
            }
        }
    }

    var mediaName: String {
        get {
            queue.sync { attributes[Self.mediaNameAttributeKey] as? String ?? "" }
        }
        set {
            queue.sync {
                let trimmedName = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmedName.isEmpty {
                    attributes.removeValue(forKey: Self.mediaNameAttributeKey)
                } else {
                    attributes[Self.mediaNameAttributeKey] = trimmedName
                }
            }
        }
    }

    var parsedMetadataResultCount: Int {
        parsedMetadataResults.count
    }

    var hasHighConfidenceParsedMetadata: Bool {
        parsedMetadataResults.contains { $0.isSelectableCandidate && $0.confidence == .high }
    }

    var manualMetadataCandidate: ParsedMediaMetadata? {
        parsedMetadataResults.first { $0.collector == .manual }
    }

    var selectedParsedMetadataResult: ParsedMediaMetadata? {
        guard let selectedMetadataResultIndex else { return nil }
        return parsedMetadataResult(at: selectedMetadataResultIndex)
    }

    func defaultMetadataLookupCandidates() -> [ParsedMediaMetadata] {
        let highConfidenceAIResults = parsedMetadataResults.filter {
            $0.collector == .appleIntelligence && $0.confidence == .high && $0.isSelectableCandidate
        }
        if !highConfidenceAIResults.isEmpty {
            return highConfidenceAIResults
        }
        if let selectedCandidate = selectedParsedMetadataResult,
           selectedCandidate.isConfidentIdentification {
            return [selectedCandidate]
        }
        return []
    }

    /// Enrich a still-selected TV identification without replacing existing or edited coordinates.
    func fillMissingEpisodeCoordinates(season: Int?, episode: Int?, for candidate: ParsedMediaMetadata) {
        guard candidate.mediaType == .tv,
              selectedParsedMetadataResult == candidate,
              let index = selectedMetadataResultIndex else { return }
        if seasonNumber == nil, let season, season >= 0 { seasonNumber = season }
        if episodeNumber == nil, let episode, episode > 0 { episodeNumber = episode }
        parsedMetadataResults[index].season = seasonNumber
        parsedMetadataResults[index].episode = episodeNumber
    }

    func updateSelectedMetadataIdentifiers(imdbID: String?, tmdbID: Int?, tvdbID: Int?) {
        guard let selectedMetadataResultIndex,
              parsedMetadataResults.indices.contains(selectedMetadataResultIndex) else { return }
        parsedMetadataResults[selectedMetadataResultIndex].imdbID =
            imdbID ?? parsedMetadataResults[selectedMetadataResultIndex].imdbID
        parsedMetadataResults[selectedMetadataResultIndex].tmdbID =
            tmdbID ?? parsedMetadataResults[selectedMetadataResultIndex].tmdbID
        parsedMetadataResults[selectedMetadataResultIndex].tvdbID =
            tvdbID ?? parsedMetadataResults[selectedMetadataResultIndex].tvdbID
    }

    /// Presentation only: lookup titles and candidate identity remain unchanged.
    func metadataCandidateDisplayTitle(at index: Int) -> String {
        guard let candidate = parsedMetadataResult(at: index) else { return "" }
        let series = candidate.title ?? ""
        let episodeTitle = candidate.collector == .embeddedFile ? embeddedEpisodeTitle : fetchedEpisodeTitles[index]
        guard candidate.mediaType == .tv, let episode = episodeTitle,
              episode.localizedCaseInsensitiveCompare(series) != .orderedSame else { return series }
        return series + " — " + episode
    }

    func setEmbeddedEpisodeTitle(_ title: String?) {
        let cleanedTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        queue.sync { embeddedEpisodeTitle = cleanedTitle?.isEmpty == false ? cleanedTitle : nil }
    }

    var embeddedEpisodeTitleForComparison: String? {
        queue.sync { embeddedEpisodeTitle }
    }

    func setFetchedEpisodeTitle(_ title: String?, for candidate: ParsedMediaMetadata) {
        guard let index = parsedMetadataResults.firstIndex(of: candidate) else { return }
        let title = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        fetchedEpisodeTitles[index] = candidate.mediaType == .tv && title?.isEmpty == false ? title : nil
    }

    func clearFetchedEpisodeTitles(for candidates: [ParsedMediaMetadata]) {
        for candidate in candidates { setFetchedEpisodeTitle(nil, for: candidate) }
    }

    func parsedMetadataResult(at index: Int) -> ParsedMediaMetadata? {
        guard parsedMetadataResults.indices.contains(index) else { return nil }
        return parsedMetadataResults[index]
    }

    @discardableResult
    func setParsedMetadataResults(_ results: [ParsedMediaMetadata]) -> Bool {
        if metadataWasManuallyEdited,
           let manualResult = parsedMetadataResults.first(where: { $0.collector == .manual }) {
            parsedMetadataResults = [manualResult]
            selectedMetadataResultIndex = 0
            return false
        }

        fetchedEpisodeTitles.removeAll()
        parsedMetadataResults = results

        guard !metadataWasManuallyEdited else { return false }
        let completeEmbeddedIndex = results.firstIndex(where: \.isCompleteEmbeddedMediaMetadata)
        if let preferredIndex = completeEmbeddedIndex ?? results.firstIndex(where: {
            $0.isSelectableCandidate && $0.confidence == .high
        }) {
            applyParsedMetadata(results[preferredIndex], manuallySelected: false)
            selectedMetadataResultIndex = preferredIndex
            return true
        }

        let hasExistingMetadata = !mediaName.isEmpty || yearNumber != nil ||
            seasonNumber != nil || episodeNumber != nil || format != .video
        if hasExistingMetadata {
            selectedMetadataResultIndex = results.firstIndex {
                $0.isSelectableCandidate && $0.title?.localizedCaseInsensitiveCompare(mediaName) == .orderedSame
            }
            return false
        }

        selectedMetadataResultIndex = nil
        return false
    }

    func setTechnicalMediaProperties(_ properties: TechnicalMediaProperties?) {
        technicalMediaProperties = properties
    }

    func selectParsedMetadataResult(at index: Int) {
        guard let result = parsedMetadataResult(at: index), result.isSelectableCandidate else { return }
        clearFetchedMetadataForEditor()
        applyParsedMetadata(result, manuallySelected: true)
        selectedMetadataResultIndex = index
    }

    private func applyParsedMetadata(_ result: ParsedMediaMetadata, manuallySelected: Bool) {
        guard result.isSelectableCandidate, let title = result.title else { return }
        switch result.mediaType {
        case .tv:
            format = .tv
            seasonNumber = result.season
            episodeNumber = result.episode
        case .movie:
            format = .movie
            seasonNumber = nil
            episodeNumber = nil
        case .unknown:
            return
        }
        mediaName = title
        yearNumber = result.year
        queue.sync { attributes[Self.identificationSourceAttributeKey] = result.collector.rawValue }
        metadataWasManuallyEdited = manuallySelected
    }

    var hasSavedIdentification: Bool {
        !mediaName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && format != .video
    }

    @discardableResult
    func restoreSavedIdentificationForLookup(matching candidates: [ParsedMediaMetadata]) -> Bool {
        guard hasSavedIdentification else { return false }
        let expectedType: ParsedMediaMetadata.MediaType = format == .movie ? .movie : .tv
        let savedSource = queue.sync { (attributes[Self.identificationSourceAttributeKey] as? String).flatMap(MetadataCollectorSource.init(rawValue:)) }
        if let savedSource, savedSource != .manual {
            parsedMetadataResults = [ParsedMediaMetadata(
                originalFilename: fileURL.lastPathComponent, title: mediaName, mediaType: expectedType,
                year: yearNumber, season: seasonNumber, episode: episodeNumber,
                confidence: .high, collector: savedSource
            )]
            selectedMetadataResultIndex = 0
            metadataWasManuallyEdited = false
            return true
        }
        if savedSource == .manual {
            metadataWasManuallyEdited = true
            updateManualMetadataResult(year: yearNumber, season: seasonNumber, episode: episodeNumber)
            return true
        }
        if let index = candidates.firstIndex(where: {
            $0.mediaType == expectedType && $0.confidence == .high &&
                $0.title?.localizedCaseInsensitiveCompare(mediaName) == .orderedSame
        }) {
            parsedMetadataResults = candidates
            if let yearNumber { parsedMetadataResults[index].year = yearNumber }
            if let seasonNumber { parsedMetadataResults[index].season = seasonNumber }
            if let episodeNumber { parsedMetadataResults[index].episode = episodeNumber }
            selectedMetadataResultIndex = index
            metadataWasManuallyEdited = false
        } else {
            metadataWasManuallyEdited = true
            updateManualMetadataResult(year: yearNumber, season: seasonNumber, episode: episodeNumber)
        }
        return true
    }

    func beginMediaNameEditing() {
        isEditingMediaName = true
    }

    @discardableResult
    func finishMediaNameEditing(with value: String) -> Bool {
        let updatedName = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let nameChanged = updatedName.localizedCaseInsensitiveCompare(mediaName) != .orderedSame
        mediaName = updatedName
        isEditingMediaName = false
        guard nameChanged else {
            guard !updatedName.isEmpty, format != .video, metadataLookupResultForProcessing == nil else { return false }
            metadataWasManuallyEdited = true
            updateManualMetadataResult(year: yearNumber, season: seasonNumber, episode: episodeNumber)
            return true
        }

        metadataWasManuallyEdited = true
        retryAfterMetadataChangeIfNeeded()
        yearNumber = nil
        seasonNumber = nil
        episodeNumber = nil

        updateManualMetadataResult(year: nil, season: nil, episode: nil)

        invalidateExistingMetadataAnalysis()
        invalidateMetadataValidationForManualEdit()
        return true
    }

    func setFormatManually(_ newFormat: Format) {
        format = newFormat
        if newFormat != .tv {
            seasonNumber = nil
            episodeNumber = nil
        }
        metadataWasManuallyEdited = true
        updateManualMetadataResult(year: yearNumber, season: seasonNumber, episode: episodeNumber)
        invalidateMetadataValidationForManualEdit()
    }

    private func updateManualMetadataResult(year: Int?, season: Int?, episode: Int?) {
        queue.sync { attributes[Self.identificationSourceAttributeKey] = MetadataCollectorSource.manual.rawValue }
        fetchedEpisodeTitles.removeAll()
        let mediaType: ParsedMediaMetadata.MediaType
        switch format {
        case .tv: mediaType = .tv
        case .movie: mediaType = .movie
        case .video: mediaType = .unknown
        }

        guard !mediaName.isEmpty else {
            parsedMetadataResults = []
            selectedMetadataResultIndex = nil
            return
        }

        let manualResult = ParsedMediaMetadata(
            originalFilename: fileURL.lastPathComponent,
            title: mediaName,
            mediaType: mediaType,
            year: year,
            season: season,
            episode: episode,
            confidence: .high,
            collector: .manual
        )
        parsedMetadataResults = [manualResult]
        selectedMetadataResultIndex = 0
    }

    func markMetadataAsManuallyEdited() {
        metadataWasManuallyEdited = true
        retryAfterMetadataChangeIfNeeded()
        invalidateExistingMetadataAnalysis()
        clearFetchedMetadataForEditor()

        guard let metadata = mp4File?.metadata else {
            invalidateMetadataValidationForManualEdit()
            return
        }
        if let candidate = selectedParsedMetadataResult, candidate.mediaType == .tv {
            let episode = metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyName).first?.stringValue
            setFetchedEpisodeTitle(episode, for: candidate)
        }

        let analysis = existingMetadataAnalysis(in: metadata)
        remoteMetadataValidationLock.lock()
        let previousValidation = remoteMetadataValidation
        remoteMetadataValidationLock.unlock()
        let complete: Bool
        switch metadataMediaType {
        case .movie: complete = analysis.hasName && analysis.hasYear
        case .tv: complete = analysis.hasTVShow && analysis.hasName && analysis.hasSeason && analysis.hasEpisode
        case .unknown: complete = analysis.hasDetails
        }
        let hasPendingDetails = previousValidation?.detailsReadiness == .ready
        let hasOnlineArtwork = previousValidation?.artworkReadiness == .ready
            && previousValidation?.onlineArtworkFound == true
        let detailsNote = "Manual edits have not been verified online."
        let artworkNote = "Artwork lookup results are from before the manual edit."
        func appendingNote(_ note: String, to text: String) -> String {
            text.contains(note) ? text : [text, note].filter { !$0.isEmpty }.joined(separator: "\n")
        }
        setRemoteMetadataValidation(RemoteMetadataValidation(
            detailsReadiness: hasPendingDetails ? .ready : (complete ? .unchanged : .unknown),
            detailsTooltip: hasPendingDetails
                ? appendingNote(detailsNote, to: previousValidation?.detailsTooltip ?? "")
                : (complete
                    ? "Required metadata is present in the queued item. Manual edits have not been verified online."
                    : "The queued item has incomplete required metadata. Manual edits have not been verified online."),
            artworkReadiness: hasOnlineArtwork ? .ready : (analysis.hasArtwork ? .unchanged : .unknown),
            artworkTooltip: hasOnlineArtwork
                ? appendingNote(artworkNote, to: previousValidation?.artworkTooltip ?? "")
                : (analysis.hasArtwork
                    ? "Artwork is present in the queued item. Its match has not been verified online."
                    : "No artwork is present in the queued item."),
            detailsStatusSymbol: hasPendingDetails ? previousValidation?.detailsStatusSymbol : nil,
            detailsStatusColor: hasPendingDetails ? previousValidation?.detailsStatusColor : nil,
            onlineArtworkFound: hasOnlineArtwork
        ), forManualNameChange: true)
    }

    func markChaptersAsManuallyEdited() {
        queue.sync {
            if statusInternal == .completed || statusInternal == .failed {
                statusInternal = .ready
                failureReasonInternal = nil
                failureOutputFingerprint = nil
            }
        }
    }

    func refreshManualMetadataCandidate() {
        updateManualMetadataResult(year: yearNumber, season: seasonNumber, episode: episodeNumber)
    }

    private func invalidateMetadataValidationForManualEdit() {
        clearFetchedMetadataForEditor()
        setRemoteMetadataValidation(RemoteMetadataValidation(
            detailsReadiness: .unknown,
            detailsTooltip: "Metadata was changed manually.\nAction: Search again to verify these details.",
            artworkReadiness: .unknown,
            artworkTooltip: "Metadata was changed manually.\nAction: Search for artwork for this title."
        ), forManualNameChange: true)
    }

    var containerFormatReadiness: FormatReadiness {
        if fileReadinessIndicatorsArePending { return .unknown }
        containerReadinessLock.lock()
        defer { containerReadinessLock.unlock() }
        if let cachedContainerFormatReadiness {
            return cachedContainerFormatReadiness
        }

        let readiness = determineContainerFormatReadiness()
        cachedContainerFormatReadiness = readiness
        return readiness
    }

    var containerFormatTooltip: String {
        if fileReadinessIndicatorsArePending {
            return "Checking the container format."
        }
        let input = containerDescription(for: fileURL)
        let output = containerDescription(for: destURL)
        switch containerFormatReadiness {
        case .unchanged:
            return "The \(input) container is ready; no change is needed."
        case .ready:
            if hasTruncatedNCLXColorAtom {
                return "Old color information found, the file needs to be re-written in modern MPEG-4 format."
            }
            if usesAVFoundationFallback {
                return "MP42Foundation could not open this \(input) file directly. Moover will use AVFoundation to rebuild it as \(output). See the debug log for the MP42Foundation error."
            }
            return "The \(input) file will be converted to \(output)."
        case .minorIssues:
            if hasTruncatedNCLXColorAtom {
                // this one is rare, it appears to be one version of Handbrake that wrote these out in the older format.
                // it's not really an error, the video plays fine at least in QT, but AVF will fix it on write
                return "Old color information found, the file needs to be re-written in modern MPEG-4 format."
            }
            if usesAVFoundationFallback {
                return "MP42Foundation could not open this \(input) file directly. Moover must use AVFoundation to rebuild it as \(output). See the debug log for the MP42Foundation error."
            }
            return "The \(input) file will be converted to \(output)."
        case .blocked:
            return "The \(input) container could not be read or converted."
        case .notApplicable, .unknown:
            return "The container format could not be determined."
        }
    }

    private var usesAVFoundationFallback: Bool {
        if hasTruncatedNCLXColorAtom { return true }
        #if SB_SANDBOX
        let fileToken = MP42SecurityAccessToken(object: fileURL as NSURL)
        #endif
        let typeIdentifier = try? fileURL.resourceValues(forKeys: [.typeIdentifierKey]).typeIdentifier
        guard ContainerFormatPolicy.opensAsMP42Representation(typeIdentifier: typeIdentifier),
              (try? MP42File(url: fileURL)) == nil else { return false }
        return (try? MP42FileImporter(url: fileURL)) != nil
    }

    /// Reads tracks through MP42 when possible, then falls back to its
    /// AVFoundation-backed importer for MP4s rejected by the atom parser.
    private func tracksForFormatAnalysis(using mediaRead: QueueItemMediaRead? = nil) -> (tracks: [MP42Track], isDirectMP42File: Bool)? {
        if let mediaRead {
            guard mediaRead.mp42File != nil || mediaRead.importer != nil else { return nil }
            return (mediaRead.tracks, mediaRead.mp42File != nil)
        }

        #if SB_SANDBOX
        let fileToken = MP42SecurityAccessToken(object: fileURL as NSURL)
        #endif

        let typeIdentifier = try? fileURL.resourceValues(forKeys: [.typeIdentifierKey]).typeIdentifier
        if ContainerFormatPolicy.opensAsMP42Representation(typeIdentifier: typeIdentifier),
           let file = try? MP42File(url: fileURL) {
            return (file.tracks, true)
        }
        guard let importer = try? MP42FileImporter(url: fileURL) else { return nil }
        return (importer.tracks, false)
    }

    private func containerDescription(for url: URL) -> String {
        let extensionName = url.pathExtension.lowercased()
        let containerName: String
        switch extensionName {
        case "mp4", "m4v": containerName = "MPEG-4"
        case "m4a", "m4b", "m4r": containerName = "MPEG-4 Audio"
        case "mov": containerName = "QuickTime"
        case "mkv": containerName = "MKV (Matroska)"
        case "avi": containerName = "AVI"
        case "webm": containerName = "WebM"
        case "ts", "m2ts": containerName = "MPEG Transport Stream"
        case "wmv": containerName = "Windows Media"
        default: containerName = extensionName.isEmpty ? "Unknown container" : extensionName.uppercased()
        }
        return containerName
    }

    private func determineContainerFormatReadiness(using mediaRead: QueueItemMediaRead? = nil) -> FormatReadiness {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return .blocked }

        #if SB_SANDBOX
        let fileToken = MP42SecurityAccessToken(object: fileURL as NSURL)
        #endif

        let typeIdentifier = try? fileURL.resourceValues(forKeys: [.typeIdentifierKey]).typeIdentifier
        let isExistingMP4Representation = ContainerFormatPolicy.opensAsMP42Representation(typeIdentifier: typeIdentifier)

        if isExistingMP4Representation {
            // Existing MPEG-4 files are edited in place when the output extension
            // stays the same. A different extension takes the copy-and-update path.
            let directFile: MP42File?
            if let mediaRead {
                directFile = mediaRead.mp42File
            } else {
                directFile = try? MP42File(url: fileURL)
            }
            if directFile != nil {
                return queueReadiness(from: ContainerFormatPolicy.readiness(
                    isMP42Representation: true,
                    hasConvertibleTracks: true,
                    sourceURL: fileURL,
                    destinationURL: destURL
                ))
            }

            // MP42's direct reader can reject otherwise playable MP4s. If the
            // AVFoundation importer can read the tracks, processing can continue,
            // but it must write a complete replacement file.
            let importer: MP42FileImporter?
            if let mediaRead {
                importer = mediaRead.importer
            } else {
                importer = try? MP42FileImporter(url: fileURL)
            }
            guard let importer else { return .blocked }
            let convertibleTracks = importer.tracks.filter {
                isTrackMuxable($0.format) || trackNeedConversion($0.format)
            }
            guard !convertibleTracks.isEmpty else { return .blocked }
            // Keep the indicator green for a readable MP4 whose container stays
            // MPEG-4; the tooltip explains that this fallback still rewrites it.
            if fileURL.pathExtension.caseInsensitiveCompare(destURL.pathExtension) == .orderedSame {
                return .ready
            }
            return queueReadiness(from: ContainerFormatPolicy.readiness(
                isMP42Representation: false,
                hasConvertibleTracks: true,
                sourceURL: fileURL,
                destinationURL: destURL
            ))
        }

        // Other readable formats are imported into a new MP42File and written as
        // a new container. The track checks mirror QueueItem.prepare().
        let importer: MP42FileImporter?
        if let mediaRead {
            importer = mediaRead.importer
        } else {
            importer = try? MP42FileImporter(url: fileURL)
        }
        guard let importer else { return .blocked }
        let convertibleTracks = importer.tracks.filter {
            isTrackMuxable($0.format) || trackNeedConversion($0.format)
        }
        return queueReadiness(from: ContainerFormatPolicy.readiness(
            isMP42Representation: false,
            hasConvertibleTracks: !convertibleTracks.isEmpty,
            sourceURL: fileURL,
            destinationURL: destURL
        ))
    }

    private func queueReadiness(from readiness: ContainerFormatPolicy.Readiness) -> FormatReadiness {
        switch readiness {
        case .unchanged: return .unchanged
        case .simpleChange: return .ready
        case .fullRewrite: return .ready
        case .unavailable: return .blocked
        }
    }

    var videoFormatReadiness: FormatReadiness {
        if fileReadinessIndicatorsArePending { return .unknown }
        return videoFormatAnalysis().readiness
    }

    var videoFormatTooltip: String {
        if fileReadinessIndicatorsArePending {
            return "Checking the video format."
        }
        return videoFormatAnalysis().tooltip
    }

    private func videoFormatAnalysis(using mediaRead: QueueItemMediaRead? = nil) -> VideoFormatAnalysis {
        videoFormatAnalysisLock.lock()
        defer { videoFormatAnalysisLock.unlock() }
        if let cachedVideoFormatAnalysis, cachedVideoForceHvc1 == Prefs.forceHvc1 {
            return cachedVideoFormatAnalysis
        }

        let analysis = determineVideoFormatAnalysis(using: mediaRead)
        cachedVideoForceHvc1 = Prefs.forceHvc1
        cachedVideoFormatAnalysis = analysis
        return analysis
    }

    private func determineVideoFormatAnalysis(using mediaRead: QueueItemMediaRead? = nil) -> VideoFormatAnalysis {
        let blockedTooltip = "The video format could not be read."
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return VideoFormatAnalysis(readiness: .blocked, tooltip: blockedTooltip)
        }

        #if SB_SANDBOX
        let fileToken = MP42SecurityAccessToken(object: fileURL as NSURL)
        #endif

        guard let trackRead = tracksForFormatAnalysis(using: mediaRead) else {
            return VideoFormatAnalysis(readiness: .blocked, tooltip: blockedTooltip)
        }
        let tracks = trackRead.tracks

        let videoTracks = tracks.compactMap { track -> MP42VideoTrack? in
            guard !(track is MP42SubtitleTrack), !(track is MP42ClosedCaptionTrack) else { return nil }
            return track as? MP42VideoTrack
        }
        guard !videoTracks.isEmpty else {
            return VideoFormatAnalysis(readiness: .blocked, tooltip: "No video track was found.")
        }

        let unsupportedTracks = videoTracks.filter {
            !isTrackMuxable($0.format) && !trackNeedConversion($0.format)
        }
        let inputFormats = videoTracks.map { $0.formatSummary }.reduce(into: [String]()) { result, format in
            if !result.contains(format) { result.append(format) }
        }
        let outputFormats = videoTracks.map { track in
            let preferredFormat = VideoFormatPolicy.preferredFormat(for: track.format, forceHvc1: forceHvc1ForQueue)
            return VideoFormatPolicy.displayName(for: preferredFormat, fallback: track.formatSummary)
        }.reduce(into: [String]()) { result, format in
            if !result.contains(format) { result.append(format) }
        }
        let inputDescription = inputFormats.joined(separator: ", ")
        let outputDescription = outputFormats.joined(separator: ", ")

        guard unsupportedTracks.isEmpty else {
            return VideoFormatAnalysis(readiness: .blocked, tooltip: "The \(inputDescription) video format cannot be converted.")
        }

        let requiresPreferredFormatChange = videoTracks.contains {
            VideoFormatPolicy.preferredFormat(for: $0.format, forceHvc1: forceHvc1ForQueue) != $0.format
        }
        guard requiresPreferredFormatChange else {
            return VideoFormatAnalysis(readiness: .unchanged, tooltip: "\(inputDescription) video is ready; no conversion is needed.")
        }

        // HEVC sample-entry normalization can happen during an in-place MP4
        // update. Imported formats need a complete mux into the output container.
        return VideoFormatAnalysis(
            readiness: .ready,
            tooltip: trackRead.isDirectMP42File
                ? "\(inputDescription) video will be normalized to \(outputDescription) during the MP4 update."
                : "\(inputDescription) video will be rewritten as \(outputDescription)."
        )
    }

    var audioFormatReadiness: FormatReadiness {
        if fileReadinessIndicatorsArePending { return .unknown }
        return audioFormatAnalysis().readiness
    }

    var audioFormatTooltip: String {
        if fileReadinessIndicatorsArePending {
            return "Checking the audio format."
        }
        return audioFormatAnalysis().tooltip
    }

    private func audioFormatAnalysis(using mediaRead: QueueItemMediaRead? = nil) -> AudioFormatAnalysis {
        // The working file can be edited without replacing its object. Do not
        // reuse startup analysis for its mutable track conversion settings.
        if mediaRead == nil, mp4File != nil {
            return determineAudioFormatAnalysis()
        }
        audioFormatAnalysisLock.lock()
        defer { audioFormatAnalysisLock.unlock() }
        if let cachedAudioFormatAnalysis {
            return cachedAudioFormatAnalysis
        }

        let analysis = determineAudioFormatAnalysis(using: mediaRead)
        cachedAudioFormatAnalysis = analysis
        return analysis
    }

    private func determineAudioFormatAnalysis(using mediaRead: QueueItemMediaRead? = nil) -> AudioFormatAnalysis {
        let blockedTooltip = "The audio format could not be read."
        func uniqueAudioFormats(_ formats: [String]) -> [String] {
            formats.reduce(into: [String]()) { result, format in
                if !result.contains(format) { result.append(format) }
            }
        }
        func audioFormatList(_ formats: [String]) -> String {
            switch formats.count {
            case 0: return "audio formats"
            case 1: return formats[0]
            case 2: return formats.joined(separator: " and ")
            default: return formats.dropLast().joined(separator: ", ") + ", and " + formats[formats.count - 1]
            }
        }
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return AudioFormatAnalysis(readiness: .blocked, tooltip: blockedTooltip)
        }

        #if SB_SANDBOX
        let fileToken = MP42SecurityAccessToken(object: fileURL as NSURL)
        #endif

        if mediaRead == nil, let file = mp4File {
            let tracks = file.tracks.compactMap { $0 as? MP42AudioTrack }
            guard !tracks.isEmpty else {
                return AudioFormatAnalysis(readiness: .blocked, tooltip: "No audio track was found.")
            }
            let unsupported = tracks.filter { track in
                let target = track.conversionSettings?.format ?? track.format
                return !isTrackMuxable(target)
            }
            guard unsupported.isEmpty else {
                return AudioFormatAnalysis(readiness: .blocked, tooltip: "An audio track has an unsupported output format.")
            }
            let converted = tracks.filter { $0.conversionSettings != nil }
            if converted.isEmpty {
                return AudioFormatAnalysis(readiness: .unchanged, tooltip: "Audio tracks will be kept without conversion.")
            }
            let descriptions = converted.map { track in
                let name = track.name.trimmingCharacters(in: .whitespacesAndNewlines)
                let label = name.isEmpty ? "An audio track" : "The audio track “\(name)”"
                if let source = tracks.first(where: { $0.fallbackTrack === track }) {
                    let sourceName = source.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    let sourceLabel = sourceName.isEmpty ? "an existing audio track" : "the audio track “\(sourceName)”"
                    return "An additional \(track.formatSummary) audio track will be created from \(sourceLabel)."
                }
                return "\(label) will be converted to \(track.formatSummary)."
            }
            let tooltip = converted.count == 1
                ? descriptions[0]
                : "Multiple audio tracks will be converted to \(audioFormatList(uniqueAudioFormats(converted.map(\.formatSummary))))."
            return AudioFormatAnalysis(readiness: .ready, tooltip: tooltip)
        }

        guard let trackRead = tracksForFormatAnalysis(using: mediaRead) else {
            return AudioFormatAnalysis(readiness: .blocked, tooltip: blockedTooltip)
        }
        let tracks = trackRead.tracks

        let audioTracks = tracks.compactMap { $0 as? MP42AudioTrack }
        guard !audioTracks.isEmpty else {
            return AudioFormatAnalysis(readiness: .blocked, tooltip: "No audio track was found.")
        }

        let audioSettings = audioPreferencesSnapshot ?? .current
        let plans = audioTracks.map { AudioFormatPolicy.plan(for: $0, settings: audioSettings) }
        let inputFormats = uniqueAudioFormats(audioTracks.map(\.formatSummary))
        let inputDescription = inputFormats.joined(separator: ", ")

        guard plans.allSatisfy(\.isSupported) else {
            return AudioFormatAnalysis(readiness: .blocked, tooltip: "The \(inputDescription) audio format cannot be converted.")
        }
        guard plans.contains(where: \.requiresConversion) else {
            let tooltip = audioTracks.contains { $0.fallbackTrack != nil }
                ? uniqueAudioFormats(plans.map(\.tooltip)).joined(separator: " ")
                : "\(inputDescription) audio: no conversion is needed."
            return AudioFormatAnalysis(readiness: .unchanged, tooltip: tooltip)
        }

        let convertingPlans = plans.filter(\.requiresConversion)
        let tooltip = convertingPlans.count == 1
            ? convertingPlans[0].tooltip
            : "Multiple audio tracks will be converted to \(audioFormatList(uniqueAudioFormats(convertingPlans.flatMap(\.outputFormats))))."
        return AudioFormatAnalysis(readiness: .ready, tooltip: tooltip)
    }

    var subtitleFormatReadiness: FormatReadiness {
        if fileReadinessIndicatorsArePending { return .unknown }
        let sources = displayedSubtitleSources.filter { $0.isRetained(by: subtitleSavePolicy) }
        if sources.contains(where: { !isTrackMuxable($0.format) && !trackNeedConversion($0.format) }) { return .blocked }
        if sources.contains(where: { !$0.isBitmap }) { return .unchanged }
        if !sources.isEmpty { return .ready }
        return .notApplicable
    }

    var hasRetainedTextSubtitles: Bool {
        displayedSubtitleSources.contains { !$0.isBitmap && $0.isRetained(by: subtitleSavePolicy) }
    }

    var subtitleFormatTooltip: String {
        if fileReadinessIndicatorsArePending { return "Checking the subtitle format." }
        let coverage = selectedSubtitleLanguageCoverage
        var lines: [String] = []

        if coverage.selected.count == 1, let language = coverage.selected.first {
            let name = SubtitleSourceSummary.languageName(language)
            if coverage.inFile.contains(where: { SubtitleSourceSummary.matches($0, language) }) {
                lines.append("\(name) subtitles are already in the file.")
            } else if coverage.online.contains(where: { SubtitleSourceSummary.matches($0, language) }) {
                lines.append("\(name) subtitles were found online and will be added.")
            }
        } else if coverage.selected.count > 1 {
            if coverage.inFile.count == coverage.selected.count {
                lines.append("Subtitles for your selected languages are already in the file.")
            } else if !coverage.inFile.isEmpty {
                if coverage.inFile.count == 1 && coverage.online.count == 1 {
                    let inFileName = SubtitleSourceSummary.languageName(coverage.inFile[0])
                    let onlineName = SubtitleSourceSummary.languageName(coverage.online[0])
                    lines.append("\(inFileName) subtitles are already in the file, and \(onlineName) was found online and will be added.")
                } else {
                    lines.append("Subtitles for some of your selected languages are already in the file.")
                    if coverage.online.count == 1, let language = coverage.online.first {
                        lines.append("\(SubtitleSourceSummary.languageName(language)) was found online and will be added.")
                    } else if coverage.online.count > 1 {
                        lines.append("Others were found online and will be added.")
                    }
                }
            } else if !coverage.online.isEmpty {
                lines.append(coverage.online.count == coverage.selected.count
                    ? "Subtitles for all of your selected languages were found online and will be added."
                    : "Subtitles for some of your selected languages were found online and will be added.")
            }
        }

        let retained = displayedSubtitleSources.filter { $0.isRetained(by: subtitleSavePolicy) }
        if retained.contains(where: { $0.needsTextConversion && !$0.isBitmap }) {
            lines.append("Existing text subtitles will be converted to tx3g.")
        }
        let textLanguages = retained.filter { !$0.isBitmap }.map(\.language)
            + availablePendingSubtitles.map(\.language)
        let selectedLanguages = subtitleSavePolicy?.languages ?? QueueSubtitleSettings.load().selectedLanguages
        let needsVobSubOCR = (subtitleSavePolicy?.useVobSub ?? Prefs.subtitleConvertBitmap)
            && retained.contains { source in
                source.format == kMP42SubtitleCodecType_VobSub
                    && selectedLanguages.contains { SubtitleSourceSummary.matches(source.language, $0) }
                    && !textLanguages.contains { SubtitleSourceSummary.matches($0, source.language) }
            }
        if retained.contains(where: { $0.format == kMP42SubtitleCodecType_PGS }) || needsVobSubOCR {
            lines.append("Some existing bitmap subtitles may be used to create tx3g tracks.")
        }

        if subtitleSavePolicy?.removeUnselected == true {
            let removedLanguages = Array(Set(sourceSubtitles.filter { subtitleSavePolicy?.removes(language: $0.language) == true }.map(\.language))).sorted()
            if removedLanguages.count == 1, let language = removedLanguages.first {
                lines.append("\(SubtitleSourceSummary.languageName(language)) subtitles in the file will be removed.")
            } else if !removedLanguages.isEmpty {
                lines.append("Other languages in the file will be removed.")
            }
        }

        return lines.joined(separator: " ")
    }

    /// Bitmap preservation is secondary information and follows coverage and lookup outcomes.
    var subtitlePreservationTooltip: String {
        let retained = displayedSubtitleSources.filter { $0.isBitmap && $0.isRetained(by: subtitleSavePolicy) }
        var notes: [String] = []
        if subtitleSavePolicy?.removeAllVobSub == true {
            notes.append("All original VobSub tracks will be removed.")
        }
        if subtitleSavePolicy?.removeAllVobSub != true, retained.contains(where: { $0.format == kMP42SubtitleCodecType_VobSub }) {
            let usesOCR = subtitleSavePolicy?.useVobSub ?? Prefs.subtitleConvertBitmap
            let keepsOriginal = subtitleSavePolicy?.keepVobSub ?? Prefs.subtitleKeepVobSub
            let languages = Array(Set(retained.filter { $0.format == kMP42SubtitleCodecType_VobSub }.map(\.language))).sorted()
            let names = languages.map(SubtitleSourceSummary.languageName).joined(separator: ", ")
            notes.append(usesOCR && !keepsOriginal
                ? "VobSub originals used for OCR in \(names) will not be kept."
                : "Existing VobSub tracks in \(names) will be copied as-is.")
        }
        if retained.contains(where: { $0.format == kMP42SubtitleCodecType_PGS }) {
            notes.append("Original PGS tracks cannot be copied as-is into MP4.")
        }
        return notes.joined(separator: " ")
    }

    var subtitleTooltip: String {
        [subtitleFormatTooltip, subtitleLookupStatusTooltip, subtitlePreservationTooltip, "Double click to edit."]
            .filter { !$0.isEmpty }.joined(separator: " ")
    }

    var subtitleLookupStatusTooltip: String {
        // Restored downloads can satisfy coverage without any new provider search.
        // Their addition is already explained by subtitleFormatTooltip.
        if !availablePendingSubtitles.isEmpty && missingSubtitleLanguages.isEmpty { return "" }
        switch subtitleLookup.status {
        case .found:
            return "Subtitles were found on " + subtitleLookup.foundProviders.joined(separator: ", ") + "."
        case .waiting: return "Waiting to search for subtitles."
        case .searching: return "Searching for subtitles."
        case .notFound: return "No subtitles were found for the missing languages."
        case .failed: return "Subtitle lookup failed."
        case .cancelled: return "Subtitle lookup was stopped."
        case .notConfigured: return "Subtitle lookup is not configured."
        case .disabled:
            if subtitleSavePolicy?.languages.isEmpty == true { return "No subtitle languages selected." }
            return missingSubtitleLanguages.isEmpty
                ? ""
                : "Subtitle lookup is disabled."
        }
    }

    private func subtitleFormatAnalysis(using mediaRead: QueueItemMediaRead? = nil) -> SubtitleFormatAnalysis {
        subtitleFormatAnalysisLock.lock()
        defer { subtitleFormatAnalysisLock.unlock() }
        if let cachedSubtitleFormatAnalysis {
            return cachedSubtitleFormatAnalysis
        }

        let analysis = determineSubtitleFormatAnalysis(using: mediaRead)
        cachedSubtitleFormatAnalysis = analysis
        return analysis
    }

    private func determineSubtitleFormatAnalysis(using mediaRead: QueueItemMediaRead? = nil) -> SubtitleFormatAnalysis {
        let blockedTooltip = "The subtitle format could not be read."
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return SubtitleFormatAnalysis(readiness: .blocked, tooltip: blockedTooltip)
        }

        #if SB_SANDBOX
        let fileToken = MP42SecurityAccessToken(object: fileURL as NSURL)
        #endif

        guard let trackRead = tracksForFormatAnalysis(using: mediaRead) else {
            return SubtitleFormatAnalysis(readiness: .blocked, tooltip: blockedTooltip)
        }
        let tracks = trackRead.tracks

        let subtitleTracks = tracks.compactMap { $0 as? MP42SubtitleTrack }
        guard !subtitleTracks.isEmpty else {
            return SubtitleFormatAnalysis(readiness: .notApplicable, tooltip: "No subtitle tracks are present.")
        }

        let convertVobSub = subtitleSavePolicy?.useVobSub ?? Prefs.subtitleConvertBitmap
        let plans = subtitleTracks.map { SubtitleFormatPolicy.plan(for: $0, convertVobSub: convertVobSub) }
        func unique(_ values: [String]) -> [String] {
            values.reduce(into: [String]()) { result, value in
                if !result.contains(value) {
                    result.append(value)
                }
            }
        }
        let inputFormats = unique(subtitleTracks.map(\.formatSummary))
        let inputDescription = inputFormats.joined(separator: ", ")
        let outputDescription = unique(plans.map(\.outputFormat)).joined(separator: ", ")

        guard plans.allSatisfy(\.isSupported) else {
            return SubtitleFormatAnalysis(readiness: .blocked, tooltip: "The \(inputDescription) subtitle format cannot be converted.")
        }
        guard plans.contains(where: \.requiresConversion) else {
            return SubtitleFormatAnalysis(readiness: .unchanged, tooltip: "Subtitle tracks are ready; no conversion is needed.")
        }

        // Subtitle conversion requires rewriting the affected subtitle samples.
        return SubtitleFormatAnalysis(readiness: .ready, tooltip: "\(inputDescription) subtitles will be converted to \(outputDescription).")
    }

    var detailsReadiness: FormatReadiness {
        if metadataReadinessIndicatorsArePending { return .unknown }
        remoteMetadataValidationLock.lock()
        let validation = remoteMetadataValidation
        remoteMetadataValidationLock.unlock()
        if let validation { return validation.detailsReadiness }
        return criticalMetadataState(for: metadataMediaType).isComplete ? .unchanged : .unknown
    }

    var detailsReadinessStatusSymbol: String? {
        guard !metadataReadinessIndicatorsArePending else { return nil }
        remoteMetadataValidationLock.lock()
        let symbol = remoteMetadataValidation?.detailsStatusSymbol
        remoteMetadataValidationLock.unlock()
        return symbol
    }

    var detailsReadinessStatusColor: NSColor? {
        guard !metadataReadinessIndicatorsArePending else { return nil }
        remoteMetadataValidationLock.lock()
        let color = remoteMetadataValidation?.detailsStatusColor
        remoteMetadataValidationLock.unlock()
        return color
    }

    private var hasPendingClearMetadataAction: Bool {
        queue.sync {
            actionsInternal.contains {
                $0 is QueueClearExistingMetadataAction &&
                    (mp4File == nil || !completedPreActionIDs.contains(ObjectIdentifier($0)))
            }
        }
    }

    var detailsReadinessTooltip: String {
        if metadataReadinessIndicatorsArePending {
            return "Metadata details have not been checked yet.\nAction: Wait for the initial metadata check."
        }
        remoteMetadataValidationLock.lock()
        let validation = remoteMetadataValidation
        remoteMetadataValidationLock.unlock()
        if metadataWasManuallyEdited, mp4File != nil, let validation {
            return validation.detailsTooltip
        }
        let criticalState = criticalMetadataState(for: metadataMediaType)
        let hasOnlineDataToMerge = validation?.detailsReadiness == .ready && criticalState.hasAny
        let metadataProvider: String
        switch metadataMediaType {
        case .tv: metadataProvider = "TheTVDB"
        case .movie: metadataProvider = "TMDB"
        case .unknown: metadataProvider = "online"
        }
        let presence: String
        if hasOnlineDataToMerge {
            presence = "Some show information was found inside the file, but additional data was found on \(metadataProvider) and will be merged."
        } else if validation?.detailsReadiness == .unchanged || (validation == nil && criticalState.isComplete) {
            presence = hasPendingClearMetadataAction
                ? "Show information is in the file, but will be erased."
                : "Show information is already present in the file."
        } else if criticalState.isComplete {
            presence = "Show information was found inside the file."
        } else if criticalState.hasAny {
            presence = "Some show information was found inside the file."
        } else {
            presence = ""
        }
        let detailDescription = hasOnlineDataToMerge
            ? "Double click to edit."
            : (validation?.detailsTooltip ?? "Double click to edit.")
        return [presence, detailDescription]
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    var artworkReadiness: FormatReadiness {
        if metadataReadinessIndicatorsArePending { return .unknown }
        remoteMetadataValidationLock.lock()
        let validation = remoteMetadataValidation
        remoteMetadataValidationLock.unlock()
        if let validation { return validation.artworkReadiness }
        return existingMetadataAnalysis().hasArtwork ? .unchanged : .unknown
    }

    var artworkReadinessTooltip: String {
        if metadataReadinessIndicatorsArePending {
            return "Artwork has not been checked yet.\nAction: Wait for the initial metadata check."
        }
        remoteMetadataValidationLock.lock()
        let validation = remoteMetadataValidation
        remoteMetadataValidationLock.unlock()
        if metadataWasManuallyEdited, mp4File != nil, let validation {
            return validation.artworkTooltip
        }
        let hasArtworkInFile = existingMetadataAnalysis().hasArtwork
        let presence: String
        if validation?.onlineArtworkFound == true {
            presence = hasArtworkInFile ? "Artwork is present in the file." : ""
        } else if hasArtworkInFile {
            presence = hasPendingClearMetadataAction
                ? "Existing artwork will be cleared."
                : "Artwork is already present in the file."
        } else {
            presence = "No artwork is present in the file."
        }
        return [presence, validation?.artworkTooltip ?? "Double click to edit."]
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    func setRemoteMetadataValidation(_ validation: RemoteMetadataValidation, forManualNameChange: Bool = false) {
        if metadataWasManuallyEdited && !forManualNameChange { return }
        let effectiveValidation: RemoteMetadataValidation
        if !forManualNameChange,
           validation.artworkReadiness == .blocked,
           existingMetadataAnalysis().hasArtwork {
            effectiveValidation = RemoteMetadataValidation(
                detailsReadiness: validation.detailsReadiness,
                detailsTooltip: validation.detailsTooltip,
                artworkReadiness: .ready,
                artworkTooltip: validation.artworkTooltip,
                detailsStatusSymbol: validation.detailsStatusSymbol,
                detailsStatusColor: validation.detailsStatusColor,
                onlineArtworkFound: validation.onlineArtworkFound
            )
        } else {
            effectiveValidation = validation
        }
        remoteMetadataValidationLock.lock()
        remoteMetadataValidation = effectiveValidation
        remoteMetadataValidationLock.unlock()
    }

    func clearRemoteMetadataValidation() {
        remoteMetadataValidationLock.lock()
        remoteMetadataValidation = nil
        remoteMetadataValidationLock.unlock()
    }

    func cacheFetchedMetadataForEditor(_ metadata: MP42Metadata?) {
        fetchedMetadataForEditorLock.lock()
        fetchedMetadataForEditor = metadata
        fetchedMetadataForProcessing = metadata
        fetchedMetadataForEditorLock.unlock()
    }

    func takeFetchedMetadataForEditor() -> MP42Metadata? {
        fetchedMetadataForEditorLock.lock()
        defer { fetchedMetadataForEditorLock.unlock() }
        let metadata = fetchedMetadataForEditor
        fetchedMetadataForEditor = nil
        return metadata
    }

    func clearFetchedMetadataForEditor() {
        cacheFetchedMetadataForEditor(nil)
    }

    func beginReadinessIndicatorCheck() {
        queue.sync {
            fileReadinessIndicatorsPending = true
            metadataReadinessIndicatorsPending = true
            lookupPreparationPendingInternal = true
        }
    }

    func finishFileReadinessIndicatorCheck() {
        queue.sync { fileReadinessIndicatorsPending = false }
    }

    func finishMetadataReadinessIndicatorCheck() {
        queue.sync { metadataReadinessIndicatorsPending = false }
    }

    func analyzeFileReadinessForStartup(using mediaRead: QueueItemMediaRead) {
        hasTruncatedNCLXColorAtom = mediaRead.hasTruncatedNCLXColorAtom
        containerReadinessLock.lock()
        if cachedContainerFormatReadiness == nil {
            cachedContainerFormatReadiness = determineContainerFormatReadiness(using: mediaRead)
        }
        containerReadinessLock.unlock()
        _ = videoFormatAnalysis(using: mediaRead)
        _ = audioFormatAnalysis(using: mediaRead)
        _ = subtitleFormatAnalysis(using: mediaRead)
        recordSubtitleSources(mediaRead.tracks)
        finishFileReadinessIndicatorCheck()
    }

    func updateChapterDataAvailability(using mediaRead: QueueItemMediaRead) {
        chapterNameQuality = ChapterNameQuality.classify(chapters: mediaRead.chapterEntries)
    }

    func cacheExistingMetadataAnalysis(using mediaRead: QueueItemMediaRead) {
        guard let metadata = mediaRead.metadata else { return }
        existingMetadataAnalysisLock.lock()
        cachedExistingMetadataAnalysis = existingMetadataAnalysis(in: metadata)
        existingMetadataAnalysisLock.unlock()
    }

    var fileReadinessIndicatorsArePending: Bool {
        queue.sync { fileReadinessIndicatorsPending }
    }

    var metadataReadinessIndicatorsArePending: Bool {
        queue.sync { metadataReadinessIndicatorsPending }
    }

    private func existingMetadataAnalysis() -> ExistingMetadataAnalysis {
        existingMetadataAnalysisLock.lock()
        defer { existingMetadataAnalysisLock.unlock() }
        if let cachedExistingMetadataAnalysis {
            return cachedExistingMetadataAnalysis
        }

        let analysis = determineExistingMetadataAnalysis()
        cachedExistingMetadataAnalysis = analysis
        return analysis
    }

    private func determineExistingMetadataAnalysis() -> ExistingMetadataAnalysis {
        // Read the on-disk source/output metadata, not mp4File.metadata. The
        // metadata editor may merge fetched online values into that working copy.
        var result = ExistingMetadataAnalysis(
            hasDetails: false,
            hasArtwork: false,
            hasName: false,
            hasYear: false,
            hasTVShow: false,
            hasSeason: false,
            hasEpisode: false,
            populatedFieldIdentifiers: []
        )
        for url in [fileURL, destURL] where FileManager.default.fileExists(atPath: url.path) {
            #if SB_SANDBOX
            let fileToken = MP42SecurityAccessToken(object: url as NSURL)
            #endif
            let typeIdentifier = try? url.resourceValues(forKeys: [.typeIdentifierKey]).typeIdentifier
            let metadata: MP42Metadata?
            if ContainerFormatPolicy.opensAsMP42Representation(typeIdentifier: typeIdentifier) {
                metadata = (try? MP42File(url: url))?.metadata ?? (try? MP42FileImporter(url: url))?.metadata
            } else {
                metadata = (try? MP42FileImporter(url: url))?.metadata
            }
            guard let metadata else { continue }

            let current = existingMetadataAnalysis(in: metadata)
            result = ExistingMetadataAnalysis(
                hasDetails: result.hasDetails || current.hasDetails,
                hasArtwork: result.hasArtwork || current.hasArtwork,
                hasName: result.hasName || current.hasName,
                hasYear: result.hasYear || current.hasYear,
                hasTVShow: result.hasTVShow || current.hasTVShow,
                hasSeason: result.hasSeason || current.hasSeason,
                hasEpisode: result.hasEpisode || current.hasEpisode,
                populatedFieldIdentifiers: result.populatedFieldIdentifiers.union(current.populatedFieldIdentifiers),
                hasAnyDetails: result.hasAnyDetails || current.hasAnyDetails
            )
            if result.hasDetails && result.hasArtwork {
                break
            }
        }
        return result
    }

    private func existingMetadataAnalysis(in metadata: MP42Metadata) -> ExistingMetadataAnalysis {
        let hasName = metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyName)
            .contains { !($0.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let hasTVShow = metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyTVShow)
            .contains { !($0.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let mediaKind = metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyMediaKind)
            .first?.numberValue?.intValue
        let hasYear = metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyReleaseDate).contains { item in
            if item.dateValue != nil { return true }
            guard let value = item.stringValue else { return false }
            return value.range(of: #"\b(?:18|19|20|21)\d{2}\b"#, options: .regularExpression) != nil
        }
        let hasSeason = metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyTVSeason)
            .contains { $0.numberValue != nil }
        let hasEpisode = metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyTVEpisodeNumber)
            .contains { $0.numberValue != nil }
        let hasCompleteDetails: Bool
        switch mediaKind {
        case MediaKind.movie.rawValue:
            hasCompleteDetails = hasName && hasYear
        case MediaKind.tvShow.rawValue:
            hasCompleteDetails = hasTVShow && hasName && hasSeason && hasEpisode
        default:
            hasCompleteDetails = false
        }
        let hasArtwork = !metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyCoverArt).isEmpty
        let populatedFieldIdentifiers = Set(metadata.items.compactMap { item -> String? in
            if !(item.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return item.identifier }
            if item.numberValue != nil || item.dateValue != nil { return item.identifier }
            if let values = item.arrayValue, !values.isEmpty { return item.identifier }
            return nil
        })
        return ExistingMetadataAnalysis(
            hasDetails: hasCompleteDetails,
            hasArtwork: hasArtwork,
            hasName: hasName,
            hasYear: hasYear,
            hasTVShow: hasTVShow,
            hasSeason: hasSeason,
            hasEpisode: hasEpisode,
            populatedFieldIdentifiers: populatedFieldIdentifiers,
            hasAnyDetails: !populatedFieldIdentifiers.subtracting([MP42MetadataKeyCoverArt]).isEmpty
        )
    }

    private var metadataMediaType: ParsedMediaMetadata.MediaType {
        switch format {
        case .movie: return .movie
        case .tv: return .tv
        case .video: return .unknown
        }
    }

    func criticalMetadataState(for mediaType: ParsedMediaMetadata.MediaType) -> (hasAny: Bool, isComplete: Bool) {
        let analysis = existingMetadataAnalysis()
        switch mediaType {
        case .movie:
            return (analysis.hasName || analysis.hasYear, analysis.hasName && analysis.hasYear)
        case .tv:
            let hasAny = analysis.hasTVShow || analysis.hasName || analysis.hasSeason || analysis.hasEpisode
            let isComplete = analysis.hasTVShow && analysis.hasName && analysis.hasSeason && analysis.hasEpisode
            return (hasAny, isComplete)
        case .unknown:
            return (false, false)
        }
    }

    func hasAdditionalMappedMetadata(in onlineMetadata: MP42Metadata) -> Bool {
        let existingIdentifiers = existingMetadataAnalysis().populatedFieldIdentifiers
        let onlineIdentifiers = existingMetadataAnalysis(in: onlineMetadata).populatedFieldIdentifiers
        return !onlineIdentifiers.subtracting(existingIdentifiers).isEmpty
    }

    private func invalidateExistingMetadataAnalysis() {
        existingMetadataAnalysisLock.lock()
        cachedExistingMetadataAnalysis = nil
        existingMetadataAnalysisLock.unlock()
    }

    // MARK: Actions

    @objc dynamic var actions: [QueueActionProtocol] {
        get {
            return queue.sync { actionsInternal }
        }
    }

    var metadataPreferencesSnapshot: QueueMetadataPreferencesSnapshot? {
        queue.sync { settingsInternal.metadata }
    }

    func configureMetadataPreferencesSnapshotIfAbsent(_ snapshot: QueueMetadataPreferencesSnapshot) {
        queue.sync {
            if settingsInternal.metadata == nil {
                settingsInternal.metadata = snapshot
            }
        }
    }

    func setMetadataPreferencesSnapshot(_ snapshot: QueueMetadataPreferencesSnapshot?) {
        queue.sync { settingsInternal.metadata = snapshot }
    }

    var hasMetadataPreferencesOverride: Bool {
        queue.sync { settingsInternal.metadataIsOverridden }
    }

    func setMetadataPreferencesOverridden(_ overridden: Bool) {
        queue.sync { settingsInternal.metadataIsOverridden = overridden }
    }

    var audioPreferencesSnapshot: QueueAudioPreferencesSnapshot? {
        queue.sync { settingsInternal.audio }
    }

    func configureAudioPreferencesSnapshotIfAbsent(_ snapshot: QueueAudioPreferencesSnapshot) {
        queue.sync {
            if settingsInternal.audio == nil {
                settingsInternal.audio = snapshot
            }
        }
    }

    func setAudioPreferencesSnapshot(_ snapshot: QueueAudioPreferencesSnapshot?) {
        queue.sync { settingsInternal.audio = snapshot }
    }

    var hasAudioPreferencesOverride: Bool {
        queue.sync { settingsInternal.audioIsOverridden }
    }

    func setAudioPreferencesOverridden(_ overridden: Bool) {
        queue.sync { settingsInternal.audioIsOverridden = overridden }
    }

    var hasSubtitlePreferencesOverride: Bool {
        queue.sync { settingsInternal.subtitlesAreOverridden }
    }

    func setSubtitlePreferencesOverridden(_ overridden: Bool) {
        queue.sync { settingsInternal.subtitlesAreOverridden = overridden }
    }

    func addAction(_ action: QueueActionProtocol) {
        willChangeValue(for: \.actions)
        queue.sync { actionsInternal.append(action) }
        didChangeValue(for: \.actions)
    }

    var set4KHDVideoMetadataForQueue: Bool {
        queue.sync { settingsInternal.set4KHDMetadata }
    }

    var has4KHDVideoMetadataOverride: Bool {
        queue.sync { settingsInternal.set4KHDMetadataIsOverridden }
    }

    func set4KHDVideoMetadataForQueue(_ enabled: Bool) {
        queue.sync {
            settingsInternal.set4KHDMetadata = enabled
            settingsInternal.set4KHDMetadataIsOverridden = true
            attributes["MooverQueueItemSet4KHDVideoMetadata"] = enabled
        }
    }

    func reset4KHDVideoMetadataToAppDefault() {
        queue.sync {
            settingsInternal.set4KHDMetadata = Prefs.set4KHDVideoMetadata
            settingsInternal.set4KHDMetadataIsOverridden = false
            attributes["MooverQueueItemSet4KHDVideoMetadata"] = Prefs.set4KHDVideoMetadata
        }
    }

    var forceHvc1ForQueue: Bool { Prefs.forceHvc1 }

    var hasForceHvc1Override: Bool {
        queue.sync { settingsInternal.forceHvc1IsOverridden }
    }

    func setForceHvc1ForQueue(_ enabled: Bool) {
        queue.sync {
            settingsInternal.forceHvc1 = enabled
            settingsInternal.forceHvc1IsOverridden = true
            attributes[MP42ForceHvc1] = enabled
        }
        videoFormatAnalysisLock.lock()
        cachedVideoFormatAnalysis = nil
        videoFormatAnalysisLock.unlock()
    }

    func resetForceHvc1ToAppDefault() {
        queue.sync {
            settingsInternal.forceHvc1 = Prefs.forceHvc1
            settingsInternal.forceHvc1IsOverridden = false
            attributes[MP42ForceHvc1] = Prefs.forceHvc1
        }
        videoFormatAnalysisLock.lock()
        cachedVideoFormatAnalysis = nil
        videoFormatAnalysisLock.unlock()
    }

    var hasOutputFilenameActionOverride: Bool {
        queue.sync { settingsInternal.outputFilenameActionIsOverridden }
    }

    func markOutputFilenameActionOverridden() {
        queue.sync { settingsInternal.outputFilenameActionIsOverridden = true }
    }

    var hasManualOutputFilename: Bool {
        get {
            queue.sync {
                if let value = attributes["MooverManualOutputFilename"] as? Bool { return value }
                // Older queue archives used these flags for manually entered names.
                return settingsInternal.outputFilenameActionIsOverridden && settingsInternal.outputPathIsOverridden
                    && destURLInternal.deletingPathExtension().lastPathComponent != fileURL.deletingPathExtension().lastPathComponent
                    && !actionsInternal.contains { $0 is QueueSetOutputFilenameAction }
            }
        }
        set { queue.sync { attributes["MooverManualOutputFilename"] = newValue } }
    }

    var outputFilenameEnabled: Bool {
        hasManualOutputFilename || actions.contains { $0 is QueueSetOutputFilenameAction }
    }

    func setManualOutputFilename(_ name: String) throws {
        let filename = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard status == .ready, !filename.isEmpty, filename != ".", filename != "..",
              !filename.contains("/"), !filename.contains(":") else {
            throw NSError(domain: "org.moover.Queue", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Enter a valid output filename."])
        }
        let ext = destURL.pathExtension
        let typedURL = URL(fileURLWithPath: filename)
        let fullName = typedURL.pathExtension.isEmpty && !ext.isEmpty ? filename + "." + ext : filename
        guard URL(fileURLWithPath: fullName).pathExtension.lowercased() == ext.lowercased() else {
            throw NSError(domain: "org.moover.Queue", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "The filename extension must match the selected output format."])
        }
        let previousURL = destURL
        let removed = actions.enumerated().filter { $0.element is QueueSetOutputFilenameAction }
        for entry in removed.reversed() { removeAction(at: entry.offset) }
        destURL = previousURL.deletingLastPathComponent().appendingPathComponent(fullName)
        markOutputPathOverridden()
        markOutputFilenameActionOverridden()
        hasManualOutputFilename = true
        _ = retryAfterOutputSettingsChangeIfNeeded()
    }

    func setOutputDirectory(_ directory: URL) {
        guard status == .ready else { return }
        destURL = directory.appendingPathComponent(destURL.lastPathComponent)
        markOutputPathOverridden()
        _ = retryAfterOutputSettingsChangeIfNeeded()
    }

    func applyOutputOption(_ option: QueueOutputOption) {
        guard status == .ready else { return }
        var updated = actions
        switch option {
        case .rename(let enabled):
            if enabled {
                if !outputFilenameEnabled { updated.append(QueueSetOutputFilenameAction()) }
            } else {
                updated.removeAll { $0 is QueueSetOutputFilenameAction }
                hasManualOutputFilename = false
                let name = fileURL.deletingPathExtension().lastPathComponent
                let ext = destURL.pathExtension
                destURL = destURL.deletingLastPathComponent().appendingPathComponent(name).appendingPathExtension(ext)
            }
            markOutputFilenameActionOverridden()
        case .format(let format):
            guard ["mp4", "m4v"].contains(format.lowercased()) else { return }
            destURL = destURL.deletingPathExtension().appendingPathExtension(format.lowercased())
            markOutputPathOverridden()
        case .optimize(let enabled):
            if enabled {
                if !updated.contains(where: { $0 is QueueOptimizeAction }) {
                    let index = updated.firstIndex { $0 is QueueSendToiTunesAction } ?? updated.endIndex
                    updated.insert(QueueOptimizeAction(), at: index)
                }
            } else { updated.removeAll { $0 is QueueOptimizeAction } }
        case .sendToAppleTV(let enabled):
            if enabled {
                if !updated.contains(where: { $0 is QueueSendToiTunesAction }) {
                    updated.append(QueueSendToiTunesAction())
                }
            } else { updated.removeAll { $0 is QueueSendToiTunesAction } }
        }
        let existing = actions
        if updated.count != existing.count || !zip(updated, existing).allSatisfy({ $0.0 === $0.1 }) {
            replaceActions(updated)
        }
        _ = retryAfterOutputSettingsChangeIfNeeded()
    }

    var hasOutputPathOverride: Bool {
        queue.sync { settingsInternal.outputPathIsOverridden }
    }

    func markOutputPathOverridden() {
        setOutputPathOverridden(true)
    }

    func setOutputPathOverridden(_ overridden: Bool) {
        queue.sync { settingsInternal.outputPathIsOverridden = overridden }
    }

    func replaceActions(_ actions: [QueueActionProtocol]) {
        willChangeValue(for: \.actions)
        queue.sync {
            actionsInternal = actions
            completedPreActionIDs.formIntersection(Set(actions.map(ObjectIdentifier.init)))
        }
        didChangeValue(for: \.actions)
    }

    /// Updates the output path and filename action for queued items when the
    /// queue's output settings change. A destination conflict is retryable when
    /// one of those settings changes.
    @discardableResult
    func updateOutputSettings(destination: URL, setOutputFilename: Bool) -> Bool {
        let previousDestination = destURL
        let desiredDestination = hasOutputPathOverride ? previousDestination : destination
        let hadFilenameAction = actions.contains { $0 is QueueSetOutputFilenameAction }
        let desiredFilenameAction = hasOutputFilenameActionOverride ? hadFilenameAction : setOutputFilename
        let changed = previousDestination.standardizedFileURL != desiredDestination.standardizedFileURL
            || hadFilenameAction != desiredFilenameAction

        if previousDestination.standardizedFileURL != desiredDestination.standardizedFileURL {
            destURL = desiredDestination
            // A retained model may have already calculated its old output path.
            queue.sync {
                for action in actionsInternal where action is QueueSetOutputFilenameAction {
                    completedPreActionIDs.remove(ObjectIdentifier(action))
                }
            }
        }

        if desiredFilenameAction && !hadFilenameAction {
            addAction(QueueSetOutputFilenameAction())
        } else if !desiredFilenameAction && hadFilenameAction {
            for index in actions.indices.reversed() where actions[index] is QueueSetOutputFilenameAction {
                removeAction(at: index)
            }
        }

        return retryAfterOutputSettingsChangeIfNeeded() || changed
    }

    func recordFailure(_ error: Error) {
        let nsError = error as NSError
        let reason: FailureReason
        if let processError = error as? ProcessError {
            switch processError {
            case .fileExists:
                reason = .outputPathConflict
            case .overwriteDeclined:
                reason = .outputPathConflict
            case .fileNotFound:
                reason = .sourceUnavailable
            case .outOfDiskSpace:
                reason = .insufficientSpace
            case .optimizationFailure, .processingDeclined:
                reason = .other
            }
        } else if (nsError.domain == "MP42Error" && nsError.code == 100
                    && nsError.localizedRecoverySuggestion?.localizedCaseInsensitiveContains("overwrite the source movie") == true) {
            // MP42 uses code 100 for several invalid destination cases. Only
            // classify its explicit source-overwrite error as a path conflict.
            reason = .outputPathConflict
        } else if nsError.domain == NSCocoaErrorDomain && nsError.code == NSFileWriteFileExistsError {
            reason = .outputPathConflict
        } else {
            reason = .other
        }

        let fingerprint = outputFilenameSettingsFingerprint
        queue.sync {
            statusInternal = .failed
            failureReasonInternal = reason
            failureOutputFingerprint = fingerprint
        }
    }

    /// Retries only destination conflicts, and only after their output naming
    /// inputs have changed. Other failures remain failed until explicitly reset.
    @discardableResult
    func retryAfterOutputSettingsChangeIfNeeded() -> Bool {
        let currentFingerprint = outputFilenameSettingsFingerprint
        return queue.sync {
            guard statusInternal == .failed,
                  failureReasonInternal == .outputPathConflict,
                  failureOutputFingerprint != currentFingerprint else { return false }
            statusInternal = .ready
            failureReasonInternal = nil
            failureOutputFingerprint = nil
            return true
        }
    }

    private func retryAfterMetadataChangeIfNeeded() {
        let currentFingerprint = outputFilenameSettingsFingerprint
        queue.sync {
            guard statusInternal == .failed,
                  failureReasonInternal == .outputPathConflict,
                  failureOutputFingerprint != currentFingerprint else { return }
            statusInternal = .ready
            failureReasonInternal = nil
            failureOutputFingerprint = nil
        }
    }

    private var outputFilenameSettingsFingerprint: String {
        let destinationPath = destURL.standardizedFileURL.path
        let hasFilenameAction = actions.contains { $0 is QueueSetOutputFilenameAction }
        let encoder = JSONEncoder()
        let movieFormat = (try? encoder.encode(MetadataPrefs.movieFormatTokens))?.base64EncodedString() ?? ""
        let tvFormat = (try? encoder.encode(MetadataPrefs.tvShowFormatTokens))?.base64EncodedString() ?? ""
        let formattedName = hasFilenameAction ? (mp4File?.formattedFileName() ?? "") : ""
        return [destinationPath, String(hasFilenameAction), movieFormat, tvFormat, formattedName].joined(separator: "|")
    }

    func removeAction(at index: Int) {
        willChangeValue(for: \.actions)
        queue.sync {
            let removed = actionsInternal.remove(at: index)
            if !actionsInternal.contains(where: { $0 === removed }) {
                completedPreActionIDs.remove(ObjectIdentifier(removed))
            }
        }
        didChangeValue(for: \.actions)
    }

    /// Capture the prepared item before handing its mutable model to an editor.
    /// Archiving the item also preserves the subtitle working state associated
    /// with its file, which is not part of MP42File's own archive.
    func editorWorkingFileSnapshot() throws -> Data {
        guard let original = mp4File else { throw CocoaError(.coderInvalidValue) }
        // MP42's sandbox encoder can clear a cached source bookmark. As in the
        // protected media save path, retry once and verify the decoded copy.
        for _ in 0..<2 {
            let data = try NSKeyedArchiver.archivedData(withRootObject: self, requiringSecureCoding: true)
            if let restored = try NSKeyedUnarchiver.unarchivedObject(ofClass: QueueItem.self, from: data),
               let file = restored.mp4File,
               !original.hasFileRepresentation || file.url != nil {
                return data
            }
        }
        throw CocoaError(.fileReadUnknown)
    }

    func restoreEditorWorkingFile(from snapshot: Data) throws {
        guard let restored = try NSKeyedUnarchiver.unarchivedObject(ofClass: QueueItem.self, from: snapshot),
              let file = restored.mp4File else {
            throw CocoaError(.coderReadCorrupt)
        }
        let wasReleaseMetadataSeeded = restored.releaseMetadataFile === file
        mp4File = file
        releaseMetadataFile = wasReleaseMetadataSeeded ? file : nil
        invalidateExistingMetadataAnalysis()
    }

    func chapterTrackForEditing() -> MP42ChapterTrack? {
        guard let file = mp4File else { return nil }
        return file.chapters ?? MP42ChapterTrack()
    }

    func attachChapterTrackIfNeeded(_ track: MP42ChapterTrack) {
        guard !track.chapters.isEmpty, let file = mp4File,
              !file.tracks.contains(where: { $0 === track }) else { return }
        file.addTrack(track)
    }

    // MARK: Item processing

    enum ProcessError: Error {
        case fileExists
        case fileNotFound
        case outOfDiskSpace
        case optimizationFailure
        case overwriteDeclined
        case processingDeclined
    }

    private func checkDiskSpace(at url: URL) -> Int {
        var directoryURL = url
        directoryURL.removeCachedResourceValue(forKey: .volumeAvailableCapacityKey)
        let value = try? directoryURL.resourceValues(forKeys: [.volumeAvailableCapacityKey])
        if let availableCapacity = value?.volumeAvailableCapacity {
            return availableCapacity
        } else {
            return 0
        }
    }

    private func configureAudio(track: MP42AudioTrack, mp4: MP42File) {
        AudioFormatPolicy.configure(track: track, in: mp4, settings: audioPreferencesSnapshot ?? .current)
    }

    private func configureSubtitles(track: MP42SubtitleTrack, mp4: MP42File) {
        SubtitleFormatPolicy.configure(track: track, convertVobSub: subtitleSavePolicy?.useVobSub ?? Prefs.subtitleConvertBitmap)
    }

    private func makeMP42File(from importer: MP42FileImporter) -> MP42File {
        let mp4 = MP42File()
        let activeTracks = importer.tracks.filter { isTrackMuxable($0.format) || trackNeedConversion($0.format) }

        mp4.metadata.merge(importer.metadata, overwrite: true)
        stageImportedTracks(activeTracks, into: mp4)
        return mp4
    }

    func stageImportedTracks(_ activeTracks: [MP42Track], into mp4: MP42File) {
        // Adding a track can clear a fallback whose target has not been added yet.
        // Keep the imported links until every audio track has been staged.
        let importedFallbacks = activeTracks.compactMap { track -> (MP42AudioTrack, MP42Track)? in
            guard let audio = track as? MP42AudioTrack, let fallback = audio.fallbackTrack,
                  isTrackMuxable(audio.format),
                  activeTracks.contains(where: { $0 === fallback }) else { return nil }
            return (audio, fallback)
        }
        for track in activeTracks where !(track is MP42SubtitleTrack) {
            if let audio = track as? MP42AudioTrack { configureAudio(track: audio, mp4: mp4) }
            mp4.addTrack(track)
        }
        for (audio, fallback) in importedFallbacks where mp4.tracks.contains(where: { $0 === fallback }) {
            audio.fallbackTrack = fallback
        }
        SubtitleFormatPolicy.addSourceTracks(
            activeTracks.compactMap { $0 as? MP42SubtitleTrack },
            to: mp4,
            convertVobSub: subtitleSavePolicy?.useVobSub ?? Prefs.subtitleConvertBitmap
        )
    }

    func prepare(runActions: Bool = true) throws {

        defer {
            localizedWorkingDescription = nil
            delegate?.updateProgress(0)
        }

        if FileManager.default.fileExists(atPath: fileURL.path) == false {
            throw ProcessError.fileNotFound
        }

        #if SB_SANDBOX
        let fileToken = MP42SecurityAccessToken(object: fileURL as NSURL)
        #endif

        if mp4File == nil {
            // Opening an item for editing may run pre-actions for preview. If the
            // editor later discards that MP42File, the next prepare must run them
            // again against the newly loaded file.
            queue.sync { completedPreActionIDs.removeAll() }

            let value = try? fileURL.resourceValues(forKeys: [URLResourceKey.typeIdentifierKey])

            if ContainerFormatPolicy.opensAsMP42Representation(typeIdentifier: value?.typeIdentifier) {
                if let existingFile = try? MP42File(url: fileURL) {
                    mp4File = existingFile
                    let bitmaps = existingFile.tracks.compactMap { $0 as? MP42SubtitleTrack }
                        .filter { $0.format == kMP42SubtitleCodecType_VobSub }
                    SubtitleFormatPolicy.addSourceTracks(
                        bitmaps,
                        to: existingFile,
                        sourcesAlreadyAdded: true,
                        convertVobSub: subtitleSavePolicy?.useVobSub ?? Prefs.subtitleConvertBitmap
                    )
                } else {
                    // MP42's atom parser rejects some playable MP4s. The importer
                    // factory falls through to its AVFoundation reader in that case.
                    let importer = try MP42FileImporter(url: fileURL)
                    mp4File = makeMP42File(from: importer)
                }
            } else {
                let importer = try MP42FileImporter(url: fileURL)
                mp4File = makeMP42File(from: importer)
            }
        }

        // Older queue archives lost the target format of audio conversion settings.
        // Opus tracks are always converted to AAC by the queue's audio policy.
        for track in mp4File?.tracks.compactMap({ $0 as? MP42AudioTrack }) ?? [] {
            if track.format == kMP42AudioCodecType_Opus,
               let settings = track.conversionSettings as? MP42AudioConversionSettings,
               settings.format == 0 {
                track.conversionSettings = MP42AudioConversionSettings(
                    format: kMP42AudioCodecType_MPEG4AAC,
                    bitRate: settings.bitRate,
                    mixDown: settings.mixDown,
                    drc: settings.drc
                )
            }
        }

        // Capture before Clear Metadata can remove the original identity.
        cacheSubtitleFileHash(metadata: mp4File?.metadata)
        var shouldSeedReleaseMetadata = mp4File !== releaseMetadataFile
        if runActions {
            let preActions = actions.filter { $0.type == .pre }
            let orderedPreActions = preActions.filter { !($0 is QueueSetOutputFilenameAction) }
                + preActions.filter { $0 is QueueSetOutputFilenameAction }

            for action in orderedPreActions {
                let actionID = ObjectIdentifier(action)
                let hasAlreadyRun = queue.sync { completedPreActionIDs.contains(actionID) }
                // The destination name depends on editable metadata. Recalculate
                // it from the current model; other actions mutate the model once.
                guard !hasAlreadyRun || action is QueueSetOutputFilenameAction else { continue }

                localizedWorkingDescription = action.localizedDescription
                delegate?.updateProgress(0)
                _ = action.runAction(self)
                if action is QueueClearExistingMetadataAction { shouldSeedReleaseMetadata = true }
                _ = queue.sync { completedPreActionIDs.insert(actionID) }
            }
        }
        if shouldSeedReleaseMetadata, let file = mp4File {
            stageOriginalFileIdentity()
            MooverReleaseMetadata.apply(to: file.metadata, sourceURL: fileURL, addOriginalFilename: (metadataPreferencesSnapshot ?? .current).addOriginalFilename)
            releaseMetadataFile = file
        }
        stageOriginalFileIdentity()
        discardRedundantSubtitleDownloads()
        try mp4File?.applyQueueSubtitles(pendingSubtitles, policy: subtitleSavePolicy)
    }

    private func saveDebugMetadataSummary(_ metadata: MP42Metadata) -> String {
        let fields: [(String, String)] = [
            ("Name / episode title", MP42MetadataKeyName),
            ("TV show", MP42MetadataKeyTVShow),
            ("Release date / year", MP42MetadataKeyReleaseDate),
            ("Season", MP42MetadataKeyTVSeason),
            ("Episode", MP42MetadataKeyTVEpisodeNumber),
            ("Media kind", MP42MetadataKeyMediaKind)
        ]

        return fields.map { label, identifier in
            let values = metadata.metadataItemsFiltered(byIdentifier: identifier).map {
                $0.stringValue ?? $0.numberValue?.stringValue ?? "<non-scalar value>"
            }
            return "  " + label + ": " + (values.isEmpty ? "<missing>" : values.joined(separator: ", "))
        }.joined(separator: "\n")
    }

    private func saveDebugParserSummary() -> String {
        guard !parsedMetadataResults.isEmpty else { return "  <no parser candidates>" }
        return parsedMetadataResults.enumerated().map { index, result in
            "  [" + String(index) + "] source=" + String(describing: result.collector) + ", type=" + result.mediaType.rawValue + ", title=" + (result.title ?? "<nil>") + ", year=" + (result.year.map { String($0) } ?? "<nil>") + ", season=" + (result.season.map { String($0) } ?? "<nil>") + ", episode=" + (result.episode.map { String($0) } ?? "<nil>") + ", confidence=" + result.confidence.rawValue
        }.joined(separator: "\n")
    }

    private func retryConfiguration() -> NSDictionary? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let snapshot = queue.sync { (settingsInternal, actionsInternal, attributes, pendingSubtitlesInternal) }
        guard let settings = try? encoder.encode(snapshot.0),
              let subtitles = try? encoder.encode(snapshot.3),
              let actionData = try? NSKeyedArchiver.archivedData(
                withRootObject: snapshot.1, requiringSecureCoding: true)
        else { return nil }
        return ["actions": actionData, "attributes": snapshot.2,
                "settings": settings, "subtitles": subtitles, "forceHvc1": Prefs.forceHvc1]
    }

    private func retryFileAttributes(at url: URL) -> NSDictionary? {
        guard let values = try? FileManager.default.attributesOfItem(atPath: url.path),
              values[.type] as? FileAttributeType == .typeRegular,
              let volume = values[.systemNumber], let number = values[.systemFileNumber],
              let size = values[.size], let modified = values[.modificationDate] else { return nil }
        return ["volume": volume, "number": number, "size": size, "modified": modified]
    }

    private func runPostSaveActions(execute: ((QueueActionProtocol, QueueItem) -> Bool)? = nil) throws {
        let postActions = actions.filter { $0.type == .post }
        for (index, action) in postActions.enumerated() {
            guard !cancelled else { return }
            localizedWorkingDescription = action.localizedDescription
            delegate?.updateProgress(0)
            let result = execute?(action, self) ?? action.runAction(self)
            if action is QueueSendToiTunesAction {
                tvHandoffAttempted = true
                tvHandoffFailed = tvHandoffFailed || !result
            }
            if !result, action is QueueOptimizeAction {
                if index == 0, let attributes = retryFileAttributes(at: destURL),
                   let configuration = retryConfiguration() {
                    optimizationRetry = (destURL, attributes, configuration)
                }
                throw ProcessError.optimizationFailure
            }
        }
        optimizationRetry = nil
        localizedWorkingDescription = nil
    }

    var unattendedProcessing = false
    private(set) var tvHandoffAttempted = false
    private(set) var tvHandoffFailed = false

    func process(confirmHomeVideo: ((URL) -> Bool)? = nil, confirmMetadata: ((URL, String) -> Bool)? = nil, confirmOverwrite: @escaping (URL, URL) -> Bool, executePostAction: ((QueueActionProtocol, QueueItem) -> Bool)? = nil) throws {

        tvHandoffAttempted = false
        tvHandoffFailed = false
        if let retry = optimizationRetry {
            #if SB_SANDBOX
            let destToken = MP42SecurityAccessToken(object: retry.url as NSURL)
            #endif
            if mp4File == nil, retry.url == destURL,
               retry.fileAttributes == retryFileAttributes(at: retry.url),
               retry.configuration == retryConfiguration(),
               let savedFile = try? MP42File(url: retry.url) {
                mp4File = savedFile
                savedFile.progressHandler = { [weak self] in self?.delegate?.updateProgress($0) }
                defer { savedFile.progressHandler = nil; mp4File = nil }
                try runPostSaveActions(execute: executePostAction)
                return
            }
            optimizationRetry = nil
        }
        guard let filePathURL = (fileURL as NSURL?)?.filePathURL else {
            throw ProcessError.fileNotFound
        }

        var didWriteMedia = false
        defer {
            mp4File?.progressHandler = nil
            if didWriteMedia {
                mp4File = nil
                queue.sync { completedPreActionIDs.removeAll() }
                invalidateExistingMetadataAnalysis()
            }
        }

        // Always prepare for processing. The metadata editor can load the file
        // with runActions disabled, so checking only whether mp4File is nil can
        // skip actions such as choosing the output filename.
        try prepare()

        guard let mp4 = mp4File else { throw CocoaError(.fileReadUnknown) }

        let kind = mp4.metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyMediaKind).first?.numberValue?.intValue
        let isHomeVideo = mp4.tracks.contains(where: { $0 is MP42VideoTrack }) && (kind == nil || kind == 0)
        remoteMetadataValidationLock.lock()
        let validation = remoteMetadataValidation
        remoteMetadataValidationLock.unlock()
        if let validation, validation.detailsReadiness == .blocked {
            var explanation = validation.detailsTooltip.replacingOccurrences(of: "Double click to edit.", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if isHomeVideo {
                explanation += "\n\nThis file will be saved as Home Video and, if enabled, sent to the TV app as Home Video."
            }
            guard confirmMetadata?(fileURL, explanation) == true else { throw ProcessError.processingDeclined }
        } else if isHomeVideo {
            guard confirmHomeVideo?(fileURL) == true else { throw ProcessError.processingDeclined }
        }
        if isHomeVideo {
            if kind == nil {
                mp4.metadata.addItem(MP42MetadataItem(identifier: MP42MetadataKeyMediaKind,
                    value: NSNumber(value: 0), dataType: .integer, extendedLanguageTag: nil))
            }
        }

        // Subtitle tracks are already part of the editor's working model.
        let selectedSubtitles = pendingSubtitles

        #if SB_SANDBOX
        // A pre-action may change destURL, so acquire access for the final path.
        let destToken = MP42SecurityAccessToken(object: destURL as NSURL)
        #endif

        #if SB_SANDBOX
        let mp4Token = MP42SecurityAccessToken(object: mp4)
        #endif

        mp4.progressHandler = { [weak self] in self?.delegate?.updateProgress($0) }

        // Check if there is enough space on the destination disk
        if filePathURL != destURL {
            let availableCapacity = checkDiskSpace(at: destURL.deletingLastPathComponent())
            if mp4.dataSize > availableCapacity {
                throw ProcessError.outOfDiskSpace
            }
        }

        if cancelled == false {
            let queueValues = "type=" + String(describing: format)
                + ", title=" + (mediaName.isEmpty ? "<empty>" : mediaName)
                + ", year=" + (yearNumber.map { String($0) } ?? "<nil>")
                + ", season=" + (seasonNumber.map { String($0) } ?? "<nil>")
                + ", episode=" + (episodeNumber.map { String($0) } ?? "<nil>")
            print("[Moover Save Debug]\nSource: " + filePathURL.path
                + "\nDestination: " + destURL.path
                + "\nQueue values: " + queueValues
                + "\nParser candidates:\n" + saveDebugParserSummary()
                + "\nMetadata being written:\n" + saveDebugMetadataSummary(mp4.metadata))

            let sourceURL = filePathURL.standardizedFileURL
            let destinationURL = destURL.standardizedFileURL
            var saveOptions = attributes
            VideoFormatPolicy.applySaveOption(to: &saveOptions, forceHvc1: Prefs.forceHvc1)
            mp4File = try ProtectedMediaSave.save(mp4, to: destURL, options: saveOptions,
                isCancelled: { self.cancelled }, confirmOverwrite: {
                    ProtectedMediaSave.sameFile(sourceURL, destinationURL) || confirmOverwrite(sourceURL, destinationURL)
                })
            didWriteMedia = true
            mp4File?.progressHandler = mp4.progressHandler
            if ProtectedMediaSave.sameFile(sourceURL, destinationURL) {
                // The source now contains these tracks; do not add or clear them again on retry.
                let savedIDs = Set(selectedSubtitles.map(\.id))
                queue.sync {
                    pendingSubtitlesInternal.removeAll { savedIDs.contains($0.id) }
                    existingSubtitleLanguagesInternal = mp4.tracks.compactMap { track in
                        guard track is MP42SubtitleTrack else { return nil }
                        return SubtitleSavePolicy.normalized(track.language)
                    }
                }
            }
            print("[Moover Save Debug] Write completed: " + destURL.path)
        }

        if cancelled == false {
            try runPostSaveActions(execute: executePostAction)
        }
    }

    func cancel() {
        queue.sync {
            self.cancelled = true
            mp4File?.cancel()
        }
    }

    // MARK: AppleScript

    @objc func name() -> String {
        return destURL.lastPathComponent
    }

    @objc func sourcePath() -> String {
        return fileURL.path
    }

    @objc func destinationPath() -> String {
        return destURL.path
    }

    override var objectSpecifier: NSScriptObjectSpecifier? {
        get {
            guard let appDescription = NSApp.classDescription as? NSScriptClassDescription else { return nil }
            return NSUniqueIDSpecifier(containerClassDescription: appDescription, containerSpecifier: nil, key: "queueItems", uniqueID: uniqueID)
        }
    }

    // MARK: Secure coding

    static var supportsSecureCoding: Bool { return true }

    func encode(with aCoder: NSCoder) {
        aCoder.encode(5, forKey: "SBQueueItemTagEncodeVersion")
        aCoder.encode(originalSubtitleHashValues, forKey: "MooverOriginalSubtitleHashValues")
        aCoder.encode(cachedOriginalSubtitleFilename, forKey: "MooverOriginalSubtitleFilename")
        aCoder.encode(originalSubtitleFilenameValues, forKey: "MooverOriginalSubtitleFilenameValues")
        aCoder.encode(cachedSubtitleFileHash, forKey: "MooverCachedSubtitleHash")
        aCoder.encode(subtitleFileHashCalculationCompleted, forKey: "MooverSubtitleHashCompleted")
        aCoder.encode(mp4File != nil && mp4File === releaseMetadataFile, forKey: "MooverReleaseMetadataSeeded")

        if let data = try? JSONEncoder().encode(pendingSubtitles) {
            aCoder.encode(data, forKey: "MooverPendingSubtitles")
        }
        if let policy = subtitleSavePolicy, let data = try? JSONEncoder().encode(policy) {
            aCoder.encode(data, forKey: "MooverSubtitleSavePolicy")
        }
        if let data = try? JSONEncoder().encode(queue.sync(execute: { settingsInternal })) {
            aCoder.encode(data, forKey: "MooverQueueItemSettings")
        }
        // Keep the legacy snapshot keys readable by older queue archives.
        if let snapshot = metadataPreferencesSnapshot,
           let data = try? JSONEncoder().encode(snapshot) {
            aCoder.encode(data, forKey: "MooverQueueMetadataPreferences")
        }
        if let snapshot = audioPreferencesSnapshot,
           let data = try? JSONEncoder().encode(snapshot) {
            aCoder.encode(data, forKey: "MooverQueueAudioPreferences")
        }
        aCoder.encode(uniqueID, forKey: "SBQueueItemID")
        aCoder.encode(mp4File, forKey: "SBQueueItemMp4File")
        aCoder.encode(mp4File?.queueSubtitleWorkingState, forKey: "MooverSubtitleWorkingState")

        #if SB_SANDBOX

        if let bookmark = fileURLBookmark {
            aCoder.encode(bookmark, forKey: "SBQueueItemFileURLBookmark")
        } else {
            do {
                let bookmark = try fileURL.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
                aCoder.encode(bookmark, forKey: "SBQueueItemFileURLBookmark")
            } catch {
                print(error)
            }
        }

        if let bookmark = destURLInternalBookmark {
            aCoder.encode(bookmark, forKey: "SBQueueItemDestURLBookmark")
        } else if let bookmark = try? MP42SecurityAccessToken.bookmark(from: destURLInternal) {
            aCoder.encode(bookmark, forKey: "SBQueueItemDestURLBookmark")
        }


        #endif
        aCoder.encode(fileURL, forKey: "SBQueueItemFileURL")
        aCoder.encode(destURL, forKey: "SBQueueItemDestURL")
        aCoder.encode(attributes, forKey: "SBQueueItemAttributes")
        // Store positions alongside the same action snapshot; object identities do
        // not survive decoding. Legacy archives simply have no completion record.
        let actionState = queue.sync {
            (actionsInternal, actionsInternal.indices.filter {
                completedPreActionIDs.contains(ObjectIdentifier(actionsInternal[$0]))
            })
        }
        aCoder.encode(actionState.0, forKey: "SBQueueItemActions")
        if mp4File != nil, let data = try? JSONEncoder().encode(actionState.1) {
            aCoder.encode(data, forKey: "MooverCompletedPreActionIndexes")
        }

        aCoder.encode(statusInternal.rawValue, forKey: "SBQueueItemStatus")
    }

    required init?(coder aDecoder: NSCoder) {
        cancelled = false
        queue = DispatchQueue(label: "org.moover.itemQueue")
        if aDecoder.containsValue(forKey: "MooverPendingSubtitles"),
           let data = aDecoder.decodeObject(of: NSData.self, forKey: "MooverPendingSubtitles") as Data? {
            pendingSubtitlesInternal = (try? JSONDecoder().decode([PendingQueueSubtitle].self, from: data)) ?? []
        } else if aDecoder.containsValue(forKey: "MooverPendingSubtitle"),
           let data = aDecoder.decodeObject(of: NSData.self, forKey: "MooverPendingSubtitle") as Data? {
            pendingSubtitlesInternal = (try? JSONDecoder().decode(PendingQueueSubtitle.self, from: data)).map { [$0] } ?? []
        }

        var didDecodeQueueItemSettings = false
        if aDecoder.containsValue(forKey: "MooverQueueItemSettings"),
           let data = aDecoder.decodeObject(of: NSData.self, forKey: "MooverQueueItemSettings"),
           let decodedSettings = try? JSONDecoder().decode(QueueItemSettings.self, from: data as Data) {
            settingsInternal = decodedSettings
            didDecodeQueueItemSettings = true
        }
        if settingsInternal.subtitles == nil,
           aDecoder.containsValue(forKey: "MooverSubtitleSavePolicy"),
           let data = aDecoder.decodeObject(of: NSData.self, forKey: "MooverSubtitleSavePolicy") as Data? {
            settingsInternal.subtitles = try? JSONDecoder().decode(SubtitleSavePolicy.self, from: data)
        }
        if settingsInternal.metadata == nil,
           aDecoder.containsValue(forKey: "MooverQueueMetadataPreferences"),
           let data = aDecoder.decodeObject(of: NSData.self, forKey: "MooverQueueMetadataPreferences") as Data? {
            settingsInternal.metadata = try? JSONDecoder().decode(QueueMetadataPreferencesSnapshot.self, from: data)
        }
        if settingsInternal.audio == nil,
           aDecoder.containsValue(forKey: "MooverQueueAudioPreferences"),
           let data = aDecoder.decodeObject(of: NSData.self, forKey: "MooverQueueAudioPreferences") as Data? {
            settingsInternal.audio = try? JSONDecoder().decode(QueueAudioPreferencesSnapshot.self, from: data)
        }
        if aDecoder.containsValue(forKey: "MooverOriginalSubtitleFilenameValues") {
            originalSubtitleFilenameValues = aDecoder.decodeObject(of: [NSArray.self, MP42FreeformValue.self], forKey: "MooverOriginalSubtitleFilenameValues") as? [MP42FreeformValue]
        }
        if aDecoder.containsValue(forKey: "MooverOriginalSubtitleFilename") {
            cachedOriginalSubtitleFilename = aDecoder.decodeObject(of: NSString.self, forKey: "MooverOriginalSubtitleFilename") as String?
        }
        if aDecoder.containsValue(forKey: "MooverOriginalSubtitleHashValues") {
            originalSubtitleHashValues = aDecoder.decodeObject(of: [NSArray.self, MP42FreeformValue.self], forKey: "MooverOriginalSubtitleHashValues") as? [MP42FreeformValue]
        }
        if aDecoder.containsValue(forKey: "MooverCachedSubtitleHash") {
            cachedSubtitleFileHash = aDecoder.decodeObject(of: NSString.self, forKey: "MooverCachedSubtitleHash") as String?
        }
        if aDecoder.containsValue(forKey: "MooverSubtitleHashCompleted") {
            subtitleFileHashCalculationCompleted = aDecoder.decodeBool(forKey: "MooverSubtitleHashCompleted")
        }
        statusInternal = QueueItem.Status(rawValue: Int(aDecoder.decodeInt32(forKey: "SBQueueItemStatus"))) ?? .failed
        mp4File = aDecoder.decodeObject(of: [MP42File.classForCoder()], forKey: "SBQueueItemMp4File") as? MP42File
        if aDecoder.containsValue(forKey: "MooverReleaseMetadataSeeded"), aDecoder.decodeBool(forKey: "MooverReleaseMetadataSeeded") {
            releaseMetadataFile = mp4File
        }
        if aDecoder.containsValue(forKey: "MooverSubtitleWorkingState") {
            mp4File?.queueSubtitleWorkingState = aDecoder.decodeObject(of: QueueSubtitleWorkingState.self, forKey: "MooverSubtitleWorkingState")
            sourceSubtitlesInternal = (mp4File?.queueSubtitleWorkingState?.localTracks ?? []).compactMap { track in
                guard let subtitle = track as? MP42SubtitleTrack else { return nil }
                return SubtitleSourceSummary(format: subtitle.format, language: subtitle.language, isLocal: true)
            }
            existingSubtitleLanguagesInternal = sourceSubtitlesInternal.map(\.language)
        }
        uniqueID = aDecoder.decodeObject(of: [NSString.classForCoder()], forKey: "SBQueueItemID") as? String ?? UUID().uuidString
        attributes = aDecoder.decodeObject(of: [NSDictionary.classForCoder(), NSString.classForCoder(), NSNumber.classForCoder()], forKey: "SBQueueItemAttributes") as? [String : Any] ?? [:]
        if !didDecodeQueueItemSettings {
            settingsInternal.metadataIsOverridden = attributes["MooverQueueItemMetadataPreferencesOverride"] as? Bool ?? false
            settingsInternal.audioIsOverridden = attributes["MooverQueueItemAudioPreferencesOverride"] as? Bool ?? false
            settingsInternal.subtitlesAreOverridden = attributes["MooverQueueItemSubtitlePreferencesOverride"] as? Bool ?? false
            settingsInternal.forceHvc1 = attributes[MP42ForceHvc1] as? Bool ?? Prefs.forceHvc1
            settingsInternal.forceHvc1IsOverridden = attributes[MP42ForceHvc1] != nil
            settingsInternal.set4KHDMetadata = attributes["MooverQueueItemSet4KHDVideoMetadata"] as? Bool ?? Prefs.set4KHDVideoMetadata
            settingsInternal.set4KHDMetadataIsOverridden = attributes["MooverQueueItemSet4KHDVideoMetadata"] != nil
            settingsInternal.outputPathIsOverridden = attributes["MooverQueueItemOutputPathOverride"] as? Bool ?? false
            settingsInternal.outputFilenameActionIsOverridden = attributes["MooverQueueItemOutputFilenameActionOverride"] as? Bool ?? false
        }

        #if SB_SANDBOX
        if var bookmark = aDecoder.decodeObject(of: [NSData.classForCoder()], forKey: "SBQueueItemFileURLBookmark") as? Data {
            do {
                var isStale: ObjCBool = false
                fileURL = try MP42SecurityAccessToken.url(fromBookmark: bookmark, bookmarkDataIsStale: &isStale)
                if isStale.boolValue == true {
                    bookmark = try MP42SecurityAccessToken.bookmark(from: fileURL)
                }
            } catch {
                return nil
            }
            fileURLBookmark = bookmark
        } else {
            return nil
        }

        if var bookmark = aDecoder.decodeObject(of: [NSData.classForCoder()], forKey: "SBQueueItemDestURLBookmark") as? Data {
            do {
                var isStale: ObjCBool = false
                destURLInternal = try MP42SecurityAccessToken.url(fromBookmark: bookmark, bookmarkDataIsStale: &isStale)
                if isStale.boolValue == true {
                    bookmark = try MP42SecurityAccessToken.bookmark(from: destURLInternal)
                }
            } catch {
                return nil
            }
            destURLInternalBookmark = bookmark
        } else {
            return nil
        }
        #else
        if let fileURL = aDecoder.decodeObject(of: [NSURL.classForCoder()], forKey: "SBQueueItemFileURL") as? URL,
           let destURLInternal = aDecoder.decodeObject(of: [NSURL.classForCoder()], forKey: "SBQueueItemDestURL") as? URL {
            self.fileURL = fileURL
            self.destURLInternal = destURLInternal
        } else {
            return nil
        }

        #endif

        let decodedActions = aDecoder.decodeObject(of: [NSArray.classForCoder(), QueueSetAction.classForCoder(),
                                                     QueueMetadataAction.classForCoder(), QueueSubtitlesAction.classForCoder(),
                                                     QueueSetLanguageAction.classForCoder(), QueueFixFallbacksAction.classForCoder(),
                                                     QueueClearTrackNameAction.classForCoder(), QueuePrettifyAudioTrackNameAction.classForCoder(),
                                                     QueueRenameChaptersAction.classForCoder(),
                                                     QueueOnlineChapterNamesAction.classForCoder(),
                                                     QueueDefaultChaptersAction.classForCoder(),
                                                     QueueOrganizeGroupsAction.classForCoder(), QueueColorSpaceAction.classForCoder(),
                                                     QueueSetOutputFilenameAction.classForCoder(), QueueClearExistingMetadataAction.classForCoder(),
                                                     QueueOptimizeAction.classForCoder(), QueueSendToiTunesAction.classForCoder(),
                                                     QueueChangeAudioLanguageAction.classForCoder(), QueueChangeSubtitleLanguageAction.classForCoder()], forKey: "SBQueueItemActions") as? [QueueActionProtocol] ?? []
        actionsInternal = decodedActions
        if mp4File != nil,
           aDecoder.containsValue(forKey: "MooverCompletedPreActionIndexes"),
           let data = aDecoder.decodeObject(of: NSData.self, forKey: "MooverCompletedPreActionIndexes") as Data?,
           let indexes = try? JSONDecoder().decode([Int].self, from: data) {
            completedPreActionIDs = Set(indexes.compactMap { index in
                guard decodedActions.indices.contains(index), decodedActions[index].type == .pre else { return nil }
                return ObjectIdentifier(decodedActions[index])
            })
        }
    }
}

extension QueueItem.ProcessError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .fileNotFound:
            return NSLocalizedString("File not found.", comment: "QueueItem Error")
        case .fileExists:
            return NSLocalizedString("A file already exists at the destination.", comment: "QueueItem Error")
        case .outOfDiskSpace:
            return NSLocalizedString("Not enough disk space.", comment: "QueueItem Error")
        case .optimizationFailure:
            return NSLocalizedString("The file couldn't be optimized.", comment: "QueueItem Error")
        case .processingDeclined:
            return "Skipped processing this file."
        case .overwriteDeclined:
            return NSLocalizedString("The existing destination file was not overwritten.", comment: "QueueItem Error")
        }
    }

    var recoverySuggestion: String? {
        switch self {
        case .fileNotFound:
            return NSLocalizedString("The source file couldn't be found.", comment: "My error")
        case .fileExists:
            return NSLocalizedString("Try to use another name for the destination file.", comment: "QueueItem Error")
        case .outOfDiskSpace:
            return NSLocalizedString("Please free some space on the destination disk.", comment: "QueueItem Error")
        case .optimizationFailure:
            return NSLocalizedString("The output file was written, but optimization failed. Retrying can reuse it if the file and queue settings have not changed.", comment: "QueueItem Error")
        case .processingDeclined:
            return "Review the metadata, or retry and confirm processing."
        case .overwriteDeclined:
            return NSLocalizedString("Choose a different destination or retry the item to overwrite it.", comment: "QueueItem Error")
        }
    }
}

/// Snapshot with the queue item, so later preference changes cannot alter a queued save.
struct SubtitleSavePolicy: Codable, Equatable {
    var mainLanguage: String
    var languages: [String]
    var removeAll: Bool
    var removeUnselected: Bool
    var searchLocalFiles: Bool = true
    var useVobSub: Bool = true
    var keepVobSub: Bool = true
    var removeAllVobSub: Bool = false
    var keepOverrides: [String: Bool] = [:]

    private enum CodingKeys: String, CodingKey {
        case mainLanguage, languages, removeAll, removeUnselected, searchLocalFiles, useVobSub, keepVobSub, removeAllVobSub, keepOverrides
    }

    init(mainLanguage: String, languages: [String], removeAll: Bool, removeUnselected: Bool,
         searchLocalFiles: Bool = true, useVobSub: Bool = true, keepVobSub: Bool = true, removeAllVobSub: Bool = false,
         keepOverrides: [String: Bool] = [:]) {
        self.mainLanguage = mainLanguage
        self.languages = languages
        self.removeAll = removeAll
        self.removeUnselected = removeUnselected
        self.searchLocalFiles = searchLocalFiles
        self.useVobSub = useVobSub
        self.keepVobSub = keepVobSub
        self.removeAllVobSub = removeAllVobSub
        self.keepOverrides = keepOverrides
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        mainLanguage = try values.decode(String.self, forKey: .mainLanguage)
        languages = try values.decode([String].self, forKey: .languages)
        removeAll = false
        removeUnselected = try values.decode(Bool.self, forKey: .removeUnselected)
        searchLocalFiles = try values.decodeIfPresent(Bool.self, forKey: .searchLocalFiles) ?? true
        useVobSub = try values.decodeIfPresent(Bool.self, forKey: .useVobSub) ?? true
        keepVobSub = try values.decodeIfPresent(Bool.self, forKey: .keepVobSub) ?? true
        removeAllVobSub = try values.decodeIfPresent(Bool.self, forKey: .removeAllVobSub) ?? false
        keepOverrides = try values.decodeIfPresent([String: Bool].self, forKey: .keepOverrides) ?? [:]
    }

    func keepOverride(for language: String) -> Bool? {
        let normalized = Self.normalized(language)
        if let exact = keepOverrides.first(where: { Self.normalized($0.key) == normalized }) {
            return exact.value
        }
        return keepOverrides.first { SubtitleSourceSummary.matches($0.key, language) }?.value
    }

    func retainsLocal(language: String) -> Bool {
        guard searchLocalFiles else { return false }
        if let override = keepOverride(for: language) { return override }
        return !removeUnselected || languages.contains { SubtitleSourceSummary.matches(language, $0) }
    }

    func removes(language: String) -> Bool {
        if let override = keepOverride(for: language) { return !override }
        guard removeUnselected else { return false }
        return !languages.contains { SubtitleSourceSummary.matches(language, $0) }
    }

    static func normalized(_ language: String) -> String {
        let tag = language.count == 3
            ? MP42Languages.defaultManager.extendedTag(forISO_639_2: language) : language
        return tag.lowercased().replacingOccurrences(of: "_", with: "-")
    }
}

/// Source formats remain separate from converted working tracks and online additions.
struct SubtitleSourceSummary {
    let format: UInt32
    let language: String
    var isLocal = false
    // A discovered sidecar is offered in the picker without being imported.
    var isAvailableOnly = false

    func isRetained(by policy: SubtitleSavePolicy?) -> Bool {
        if isAvailableOnly { return false }
        guard let policy else { return true }
        if isLocal {
            return policy.retainsLocal(language: language)
        }
        return !policy.removes(language: language)
    }

    func providesLanguage(by policy: SubtitleSavePolicy?) -> Bool {
        isRetained(by: policy) && (format != kMP42SubtitleCodecType_VobSub || policy?.useVobSub != false)
    }

    var isBitmap: Bool { format == kMP42SubtitleCodecType_VobSub || format == kMP42SubtitleCodecType_PGS }
    var needsTextConversion: Bool { format == kMP42SubtitleCodecType_SSA || format == kMP42SubtitleCodecType_Text }
    var formatName: String {
        switch format {
        case kMP42SubtitleCodecType_VobSub: return "VobSub"
        case kMP42SubtitleCodecType_PGS: return "PGS"
        case kMP42SubtitleCodecType_SSA: return "ASS/SSA"
        case kMP42SubtitleCodecType_Text: return "SRT/text"
        case kMP42SubtitleCodecType_3GText: return "tx3g"
        case kMP42SubtitleCodecType_WebVTT: return "WebVTT"
        default: return "Other"
        }
    }

    static func languageName(_ language: String) -> String {
        Locale(identifier: "en").localizedString(forIdentifier: SubtitleSavePolicy.normalized(language)) ?? language
    }

    static func matches(_ available: String, _ requested: String) -> Bool {
        let source = SubtitleSavePolicy.normalized(available)
        let target = SubtitleSavePolicy.normalized(requested)
        // A generic selection accepts a regional track; a specific variant needs that variant.
        return source == target || (!target.contains("-") && source.split(separator: "-").first.map(String.init) == target)
    }

    static func missingLanguages(selected: [String], sources: [Self], policy: SubtitleSavePolicy?, added: [String]) -> [String] {
        let available = sources.filter {
            $0.providesLanguage(by: policy)
        }.map(\.language) + added
        return selected.filter { requested in !available.contains { matches($0, requested) } }
    }
}
