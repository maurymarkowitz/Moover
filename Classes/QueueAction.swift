//
//  QueueAction.swift
//  Moover
//
//  Created by Damiano Galassi on 28/07/2017.
//

import Foundation
import MP42Foundation

@objc enum QueueActionType: Int {
    case pre
    case post
}

/**
 *  Queue actions protocol, actions can be run by
 *  the queue's items.
 */
@objc protocol QueueActionProtocol: NSSecureCoding {
    func runAction(_ item: QueueItem) -> Bool
    var localizedDescription: String { get }
    var type: QueueActionType { get }
}

/// An action to remove existing metadata.
class QueueClearExistingMetadataAction: NSObject, QueueActionProtocol {

    var type: QueueActionType { return .pre }
    var localizedDescription: String { return NSLocalizedString("Clearing Metadata", comment: "Action localized description.") }
    override var description: String { return NSLocalizedString("Clear Metadata", comment: "Action description.") }

    override init() {}

    func runAction(_ item: QueueItem) -> Bool {
        guard let metadata = item.mp4File?.metadata else { return false }
        Self.clear(metadata)
        return true
    }

    static func clear(_ metadata: MP42Metadata) {
        let dataTypes: UInt = MP42MetadataItemDataType.string.rawValue | MP42MetadataItemDataType.stringArray.rawValue | MP42MetadataItemDataType.bool.rawValue | MP42MetadataItemDataType.integer.rawValue | MP42MetadataItemDataType.integerArray.rawValue | MP42MetadataItemDataType.date.rawValue | MP42MetadataItemDataType.image.rawValue
        metadata.removeItems(metadata.metadataItemsFiltered(by: MP42MetadataItemDataType(rawValue: dataTypes)))
        metadata.removeAllFreeformMetadata()
        metadata.removeAllQuickTimeSourceMetadata()
    }

    func encode(with aCoder: NSCoder) {}
    required init?(coder aDecoder: NSCoder) {}
    static var supportsSecureCoding: Bool { return true }
}

/// An action that set a formatted file name.
class QueueSetOutputFilenameAction: NSObject, QueueActionProtocol {

    private let movieFormatTokensData: Data
    private let tvShowFormatTokensData: Data
    private let formatTokensOverridden: Bool

    var type: QueueActionType { return .pre }
    var localizedDescription: String { return NSLocalizedString("Setting Name", comment: "Action localized description.") }
    override var description: String { return NSLocalizedString("Set Name", comment: "Action description.") }

    override convenience init() {
        self.init(movieFormatTokens: MetadataPrefs.movieFormatTokens,
                  tvShowFormatTokens: MetadataPrefs.tvShowFormatTokens,
                  formatTokensOverridden: false)
    }

    init(movieFormatTokens: [Token], tvShowFormatTokens: [Token], formatTokensOverridden: Bool = false) {
        movieFormatTokensData = (try? JSONEncoder().encode(movieFormatTokens)) ?? Data()
        tvShowFormatTokensData = (try? JSONEncoder().encode(tvShowFormatTokens)) ?? Data()
        self.formatTokensOverridden = formatTokensOverridden
        super.init()
    }

    private func decodeTokens(from data: Data) -> [Token]? {
        try? JSONDecoder().decode([Token].self, from: data)
    }

    var movieFormatTokens: [Token] {
        decodeTokens(from: movieFormatTokensData) ?? MetadataPrefs.movieFormatTokens
    }

    var tvShowFormatTokens: [Token] {
        decodeTokens(from: tvShowFormatTokensData) ?? MetadataPrefs.tvShowFormatTokens
    }

    var hasFormatTokenOverride: Bool { formatTokensOverridden }

    func matchesFormatTokens(movie: [Token], tvShow: [Token]) -> Bool {
        movieFormatTokensData == (try? JSONEncoder().encode(movie))
            && tvShowFormatTokensData == (try? JSONEncoder().encode(tvShow))
    }

    func formattedName(for file: MP42File) -> String? {
        guard let movieTokens = decodeTokens(from: movieFormatTokensData),
              let tvShowTokens = decodeTokens(from: tvShowFormatTokensData) else {
            return file.formattedFileName()
        }
        return file.formattedFileName(movieFormatTokens: movieTokens, tvShowFormatTokens: tvShowTokens)
    }

    func runAction(_ item: QueueItem) -> Bool {
        guard let file = item.mp4File else { return false }
        if let formattedName = formattedName(for: file) {
            let pathExtension = item.destURL.pathExtension
            let destURL = item.destURL.deletingLastPathComponent()
                .appendingPathComponent(formattedName)
                .appendingPathExtension(pathExtension)
            item.destURL = destURL
            return true
        }
        return false
    }

    func encode(with aCoder: NSCoder) {
        aCoder.encode(movieFormatTokensData as NSData, forKey: "MooverMovieFormatTokens")
        aCoder.encode(tvShowFormatTokensData as NSData, forKey: "MooverTVShowFormatTokens")
        aCoder.encode(formatTokensOverridden, forKey: "MooverOutputFilenameFormatOverride")
    }

    required init?(coder aDecoder: NSCoder) {
        let movieData = aDecoder.decodeObject(of: NSData.self, forKey: "MooverMovieFormatTokens") as Data?
            ?? ((try? JSONEncoder().encode(MetadataPrefs.movieFormatTokens)) ?? Data())
        let tvShowData = aDecoder.decodeObject(of: NSData.self, forKey: "MooverTVShowFormatTokens") as Data?
            ?? ((try? JSONEncoder().encode(MetadataPrefs.tvShowFormatTokens)) ?? Data())
        movieFormatTokensData = movieData
        tvShowFormatTokensData = tvShowData
        formatTokensOverridden = aDecoder.containsValue(forKey: "MooverOutputFilenameFormatOverride")
            ? aDecoder.decodeBool(forKey: "MooverOutputFilenameFormatOverride")
            : false
        super.init()
    }

    static var supportsSecureCoding: Bool { return true }
}

/// Imports matching sidecar subtitles from the source directory and its subfolders.
class QueueSubtitlesAction : NSObject, QueueActionProtocol {

    var type: QueueActionType { return .pre }
    var localizedDescription: String { return NSLocalizedString("Loading subtitles", comment: "Action localized description.") }
    override var description: String { return NSLocalizedString("Load Subtitles", comment: "Action description.") }

    override init() {}

    /// Scan only the source folder and its descendants; never follow directory symlinks.
    static func externalSubtitleURLs(for movieURL: URL, cancellation: SubtitleWorkCancellation? = nil) -> [URL] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey]
        guard let entries = FileManager.default.enumerator(
            at: movieURL.deletingLastPathComponent(),
            includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles, .skipsPackageDescendants],
            errorHandler: { _, _ in true }
        ) else {
            return []
        }

        var matches: [URL] = []
        for case let url as URL in entries {
            if cancellation?.isCancelled == true { return [] }
            guard let values = try? url.resourceValues(forKeys: keys),
                  values.isSymbolicLink != true else {
                entries.skipDescendants()
                continue
            }
            guard values.isRegularFile == true,
                  ["srt", "ass", "ssa", "idx"].contains(url.pathExtension.lowercased()) else { continue }
            // VobSub is imported through its index; the paired .sub is read by MP42.
            if url.pathExtension.lowercased() == "idx",
               !FileManager.default.fileExists(atPath: url.deletingPathExtension().appendingPathExtension("sub").path) {
                continue
            }
            matches.append(url)
        }
        return matches.sorted { $0.path < $1.path }
    }

    /// List matching sidecars independently of the languages selected for import.
    static func discoverSidecars(for item: QueueItem) -> [SubtitleSourceSummary] {
        let searchEnabled = item.subtitleSavePolicy?.searchLocalFiles ?? Prefs.subtitleSearchLocalFiles
        guard searchEnabled else {
            return []
        }
        #if SB_SANDBOX
        let token = MP42SecurityAccessToken(object: item.fileURL as NSURL)
        #endif
        let metadata = item.mp4File?.metadata
        let series = item.manualMetadataCandidate?.title
            ?? metadata?.metadataItemsFiltered(byIdentifier: MP42MetadataKeyTVShow).first?.stringValue
            ?? item.selectedParsedMetadataResult?.title
        let season = item.seasonNumber
            ?? metadata?.metadataItemsFiltered(byIdentifier: MP42MetadataKeyTVSeason).first?.numberValue?.intValue
        let episode = item.episodeNumber
            ?? metadata?.metadataItemsFiltered(byIdentifier: MP42MetadataKeyTVEpisodeNumber).first?.numberValue?.intValue
        let candidates = externalSubtitleURLs(for: item.fileURL)
        return candidates.flatMap { url -> [SubtitleSourceSummary] in
            guard LocalSubtitleMatching.score(video: item.fileURL, subtitle: url, title: series,
                    year: item.selectedParsedMetadataResult?.year, season: season, episode: episode) != nil else {
                return []
            }
            do {
                let importer = try MP42FileImporter(url: url)
                let tracks = importer.tracks.compactMap { track -> SubtitleSourceSummary? in
                    guard let subtitle = track as? MP42SubtitleTrack else { return nil }
                    return SubtitleSourceSummary(format: subtitle.format, language: subtitle.language,
                                                 isLocal: true, isAvailableOnly: true)
                }
                return tracks
            } catch {
                return []
            }
        }
    }

    func runAction(_ item: QueueItem) -> Bool {
        runAction(item, cancellation: nil)
    }

    func runAction(_ item: QueueItem, cancellation: SubtitleWorkCancellation?) -> Bool {
        guard cancellation?.isCancelled != true, let file = item.mp4File,
              item.subtitleSavePolicy?.searchLocalFiles ?? Prefs.subtitleSearchLocalFiles else { return false }
        let state = file.queueSubtitleWorkingState ?? QueueSubtitleWorkingState()
        file.queueSubtitleWorkingState = state
        item.replaceLocalSubtitleSources(state.localTracks)
        if let policy = item.subtitleSavePolicy {
            let retainedText = item.sourceSubtitles.filter { !$0.isBitmap && $0.isRetained(by: policy) }
            guard policy.languages.contains(where: { requested in
                !retainedText.contains { SubtitleSourceSummary.matches($0.language, requested) }
            }) else { return !state.localTracks.isEmpty }
        }
        let embeddedSeries = file.metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyTVShow).first?.stringValue
        let embeddedSeason = file.metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyTVSeason).first?.numberValue?.intValue
        let embeddedEpisode = file.metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyTVEpisodeNumber).first?.numberValue?.intValue
        let series = item.manualMetadataCandidate?.title ?? embeddedSeries ?? item.selectedParsedMetadataResult?.title
        let season = item.seasonNumber ?? embeddedSeason
        let episode = item.episodeNumber ?? embeddedEpisode
        let matches = Self.externalSubtitleURLs(for: item.fileURL, cancellation: cancellation).compactMap { url -> (URL, Int)? in
            guard let score = LocalSubtitleMatching.score(video: item.fileURL, subtitle: url,
                title: series, year: item.selectedParsedMetadataResult?.year, season: season, episode: episode) else { return nil }
            return (url, score)
        }
        var subtitlesImporters: [MP42FileImporter] = []
        var rankedTracks: [(track: MP42SubtitleTrack, url: URL, score: Int)] = []
        for (url, score) in matches {
            guard cancellation?.isCancelled != true else { return false }
            guard let importer = try? MP42FileImporter(url: url) else { continue }
            subtitlesImporters.append(importer)
            for track in importer.tracks.compactMap({ $0 as? MP42SubtitleTrack }) {
                rankedTracks.append((track, url, score))
            }
        }
        // Choose per requested language so a generic English selection does not import
        // separate American and British alternatives, while explicit variants stay distinct.
        let retained = item.sourceSubtitles.filter { !$0.isBitmap && $0.isRetained(by: item.subtitleSavePolicy) }
        let requested = item.subtitleSavePolicy?.languages
            ?? Array(Set(rankedTracks.map { SubtitleSavePolicy.normalized($0.track.language) })).sorted()
        var selected: [MP42SubtitleTrack] = []
        var selectedIDs: Set<ObjectIdentifier> = []
        for language in requested {
            guard !retained.contains(where: { SubtitleSourceSummary.matches($0.language, language) }) else { continue }
            let candidates = rankedTracks.filter { SubtitleSourceSummary.matches($0.track.language, language) }
                .sorted { left, right in
                    let leftExact = SubtitleSavePolicy.normalized(left.track.language) == SubtitleSavePolicy.normalized(language)
                    let rightExact = SubtitleSavePolicy.normalized(right.track.language) == SubtitleSavePolicy.normalized(language)
                    if leftExact != rightExact { return leftExact }
                    if left.score != right.score { return left.score > right.score }
                    let leftFormat = LocalSubtitleMatching.formatPreference(left.url.pathExtension)
                    let rightFormat = LocalSubtitleMatching.formatPreference(right.url.pathExtension)
                    return leftFormat == rightFormat ? left.url.path < right.url.path : leftFormat > rightFormat
                }
            guard !LocalSubtitleMatching.isAmbiguous(video: item.fileURL, subtitles: candidates.map(\.url),
                year: item.selectedParsedMetadataResult?.year, season: season) else {
                continue
            }
            // Keep one best text track plus one original VobSub counterpart.
            for bitmap in [false, true] {
                guard let entry = candidates.first(where: { ($0.track.format == kMP42SubtitleCodecType_VobSub) == bitmap }),
                      selectedIDs.insert(ObjectIdentifier(entry.track)).inserted else { continue }
                entry.track.name = SubtitleSourceSummary.languageName(entry.track.language) + " subtitles"
                selected.append(entry.track)
            }
        }
        let commit = {
            let before = Set(file.tracks.map(ObjectIdentifier.init))
            SubtitleFormatPolicy.addSourceTracks(
                selected,
                to: file,
                convertVobSub: item.subtitleSavePolicy?.useVobSub ?? Prefs.subtitleConvertBitmap
            )
            if !selected.isEmpty { state.policy = nil }
            state.localTracks += file.tracks.filter { !before.contains(ObjectIdentifier($0)) }
            state.localImporters += subtitlesImporters.filter { importer in
                importer.tracks.contains { track in selected.contains { $0 === track } }
            }
            item.replaceLocalSubtitleSources(state.localTracks)
        }
        if let cancellation {
            guard cancellation.commitIfActive(commit) else { return false }
        } else { commit() }
        return !selected.isEmpty || !state.localTracks.isEmpty
    }

    func encode(with aCoder: NSCoder) {}
    required init?(coder aDecoder: NSCoder) {}
    static var supportsSecureCoding: Bool { return true }

}

/// An action that applies a preset to the item.
class QueueSetAction : NSObject, QueueActionProtocol {

    private let preset: MetadataPreset

    init(preset: MetadataPreset) {
        self.preset = preset.copy() as! MetadataPreset
    }

    var type: QueueActionType { return .pre }
    var localizedDescription: String { return String.localizedStringWithFormat(NSLocalizedString("Applying %@ preset", comment: "Action localized description."), preset.title) }
    override var description: String { return String.localizedStringWithFormat(NSLocalizedString("Apply %@ preset", comment: "Action description"), preset.title) }

    func runAction(_ item: QueueItem) -> Bool {
        guard let metadata = item.mp4File?.metadata else { return false }

        preset.apply(to: metadata)

        return true
    }

    func encode(with aCoder: NSCoder) {
        aCoder.encode(preset, forKey: "SBQueueActionSet")
    }

    required init?(coder aDecoder: NSCoder) {
        guard let preset = aDecoder.decodeObject(of: MetadataPreset.self, forKey: "SBQueueActionSet") else { return nil }
        self.preset = preset
    }

    static var supportsSecureCoding: Bool { return true }

}

/// An action that fetches metadata online.
class QueueMetadataAction : NSObject, QueueActionProtocol {

    let movieLanguage: String
    let movieProvider: String

    let tvShowLanguage: String
    let tvShowProvider: String

    let preferredArtwork: ArtworkType
    let preferredArtworkSize: ArtworkSize

    var type: QueueActionType { return .pre }
    var localizedDescription: String { return NSLocalizedString("Searching metadata", comment: "Action localized description.") }
    override var description: String { return NSLocalizedString("Search Metadata", comment: "Action description.") }

    init(movieLanguage: String, tvShowLanguage: String, movieProvider: String, tvShowProvider: String, preferredArtwork: Int, preferredArtworkSize: Int) {
        self.movieLanguage = movieLanguage;
        self.movieProvider = movieProvider;

        self.tvShowLanguage = tvShowLanguage;
        self.tvShowProvider = tvShowProvider

        self.preferredArtwork = ArtworkType(rawValue: preferredArtwork) ?? .poster
        self.preferredArtworkSize = ArtworkSize(rawValue: preferredArtworkSize) ?? .standard

    }

    private func load(artworkURL: URL) -> MP42Image? {
        guard let data = URLSession.data(from: artworkURL) else { return nil }
        return MP42Image(data: data, type: MP42_ART_JPEG)
    }

    private func searchMetadata(info: MetadataSearchTerms) -> MetadataResult? {
        var metadata: MetadataResult? = nil

        switch info {
        case let .movie(title):
            let service = MetadataSearch.service(name: self.movieProvider)
            let movieSearch = MetadataSearch.movieSeach(service: service, movie: title, language: self.movieLanguage)
            _ = movieSearch.search(completionHandler: {
                if let result = $0.first {
                    _ = movieSearch.loadAdditionalMetadata(result, completionHandler: { metadata = $0 }).run()
                }
            }).run()
        case let .tvShow(seriesName, season, episode, year):
            let service = MetadataSearch.service(name: self.tvShowProvider)
            let tvSearch = MetadataSearch.tvSearch(service: service, tvShow: seriesName, season: season, episode: episode, year: year, language: tvShowLanguage)
            _ = tvSearch.search(completionHandler: {
                if let result = $0.first {
                    _ = tvSearch.loadAdditionalMetadata(result, completionHandler: { metadata = $0 }).run()
                }
            }).run()
        case .none:
            break
        }

        return metadata
    }

    func addPreferredArtwork(to metadata: MetadataResult, isMovie: Bool) {
        guard metadata.artworks.isEmpty else { return }
        let artworks = metadata.remoteArtworks

        if preferredArtwork != .none && artworks.isEmpty == false {
            let artwork: Artwork? = {
                let provider = isMovie ? self.movieProvider : self.tvShowProvider
                let type = isMovie && preferredArtwork.isMovieType == false ? .poster : preferredArtwork
                if let artwork = artworks.first(by: type, size: preferredArtworkSize, service: provider) {
                    return artwork
                }
                else if let artwork = artworks.first(by: .season, size: preferredArtworkSize, service: provider) {
                    return artwork
                }
                else if let artwork = artworks.first(by: .poster, size: .standard, service: provider) {
                    return artwork
                }
                else {
                    return artworks.first
                }
            }()

            if let url = artwork?.url, let artwork = load(artworkURL: url) {
                metadata.artworks.append(artwork)
            }
        }

    }

    private func searchMetadata(terms: MetadataSearchTerms,
                                preferences: QueueMetadataPreferencesSnapshot) -> MP42Metadata? {

        guard let metadata = searchMetadata(info: terms) else { return nil }

        addPreferredArtwork(to: metadata, isMovie: terms.isMovie)

        let map = metadata.mediaKind == .movie ? preferences.movieResultMap : preferences.tvShowResultMap
        return metadata.mappedMetadata(to: map, keepEmptyKeys: preferences.keepEmptyAnnotations)
    }

    func runAction(_ item: QueueItem) -> Bool {
        if let file = item.mp4File {
            let cached = item.metadataLookupResultForProcessing
            let preferences = item.metadataPreferencesSnapshot ?? .current
            let metadata: MP42Metadata?
            if let cached {
                metadata = cached
            } else if item.metadataLookupFinished {
                metadata = nil
            } else {
                let searchTerms = file.extractSearchTerms(fallbackURL: item.fileURL)
                let provider = searchTerms.isMovie ? movieProvider : tvShowProvider
                let language = searchTerms.isMovie ? movieLanguage : tvShowLanguage
                print("[Moover Metadata Lookup]\nSource: " + item.fileURL.path
                    + "\nProvider: " + provider
                    + "\nLanguage: " + language
                    + "\nSearch terms: " + String(describing: searchTerms))
                metadata = searchMetadata(terms: searchTerms, preferences: preferences)
            }
            if let metadata {

                for item in metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyHDVideo) {
                    metadata.removeItem(item)
                }
                if let type = file.hdType(include4KVideoMetadata: item.set4KHDVideoMetadataForQueue) {
                    metadata.addItem(MP42MetadataItem(identifier: MP42MetadataKeyHDVideo,
                                                      value: NSNumber(value: type.rawValue),
                                                      dataType: MP42MetadataItemDataType.integer,
                                                      extendedLanguageTag: nil))
                }

                file.metadata.merge(metadata, overwrite: preferences.overwriteExistingAnnotations)
                return true
            }
        }
        return false
    }

    func encode(with aCoder: NSCoder) {
        aCoder.encode(movieLanguage, forKey: "_movieLanguage")
        aCoder.encode(tvShowLanguage, forKey: "_tvShowLanguage")
        aCoder.encode(movieProvider, forKey: "_movieProvider")
        aCoder.encode(tvShowProvider, forKey: "_tvShowProvider")
        aCoder.encode(Int32(preferredArtwork.rawValue), forKey: "_preferredArtwork")
        aCoder.encode(Int32(preferredArtworkSize.rawValue), forKey: "_preferredArtworkSize")
    }

    required init?(coder aDecoder: NSCoder) {
        guard let movieLanguage = aDecoder.decodeObject(of: NSString.self, forKey: "_movieLanguage") as String?,
            let tvShowLanguage = aDecoder.decodeObject(of: NSString.self, forKey: "_tvShowLanguage") as String?,
            let movieProvider = aDecoder.decodeObject(of: NSString.self, forKey: "_movieProvider") as String?,
            let tvShowProvider = aDecoder.decodeObject(of: NSString.self, forKey: "_tvShowProvider") as String?,
            let preferredArtwork = ArtworkType(rawValue: Int(aDecoder.decodeInt32(forKey: "_preferredArtwork"))),
            let preferredArtworkSize = ArtworkSize(rawValue: Int(aDecoder.decodeInt32(forKey: "_preferredArtworkSize")))
        else { return nil }

        self.movieLanguage = movieLanguage
        self.tvShowLanguage = tvShowLanguage
        self.movieProvider = movieProvider
        self.tvShowProvider = tvShowProvider
        self.preferredArtwork = preferredArtwork
        self.preferredArtworkSize = preferredArtworkSize
    }

    static var supportsSecureCoding: Bool { return true }

}

/// An action that organize the item tracks' groups.
class QueueOrganizeGroupsAction : NSObject, QueueActionProtocol {

    let organizeAlternateGroups: Bool
    let inferMediaCharacteristics: Bool

    var type: QueueActionType { return .pre }
    var localizedDescription: String { return NSLocalizedString("Organizing groups", comment: "Organize Groups action local description") }
    override var description: String { return NSLocalizedString("Organize Groups", comment: "Organize Groups action description") }

    init(organizeAlternateGroups: Bool = Prefs.organizeAlternateGroups,
         inferMediaCharacteristics: Bool = Prefs.inferMediaCharacteristics) {
        self.organizeAlternateGroups = organizeAlternateGroups
        self.inferMediaCharacteristics = inferMediaCharacteristics
        super.init()
    }

    func runAction(_ item: QueueItem) -> Bool {
        guard organizeAlternateGroups, let file = item.mp4File else { return false }
        file.organizeAlternateGroups()
        if inferMediaCharacteristics {
            file.inferTracksLanguages()
            file.inferMediaCharacteristics()
        }
        return true
    }

    func encode(with aCoder: NSCoder) {
        aCoder.encode(organizeAlternateGroups, forKey: "MooverOrganizeAlternateGroups")
        aCoder.encode(inferMediaCharacteristics, forKey: "MooverInferMediaCharacteristics")
    }

    required init?(coder aDecoder: NSCoder) {
        organizeAlternateGroups = aDecoder.containsValue(forKey: "MooverOrganizeAlternateGroups")
            ? aDecoder.decodeBool(forKey: "MooverOrganizeAlternateGroups")
            : Prefs.organizeAlternateGroups
        inferMediaCharacteristics = aDecoder.containsValue(forKey: "MooverInferMediaCharacteristics")
            ? aDecoder.decodeBool(forKey: "MooverInferMediaCharacteristics")
            : Prefs.inferMediaCharacteristics
        super.init()
    }

    static var supportsSecureCoding: Bool { return true }

}

/// An action that fix the item tracks' fallbacks.
class QueueFixFallbacksAction : NSObject, QueueActionProtocol {

    var type: QueueActionType { return .pre }
    var localizedDescription: String { return NSLocalizedString("Fixing Fallbacks", comment: "Action localized description.") }
    override var description: String { return NSLocalizedString("Fix Fallbacks", comment: "Action description.") }

    override init() {}

    func runAction(_ item: QueueItem) -> Bool {
        item.mp4File?.setAutoFallback()
        return true
    }

    func encode(with aCoder: NSCoder) {}
    required init?(coder aDecoder: NSCoder) {}
    static var supportsSecureCoding: Bool { return true }

}

/// An action that set unknown language tracks to preferred one.
class QueueSetLanguageAction : NSObject, QueueActionProtocol {

    var type: QueueActionType { return .pre }
    var localizedDescription: String { return NSLocalizedString("Setting tracks language", comment: "Set Language action local description") }
    override var description: String { return NSLocalizedString("Set tracks language", comment: "Set Language action description") }

    let language: String

    init(language: String) {
        self.language = language
    }

    func runAction(_ item: QueueItem) -> Bool {
        if let tracks = item.mp4File?.tracks {
            for track in tracks {
                if track.language == "und" {
                    track.language = language
                }
            }
        }
        return true
    }

    func encode(with aCoder: NSCoder) {
        aCoder.encode(language, forKey: "SBQueueSetLanguageAction")
    }

    required init?(coder aDecoder: NSCoder) {
        guard let language = aDecoder.decodeObject(of: NSString.self, forKey: "SBQueueSetLanguageAction") as String?
            else { return nil }
        self.language = language
    }

    static var supportsSecureCoding: Bool { return true }

}

/// An action that remove the tracks names.
class QueueClearTrackNameAction : NSObject, QueueActionProtocol {

    var type: QueueActionType { return .pre }
    var localizedDescription: String { return NSLocalizedString("Clearing tracks names", comment: "Action localized description") }
    override var description: String { return NSLocalizedString("Clear tracks names", comment: "Action description") }

    override init() {}

    func runAction(_ item: QueueItem) -> Bool {
        if let tracks = item.mp4File?.tracks {
            for track in tracks {
                track.name = ""
            }
        }
        return true
    }

    func encode(with aCoder: NSCoder) {}
    required init?(coder aDecoder: NSCoder) {}
    static var supportsSecureCoding: Bool { return true }

}

/// An action that renames audio tracks.
class QueuePrettifyAudioTrackNameAction : NSObject, QueueActionProtocol {

    var type: QueueActionType { return .pre }
    var localizedDescription: String { return NSLocalizedString("Prettifying audio track names", comment: "Action localized description") }
    override var description: String { return NSLocalizedString("Prettify audio track names", comment: "Action description") }

    override init() {}

    func runAction(_ item: QueueItem) -> Bool {
        if let tracks = item.mp4File?.tracks {

            for track in tracks.compactMap({ $0 as? MP42AudioTrack }) {
                track.name = track.prettyTrackName
            }

        }
        return true
    }

    func encode(with aCoder: NSCoder) {}
    required init?(coder aDecoder: NSCoder) {}
    static var supportsSecureCoding: Bool { return true }

}

/// An action that renames all the chapters titles.
class QueueRenameChaptersAction : NSObject, QueueActionProtocol {

    var type: QueueActionType { return .pre }
    var localizedDescription: String { return NSLocalizedString("Prettifying audio track names", comment: "Action localized description") }
    override var description: String { return NSLocalizedString("Prettify audio track names", comment: "Action description") }

    override init() {}

    func runAction(_ item: QueueItem) -> Bool {
        guard item.appliedOnlineChapterChange == nil else { return false }
        let chaptersTracks = item.mp4File?.tracks.compactMap { $0 as? MP42ChapterTrack } ?? []

        chaptersTracks.forEach {
            for (index, chapter) in $0.chapters.enumerated() {
                let title = "Chapter \(index + 1)"
                $0.setTitle(title, forChapter: chapter)
            }
        }

        return true
    }

    func encode(with aCoder: NSCoder) {}
    required init?(coder aDecoder: NSCoder) {}
    static var supportsSecureCoding: Bool { return true }

}

/// Fetches an online chapter set and updates names without changing local markers.
class QueueOnlineChapterNamesAction: NSObject, QueueActionProtocol {
    let databaseIdentifier: String
    let onlyIfCountsMatch: Bool
    let namesOnly: Bool

    init(databaseIdentifier: String, namesOnly: Bool = true, onlyIfCountsMatch: Bool) {
        self.databaseIdentifier = databaseIdentifier
        self.namesOnly = namesOnly
        self.onlyIfCountsMatch = onlyIfCountsMatch
    }

    var type: QueueActionType { .pre }
    var localizedDescription: String { NSLocalizedString("Looking up online chapter names", comment: "Action localized description") }
    override var description: String { NSLocalizedString("Look up online chapter names", comment: "Action description") }

    func runAction(_ item: QueueItem) -> Bool {
        guard let file = item.mp4File else { return false }
        let localTrack = file.chapters
        let localQuality = ChapterNameQuality.classify(chapters: (localTrack?.chapters ?? []).map {
            (title: $0.title, timestamp: $0.timestamp)
        })
        item.chapterNameQuality = localQuality
        print("[Moover Chapter Debug] \(item.fileURL.lastPathComponent): existing chapters=\(localTrack?.chapters.count ?? 0), name quality=\(localQuality.rawValue)")
        guard localQuality != .high else {
            print("[Moover Chapter Debug] \(item.fileURL.lastPathComponent): lookup skipped; existing chapter names are descriptive.")
            return false
        }

        guard item.selectedParsedMetadataResult?.isConfidentIdentification == true else { return false }
        let mediaType: ChapterLookupQuery.MediaType = item.format == .tv ? .tv : .movie
        guard mediaType == .movie || (item.seasonNumber != nil && item.episodeNumber != nil) else { return false }
        let title = item.mediaName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return false }

        let query = ChapterLookupQuery(title: title,
                                       duration: UInt64(file.duration),
                                       mediaType: mediaType,
                                       year: item.yearNumber,
                                       season: item.seasonNumber,
                                       episode: item.episodeNumber)
        let database = ChapterDatabase(rawValue: databaseIdentifier) ?? .plex
        let localCount = localTrack?.chapters.count ?? 0
        print("[Moover Chapter Debug] \(item.fileURL.lastPathComponent): title=\(title), year=\(query.year.map(String.init) ?? "unknown"), duration=\(query.duration) ms, existing chapters=\(localCount)")
        item.beginChapterLookup()
        let response = database.service.searchDetailed(query: query)
        logChapterResults(response, provider: database.displayName, query: query, localCount: localCount)
        if database != .chapterDBNet {
            let preview = ChapterDBNet().searchDetailed(query: query)
            logChapterResults(preview, provider: ChapterDatabase.chapterDBNet.displayName, query: query, localCount: localCount)
        }
        guard case .results(let results) = response else {
            item.recordChapterLookupResult(response, totalProviders: 1)
            return false
        }
        let matches = ChapterResult.rankedMatches(results, title: title, duration: query.duration, existingCount: localCount, year: query.year)
        guard let result = matches.first else {
            item.recordChapterLookupResult(.noResults, totalProviders: 1)
            return false
        }
        // Ratings alone do not distinguish different cuts of the same title.
        if localCount == 0, matches.dropFirst().contains(where: {
            $0.chapters.map(\.timestamp) != result.chapters.map(\.timestamp)
        }) {
            print("[Moover Chapter Debug] \(database.displayName): no set selected; multiple matching sets have different chapter markers.")
            item.recordChapterLookupResult(.noResults, totalProviders: 1)
            return false
        }
        item.recordChapterLookupResult(.results([result]), totalProviders: 1)
        print("[Moover Chapter Debug] \(database.displayName): selected set \(result.providerID ?? String(result.id)), score=\(result.voteScore).")

        if let localTrack, localCount > 0 {
            for (localChapter, onlineChapter) in zip(localTrack.chapters, result.chapters) {
                localTrack.setTitle(onlineChapter.name, forChapter: localChapter)
            }
        } else {
            let chapterTrack = MP42ChapterTrack()
            for chapter in result.chapters {
                let sample = MP42TextSample()
                sample.title = chapter.name
                sample.timestamp = chapter.timestamp
                chapterTrack.addChapter(sample)
            }
            file.addTrack(chapterTrack)
        }
        item.appliedOnlineChapterChange = localCount > 0 ? "names:\(database.displayName)" : "chapters:\(database.displayName)"
        item.chapterNameQuality = .high
        return true
    }

    private func logChapterResults(_ response: ChapterServiceResponse, provider: String, query: ChapterLookupQuery, localCount: Int) {
        switch response {
        case .noResults:
            print("[Moover Chapter Debug] \(provider): no results.")
        case .failure(let error):
            print("[Moover Chapter Debug] \(provider): lookup failed: \(error.localizedDescription)")
        case .results(let results):
            print("[Moover Chapter Debug] \(provider): received \(results.count) set(s), ordered by score:")
            for (index, result) in results.sorted(by: { $0.voteScore > $1.voteScore }).enumerated() {
                let reason = result.rejectionReason(title: query.title, duration: query.duration, existingCount: localCount, year: query.year) ?? "eligible"
                let total = result.totalChapterCount.map(String.init) ?? "unknown"
                let entries = result.chapters.prefix(3).map { "\($0.timestamp)ms: \($0.name)" }.joined(separator: "; ")
                print("[Moover Chapter Debug] \(provider) \(index + 1): id=\(result.providerID ?? String(result.id)), title=\(result.title), score=\(result.voteScore), duration=\(result.duration) ms, chapters=\(result.chapters.count)/\(total), preview=\(result.isPreview), status=\(reason), first chapters=[\(entries)]")
            }
            let ranked = ChapterResult.rankedMatches(results, title: query.title, duration: query.duration, existingCount: localCount, year: query.year)
            print("[Moover Chapter Debug] \(provider): eligible ranking: \(ranked.map { $0.providerID ?? String($0.id) }.joined(separator: ", "))")
        }
    }

    func encode(with aCoder: NSCoder) {
        aCoder.encode(namesOnly, forKey: "namesOnly")
        aCoder.encode(databaseIdentifier, forKey: "databaseIdentifier")
        aCoder.encode(onlyIfCountsMatch, forKey: "onlyIfCountsMatch")
    }

    required init?(coder aDecoder: NSCoder) {
        namesOnly = !aDecoder.containsValue(forKey: "namesOnly") || aDecoder.decodeBool(forKey: "namesOnly")
        databaseIdentifier = aDecoder.decodeObject(of: NSString.self, forKey: "databaseIdentifier") as? String ?? ChapterDatabase.chaptersDBCom.rawValue
        onlyIfCountsMatch = aDecoder.decodeBool(forKey: "onlyIfCountsMatch")
    }

    static var supportsSecureCoding: Bool { true }
}

enum QueueColorSpaceActionTag: UInt16 {
    case None = 1
    case Rec601PAL
    case Rec601SMPTEC
    case Rec709
    case Rec2020
    case Rec2100PQ
    case Rec2100HLG
    case P3DCI
    case P3D65
    case sRGB

    func tagValues() -> (colorPrimaries: UInt16, transferCharacteristics: UInt16, matrixCoefficients: UInt16) {
        switch self {
        case .None:
            return (0, 0, 0)
        case .Rec601PAL:
            return (5, 1, 6)
        case .Rec601SMPTEC:
            return (6, 1, 6)
        case .Rec709:
            return (1, 1, 1)
        case .Rec2020:
            return (9, 1, 9)
        case .Rec2100PQ:
            return (9, 16, 9)
        case .Rec2100HLG:
            return (9, 18, 9)
        case .P3DCI:
            return (11, 17, 6)
        case .P3D65:
            return (12, 17, 6)
        case .sRGB:
            return (1, 13, 1)
        }
    }

}

/// An action that set the video track color space.
class QueueColorSpaceAction : NSObject, QueueActionProtocol {

    var type: QueueActionType { return .pre }
    var localizedDescription: String { return NSLocalizedString("Setting color space", comment: "Set track color space action local description") }
    override var description: String { return NSLocalizedString("Set color space", comment: "Set track color space action description") }

    let tag: QueueColorSpaceActionTag;

    init(tag: QueueColorSpaceActionTag) {
        self.tag = tag
    }

    func runAction(_ item: QueueItem) -> Bool {
        if let tracks = item.mp4File?.tracks(withMediaType: kMP42MediaType_Video) as? [MP42VideoTrack] {
            for track in tracks {
                if track.format == kMP42VideoCodecType_H264 ||
                    track.format == kMP42VideoCodecType_HEVC ||
                    track.format == kMP42VideoCodecType_HEVC_PSinBitstream ||
                    track.format == kMP42VideoCodecType_VVC ||
                    track.format == kMP42VideoCodecType_VVC_PSinBitstream ||
                    track.format == kMP42VideoCodecType_MPEG4Video ||
                    track.format == kMP42VideoCodecType_AV1 {
                    let values = tag.tagValues()
                    track.colorPrimaries = values.colorPrimaries;
                    track.transferCharacteristics = values.transferCharacteristics;
                    track.matrixCoefficients = values.matrixCoefficients;
                }
            }
            return true
        }
        return false
    }

    func encode(with aCoder: NSCoder) {
        aCoder.encode(Int32(tag.rawValue), forKey: "SBQueueColorSpaceActionTag")
    }

    required init?(coder aDecoder: NSCoder) {
        self.tag = QueueColorSpaceActionTag(rawValue: UInt16(aDecoder.decodeInt32(forKey: "SBQueueColorSpaceActionTag"))) ?? .Rec709
    }

    static var supportsSecureCoding: Bool { return true }

}

class QueueOptimizeAction: NSObject, QueueActionProtocol {

    var type: QueueActionType { return .post }
    var localizedDescription: String { return NSLocalizedString("Optimizing", comment: "Action localized description.") }
    override var description: String { return NSLocalizedString("Optimize", comment: "Action description.") }

    override init() {}

    func runAction(_ item: QueueItem) -> Bool {
        return item.mp4File?.optimize() ?? false
    }

    func encode(with aCoder: NSCoder) {}
    required init?(coder aDecoder: NSCoder) {}
    static var supportsSecureCoding: Bool { return true }
}

class QueueSendToiTunesAction: NSObject, QueueActionProtocol {

    var type: QueueActionType { return .post }
    var localizedDescription: String { return NSLocalizedString("Sending to iTunes", comment: "Action localized description.") }
    override var description: String { return NSLocalizedString("Send to iTunes", comment: "Action description.") }

    override init() {}

    func runAction(_ item: QueueItem) -> Bool {
        return sendToFileExternalApp(fileURL: item.destURL, promptIfNeeded: !item.unattendedProcessing)
    }

    func encode(with aCoder: NSCoder) {}
    required init?(coder aDecoder: NSCoder) {}
    static var supportsSecureCoding: Bool { return true }
}

/// An action that changes the 'enabled' audio track to the language preferred, if a track labeled with that language exists
class QueueChangeAudioLanguageAction : NSObject, QueueActionProtocol {

    var type: QueueActionType { return .pre }
    var localizedDescription: String { return NSLocalizedString("Enabling audio track with selected language", comment: "Enable audio track local description") }
    override var description: String { return NSLocalizedString("Enabling audio track with selected language", comment: "Enable audio track action description") }

    let language: String

    init(language: String) {
        self.language = language
    }

    func runAction(_ item: QueueItem) -> Bool {
        if let tracks = item.mp4File?.tracks.filter({ $0.mediaType == kMP42MediaType_Audio}) {
            let groups = Dictionary(grouping: tracks, by: { $0.alternateGroup })
            for (_, group) in groups {
                if let track = group.first(where: { $0.language == language && $0.mediaCharacteristicTags.contains("public.main-program-content")}) ?? group.first(where: { $0.language == language }) {
                    tracks.forEach { $0.isEnabled = false }
                    track.isEnabled = true
                }
            }
        }
        return true
    }

    func encode(with aCoder: NSCoder) {
        aCoder.encode(language, forKey: "SBQueueChangeAudioLanguageAction")
    }

    required init?(coder aDecoder: NSCoder) {
        guard let language = aDecoder.decodeObject(of: NSString.self, forKey: "SBQueueChangeAudioLanguageAction") as String?
            else { return nil }
        self.language = language
    }

    static var supportsSecureCoding: Bool { return true }

}
/// An action that changes the 'enabled' subtitle  track to the language preferred, if a track labeled with that language exists
class QueueChangeSubtitleLanguageAction : NSObject, QueueActionProtocol {

    var type: QueueActionType { return .pre }
    var localizedDescription: String { return NSLocalizedString("Enabling subtitles track with selected language", comment: "Enable subtitles track local description") }
    override var description: String { return NSLocalizedString("Enabling subtitles track with selected language", comment: "Enable subtitles track action description") }

    let language: String

    init(language: String) {
        self.language = language
    }

    func runAction(_ item: QueueItem) -> Bool {
        if let tracks = item.mp4File?.tracks.filter({ $0.mediaType == kMP42MediaType_Subtitle || $0.mediaType == kMP42MediaType_ClosedCaption}) {
            let groups = Dictionary(grouping: tracks, by: { $0.alternateGroup })
            for (_, group) in groups {
                if let track = group.first(where: { $0.language == language && $0.mediaCharacteristicTags.contains("public.main-program-content")}) ?? group.first(where: { $0.language == language }) {
                    tracks.forEach { $0.isEnabled = false }
                    track.isEnabled = true
                }
            }
        }
        return true
    }

    func encode(with aCoder: NSCoder) {
        aCoder.encode(language, forKey: "SBQueueChangeSubtitleLanguageAction")
    }

    required init?(coder aDecoder: NSCoder) {
        guard let language = aDecoder.decodeObject(of: NSString.self, forKey: "SBQueueChangeSubtitleLanguageAction") as String?
            else { return nil }
        self.language = language
    }

    static var supportsSecureCoding: Bool { return true }
}

/// Compare file identities without relying on subtitle directory names or performing network lookups.
enum LocalSubtitleMatching {
    private struct Identity {
        let titles: Set<String>
        let year: Int?
        let season: Int?
        let episode: Int?
    }

    private static func capture(_ pattern: String, in value: String, group: Int = 1) -> Int? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)),
              let range = Range(match.range(at: group), in: value) else { return nil }
        return Int(value[range])
    }

    private static let episodePatterns = [
        #"\bs\d{1,2}[ ._-]*e(\d{1,3})(?!\d)"#,
        #"\b\d{1,2}x(\d{1,3})(?!\d)"#,
        #"\b(?:episode|ep|e)[ ._-]*(\d{1,3})(?!\d)"#,
        #"\bpart[ ._-]*(\d{1,3})[ ._-]*of[ ._-]*\d+\b"#
    ]

    private static func replacing(_ pattern: String, in value: String, with replacement: String = " ") -> String {
        value.replacingOccurrences(of: pattern, with: replacement, options: [.regularExpression, .caseInsensitive])
    }

    private static let languageSuffixPattern: String = {
        let locale = Locale(identifier: "en")
        let manager = MP42Languages.defaultManager
        var labels = ["sdh", "hi", "forced", "full", "subtitles", "subs", "fre", "ger", "chi", "dut"]
        for language in MP42Languages.practicalLanguages() {
            labels += [language.tag, language.name, manager.iso_639_2Code(forExtendedTag: language.tag)]
            if let name = locale.localizedString(forIdentifier: language.tag) { labels.append(name) }
        }
        let normalized = Set(labels.map {
            replacing(#"[^\p{L}\p{N}]+"#, in: $0.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: locale))
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter { !$0.isEmpty })
        let choices = normalized.sorted { $0.count > $1.count }.map(NSRegularExpression.escapedPattern(for:))
        return #"\s+(?:"# + choices.joined(separator: "|") + #")\s*$"#
    }()

    private static func titleKey(_ name: String, year: Int?, episodic: Bool) -> String {
        var value = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        // Keep possessives together: Hitchhiker's and Hitchhikers denote the same title.
        value = value.replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "’", with: "")
        for pattern in episodePatterns { value = replacing(pattern, in: value) }
        value = replacing(#"\b(?:season[ ._-]*\d{1,2}|mini[ ._-]*series)\b"#, in: value)
        if episodic { value = replacing(#"^\s*\d{1,3}[ ._-]+"#, in: value) }
        if let year { value = replacing("\\b\(year)\\b", in: value) }
        // Technical release suffixes do not identify the movie or episode.
        value = replacing(#"\b(?:\d{3,4}p|\d{3,4}i|blu[ ._-]?ray|bdrip|brrip|dvd(?:rip)?|web[ ._-]?(?:dl|rip)|h[ ._-]?26[45]|x26[45]|hevc|avc|remux|hdtv|aac|ac3|dts|flac)\b.*$"#, in: value)
        value = replacing(#"[^\p{L}\p{N}]+"#, in: value)
        return value.split(whereSeparator: \.isWhitespace).filter { $0 != "the" }.joined(separator: " ")
    }

    private static func identity(_ url: URL, title: String? = nil, year: Int? = nil, season: Int? = nil,
                                 episode: Int? = nil, subtitle: Bool) -> Identity {
        let stem = url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "_", with: " ")
        // A basename-only parse deliberately excludes potentially unrelated folder context.
        let parsed = RulesBasedFilenameParser.parseNew(url.lastPathComponent, originalFilename: url.lastPathComponent).first
        let fileEpisode = episodePatterns.lazy.compactMap { capture($0, in: stem) }.first
        let fileSeason = capture(#"\bs(\d{1,2})[ ._-]*e\d"#, in: stem)
            ?? capture(#"\b(\d{1,2})x\d{1,3}\b"#, in: stem)
            ?? capture(#"\bseason[ ._-]*(\d{1,2})\b"#, in: stem)
        let episode = episode ?? fileEpisode
        let base = titleKey(stem, year: parsed?.year, episodic: episode != nil)
        var titles: Set<String> = [base]
        if subtitle {
            // Keep intermediate keys so a title ending in a language word (Johnny English)
            // is not lost while removing suffixes such as English.en.SDH.
            var key = base
            for _ in 0..<4 {
                let trimmed = replacing(languageSuffixPattern, in: key).trimmingCharacters(in: .whitespacesAndNewlines)
                guard trimmed != key else { break }
                titles.insert(trimmed)
                key = trimmed
            }
        }
        if let title, !title.isEmpty {
            titles.insert(titleKey(title, year: nil, episodic: false))
        }
        titles.remove("")
        return Identity(titles: titles, year: year ?? parsed?.year, season: season ?? fileSeason, episode: episode)
    }

    /// Nil means insufficient identity evidence or an explicit year/episode conflict.
    static func score(video: URL, subtitle: URL, title: String? = nil, year: Int? = nil, season: Int? = nil, episode: Int? = nil) -> Int? {
        let target = identity(video, title: title, year: year, season: season, episode: episode, subtitle: false)
        let candidate = identity(subtitle, subtitle: true)
        if let year = target.year, let otherYear = candidate.year, year != otherYear { return nil }
        if let season = target.season, let otherSeason = candidate.season, season != otherSeason { return nil }
        // An exact sidecar basename in the same folder identifies this file,
        // even when episode coordinates are known only from embedded metadata.
        func normalizedStem(_ url: URL) -> String {
            let stem = url.deletingPathExtension().lastPathComponent
                .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            return replacing(#"[^\p{L}\p{N}]+"#, in: stem)
                .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        let exactVideoStem = normalizedStem(video)
        var subtitleStem = normalizedStem(subtitle)
        for _ in 0..<4 {
            let trimmed = replacing(languageSuffixPattern, in: subtitleStem).trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed != subtitleStem else { break }
            subtitleStem = trimmed
        }
        let isExactSidecar = !exactVideoStem.isEmpty && exactVideoStem == subtitleStem
            && video.deletingLastPathComponent().standardizedFileURL == subtitle.deletingLastPathComponent().standardizedFileURL
        if let targetEpisode = target.episode, let subtitleEpisode = candidate.episode,
           targetEpisode != subtitleEpisode { return nil }
        // A series title alone cannot establish which episode a subtitle belongs to.
        if target.episode != candidate.episode && !isExactSidecar { return nil }
        guard isExactSidecar || !target.titles.isDisjoint(with: candidate.titles) else { return nil }
        var score = 100
        if target.year != nil && target.year == candidate.year { score += 10 }
        if target.season != nil && target.season == candidate.season { score += 10 }
        if target.episode != nil { score += 20 }
        let videoStem = video.deletingPathExtension().lastPathComponent.lowercased()
        if subtitle.deletingPathExtension().lastPathComponent.lowercased().hasPrefix(videoStem) { score += 30 }
        return score
    }

    /// Without a known year/season, competing remakes or seasons cannot be settled by filename order.
    static func isAmbiguous(video: URL, subtitles: [URL], year: Int? = nil, season: Int? = nil) -> Bool {
        let target = identity(video, year: year, season: season, subtitle: false)
        let candidates = subtitles.map { identity($0, subtitle: true) }
        return (target.year == nil && Set(candidates.compactMap(\.year)).count > 1)
            || (target.season == nil && Set(candidates.compactMap(\.season)).count > 1)
    }

    static func formatPreference(_ fileExtension: String) -> Int {
        switch fileExtension.lowercased() {
        case "srt": return 3
        case "ass": return 2
        case "ssa": return 1
        default: return 0
        }
    }
}

/// Adds numbered chapter markers only when the source and online lookup have no chapters.
final class QueueDefaultChaptersAction: NSObject, QueueActionProtocol {
    let intervalMinutes: Int

    init(intervalMinutes: Int) {
        self.intervalMinutes = intervalMinutes
    }

    var type: QueueActionType { .pre }
    var localizedDescription: String { NSLocalizedString("Adding default chapters", comment: "Action localized description") }
    override var description: String { NSLocalizedString("Add default chapters", comment: "Action description") }

    func runAction(_ item: QueueItem) -> Bool {
        guard let file = item.mp4File,
              file.chapters?.chapters.isEmpty != false else { return false }

        let track = MP42ChapterTrack()
        let interval = intervalMinutes * 60 * 1000
        guard interval > 0 else { return false }
        for (index, timestamp) in stride(from: 0, to: file.duration, by: interval).enumerated() {
            track.addChapter("Chapter \(index + 1)", timestamp: UInt64(timestamp))
        }
        guard !track.chapters.isEmpty else { return false }
        file.addTrack(track)
        item.chapterNameQuality = .medium
        return true
    }

    func encode(with aCoder: NSCoder) {
        aCoder.encode(intervalMinutes, forKey: "intervalMinutes")
    }

    required init?(coder aDecoder: NSCoder) {
        intervalMinutes = aDecoder.decodeInteger(forKey: "intervalMinutes")
    }

    static var supportsSecureCoding: Bool { true }
}
