//
//  MP42FileAdditions.swift
//  Moover
//
//  Created by Damiano Galassi on 09/10/2017.
//

import Foundation
import MP42Foundation
import ObjectiveC

private extension String {
    func condensingWhitespace() -> String {
        return self.components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}

enum VideoFormatPolicy {
    static func preferredFormat(for sourceFormat: UInt32, forceHvc1: Bool = Prefs.forceHvc1) -> UInt32 {
        guard forceHvc1 else { return sourceFormat }

        switch sourceFormat {
        case kMP42VideoCodecType_HEVC_PSinBitstream:
            return kMP42VideoCodecType_HEVC
        case kMP42VideoCodecType_DolbyVisionHEVC_PSinBitstream:
            return kMP42VideoCodecType_DolbyVisionHEVC
        default:
            return sourceFormat
        }
    }

    static func applySaveOption(to options: inout [String: Any], forceHvc1: Bool = Prefs.forceHvc1) {
        options[MP42ForceHvc1] = forceHvc1
    }

    static func displayName(for format: UInt32, fallback: String) -> String {
        switch format {
        case kMP42VideoCodecType_HEVC: return "HEVC (hvc1)"
        case kMP42VideoCodecType_HEVC_PSinBitstream: return "HEVC (hev1)"
        case kMP42VideoCodecType_DolbyVisionHEVC: return "Dolby Vision HEVC (hvc1)"
        case kMP42VideoCodecType_DolbyVisionHEVC_PSinBitstream: return "Dolby Vision HEVC (hev1)"
        default: return fallback
        }
    }
}

enum AudioFormatPolicy {
    struct TrackPlan {
        let outputFormats: [String]
        let requiresConversion: Bool
        let isSupported: Bool
        let tooltip: String
    }

    static func plan(for track: MP42AudioTrack, settings: QueueAudioPreferencesSnapshot = .current) -> TrackPlan {
        let inputFormat = track.formatSummary
        let isSupported = isTrackMuxable(track.format) || trackNeedConversion(track.format)
        if track.fallbackTrack != nil && isTrackMuxable(track.format) {
            return TrackPlan(outputFormats: [inputFormat], requiresConversion: false, isSupported: isSupported,
                             tooltip: "\(inputFormat) audio and its existing fallback will be kept.")
        }
        var outputFormats = [inputFormat]
        var requiresConversion = false
        var keepsOriginal = false

        if track.format == kMP42AudioCodecType_AC3 ||
            track.format == kMP42AudioCodecType_EnhancedAC3 {
            if settings.convertAC3 {
                if settings.keepAC3 && track.fallbackTrack == nil {
                    outputFormats = [inputFormat, "AAC"]
                    keepsOriginal = true
                } else {
                    outputFormats = ["AAC"]
                }
                requiresConversion = true
            }
        } else if track.format == kMP42AudioCodecType_DTS, settings.convertDts {
            switch settings.dtsOptions {
            case 1:
                outputFormats = ["AC-3", "AAC"]
                requiresConversion = true
            case 2:
                outputFormats = [inputFormat, "AAC"]
                keepsOriginal = true
                requiresConversion = true
            default:
                outputFormats = ["AAC"]
                requiresConversion = true
            }
        }

        if trackNeedConversion(track.format) {
            keepsOriginal = false
            outputFormats = ["AAC"]
            requiresConversion = true
        }

        let tooltip: String
        if !requiresConversion {
            tooltip = "\(inputFormat) audio: no conversion is needed."
        } else if keepsOriginal {
            tooltip = "The original \(inputFormat) audio track will be kept. An AAC copy will be added for playback compatibility."
        } else {
            tooltip = "The \(inputFormat) audio track will be converted to \(outputFormats.joined(separator: " and "))."
        }

        return TrackPlan(
            outputFormats: outputFormats,
            requiresConversion: requiresConversion,
            isSupported: isSupported,
            tooltip: tooltip
        )
    }

    static func configure(track: MP42AudioTrack, in mp4: MP42File, settings: QueueAudioPreferencesSnapshot = .current) {
        var conversionNeeded = false
        let bitrate = settings.bitrate
        let drc = settings.drc
        let mixdown = MP42AudioMixdown(settings.mixdown)

        // Converting a track that already points to a fallback can invalidate
        // that relationship; leave it for explicit editing instead.
        if track.fallbackTrack != nil && isTrackMuxable(track.format) { return }

        func setConversion(_ conversion: MP42AudioConversionSettings, on audio: MP42AudioTrack) {
            let name = audio.name
            audio.conversionSettings = conversion
            if audio.name != name { audio.name = name }
        }

        if track.format == kMP42AudioCodecType_AC3 ||
            track.format == kMP42AudioCodecType_EnhancedAC3 {
            if settings.convertAC3 {
                if settings.keepAC3 && track.fallbackTrack == nil {
                    let copy = track.copy() as! MP42AudioTrack
                    copy.followsTrack = track.followsTrack
                    let settings = MP42AudioConversionSettings(format: kMP42AudioCodecType_MPEG4AAC, bitRate: bitrate, mixDown: mixdown, drc: drc)
                    setConversion(settings, on: copy)
                    track.fallbackTrack = copy
                    track.isEnabled = false
                    mp4.addTrack(copy)
                } else {
                    conversionNeeded = true
                }
            }
        } else if track.format == kMP42AudioCodecType_DTS, settings.convertDts {
            switch settings.dtsOptions {
            case 1:
                let copy = track.copy() as! MP42AudioTrack
                copy.followsTrack = track.followsTrack
                let settings = MP42AudioConversionSettings(format: kMP42AudioCodecType_MPEG4AAC, bitRate: bitrate, mixDown: mixdown, drc: drc)
                setConversion(settings, on: copy)
                track.fallbackTrack = copy
                track.isEnabled = false
                setConversion(MP42AudioConversionSettings(format: kMP42AudioCodecType_AC3, bitRate: 640, mixDown: kMP42AudioMixdown_None, drc: drc), on: track)
                mp4.addTrack(copy)
            case 2:
                let copy = track.copy() as! MP42AudioTrack
                copy.followsTrack = track.followsTrack
                let settings = MP42AudioConversionSettings(format: kMP42AudioCodecType_MPEG4AAC, bitRate: bitrate, mixDown: mixdown, drc: drc)
                setConversion(settings, on: copy)
                track.fallbackTrack = copy
                track.isEnabled = false
                mp4.addTrack(copy)
            default:
                conversionNeeded = true
            }
        }

        if trackNeedConversion(track.format) || conversionNeeded {
            setConversion(MP42AudioConversionSettings(
                format: kMP42AudioCodecType_MPEG4AAC,
                bitRate: bitrate,
                mixDown: mixdown,
                drc: drc
            ), on: track)
        }
    }
}

enum SubtitleFormatPolicy {
    struct TrackPlan {
        let outputFormat: String
        let requiresConversion: Bool
        let isSupported: Bool
    }

    static func plan(for track: MP42SubtitleTrack, convertVobSub: Bool = Prefs.subtitleConvertBitmap) -> TrackPlan {
        let requiresConversion = (track.format == kMP42SubtitleCodecType_VobSub && convertVobSub) ||
            trackNeedConversion(track.format)
        return TrackPlan(
            outputFormat: requiresConversion ? "Tx3g" : track.formatSummary,
            requiresConversion: requiresConversion,
            isSupported: isTrackMuxable(track.format) || trackNeedConversion(track.format)
        )
    }

    /// Stage originals first; OCR is reconciled after text/local/online selections.
    static func addSourceTracks(_ sources: [MP42SubtitleTrack], to file: MP42File, sourcesAlreadyAdded: Bool = false,
                                convertVobSub: Bool = Prefs.subtitleConvertBitmap) {
        for track in sources {
            if track.format == kMP42SubtitleCodecType_VobSub {
                track.conversionSettings = nil
            } else {
                configure(track: track, convertVobSub: convertVobSub)
            }
            if !sourcesAlreadyAdded { file.addTrack(track) }
        }
    }

    static func configure(track: MP42SubtitleTrack, convertVobSub: Bool = Prefs.subtitleConvertBitmap) {
        if track.format == kMP42SubtitleCodecType_VobSub {
            track.conversionSettings = convertVobSub ? MP42ConversionSettings.subtitlesConversion() : nil
        } else if trackNeedConversion(track.format) {
            track.conversionSettings = MP42ConversionSettings.subtitlesConversion()
        }
    }
}

enum ContainerFormatPolicy {
    enum Readiness {
        case unchanged
        case simpleChange
        case fullRewrite
        case unavailable
    }

    enum SaveOperation {
        case updateInPlace
        case copyAndUpdate
        case importAndWrite
    }

    static func opensAsMP42Representation(typeIdentifier: String?) -> Bool {
        typeIdentifier == "com.apple.m4a-audio" ||
            typeIdentifier == "com.apple.m4v-video" ||
            typeIdentifier == "public.mpeg-4"
    }

    static func outputURL(for sourceURL: URL,
                          preferredFileType: String,
                          destination: URL?,
                          isMPEG4Movie: Bool) -> URL {
        if let destination {
            return destination.appendingPathComponent(sourceURL.lastPathComponent)
                .deletingPathExtension()
                .appendingPathExtension(preferredFileType)
        } else if isMPEG4Movie {
            return sourceURL
        } else {
            return sourceURL.deletingPathExtension().appendingPathExtension(preferredFileType)
        }
    }

    static func saveOperation(sourceURL: URL, destinationURL: URL, hasFileRepresentation: Bool) -> SaveOperation {
        let sourcePath = sourceURL.standardizedFileURL
        let destinationPath = destinationURL.standardizedFileURL
        if sourcePath == destinationPath && hasFileRepresentation {
            return .updateInPlace
        } else if hasFileRepresentation {
            return .copyAndUpdate
        } else {
            return .importAndWrite
        }
    }

    static func readiness(isMP42Representation: Bool,
                          hasConvertibleTracks: Bool,
                          sourceURL: URL,
                          destinationURL: URL) -> Readiness {
        guard hasConvertibleTracks else { return .unavailable }
        guard !isMP42Representation else {
            return sourceURL.pathExtension.caseInsensitiveCompare(destinationURL.pathExtension) == .orderedSame
                ? .unchanged
                : .simpleChange
        }
        return .fullRewrite
    }
}

extension MP42File {

    enum TrackHDType : Int {
        case hd720p = 1
        case hd1080p = 2
        case hd4k = 3
    }

    var hdType: TrackHDType? {
        hdType(include4KVideoMetadata: Prefs.set4KHDVideoMetadata)
    }

    func hdType(include4KVideoMetadata: Bool) -> TrackHDType? {
        for track in tracks(withMediaType: kMP42MediaType_Video) as! [MP42VideoTrack] {
            if (track.width > 1920 && track.height > 1088) {
                return include4KVideoMetadata ? .hd4k : nil
            } else if (track.width > 1280 || track.height > 720) && track.width <= 1920 && track.height <= 1088 {
                return .hd1080p
            } else if track.width >= 960 && track.height >= 720 || track.width >= 1280 {
                return .hd720p
            }
        }
        return nil
    }

    var firstSourceURL: URL? { tracks.lazy.compactMap { $0.url }.first }

    func extractSearchTerms(fallbackURL: URL?) -> MetadataSearchTerms {
        if let tvShow = metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyTVShow).first?.stringValue,
            let season = metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyTVSeason).first?.numberValue?.intValue,
            let number = metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyTVEpisodeNumber).first?.numberValue?.intValue,
            let mediaKind = metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyMediaKind).first?.numberValue?.intValue,
            mediaKind == MediaKind.tvShow.rawValue {
            return MetadataSearchTerms.tvShow(seriesName: tvShow, season: season, episode: number, year: nil)
        }
        else if let title = metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyName).first?.stringValue,
            let _ = metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyReleaseDate).first?.stringValue,
            let mediaKind = metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyMediaKind).first?.numberValue?.intValue,
            mediaKind == MediaKind.movie.rawValue {
            return MetadataSearchTerms.movie(title: title)
        }
        else if let url = firstSourceURL ?? fallbackURL {
            let candidates = MetadataParser.parseCandidates(url.deletingPathExtension().lastPathComponent, contextURL: url)
            let parsed = MetadataParser.bestSearchTerms(from: candidates)

            switch parsed {
            case .none:
                let title = url.deletingPathExtension().lastPathComponent
                return MetadataSearchTerms.movie(title: title)

            case .tvShow, .movie:
                return parsed
            }
        }
        return MetadataSearchTerms.none
    }

    private func outputNameFormat(mediaKind: MediaKind) -> [Token] {
        switch mediaKind {
        case .tvShow:
            return MetadataPrefs.tvShowFormatTokens
        case .movie:
            return MetadataPrefs.movieFormatTokens
        }
    }

    // MARK: File name

    func preferredFileName() -> String? {
        if let mediaKindValue = metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyMediaKind).first?.numberValue?.intValue,
            let mediaKind = MediaKind(rawValue: mediaKindValue),
            (mediaKind == .tvShow && MetadataPrefs.setTVShowFormat) ||
                (mediaKind == .movie && MetadataPrefs.setMovieFormat),
            let name = formattedFileName() {
            return name
        } else {
            return tracks.compactMap { $0.url }.first?.deletingPathExtension().lastPathComponent
        }
    }

    func firstSourceDirectoryURL() -> URL? {
        return tracks.compactMap { $0.url }.first?.deletingLastPathComponent()
    }

    func formattedFileName() -> String? {
        formattedFileName(movieFormatTokens: MetadataPrefs.movieFormatTokens,
                          tvShowFormatTokens: MetadataPrefs.tvShowFormatTokens)
    }

    func formattedFileName(movieFormatTokens: [Token], tvShowFormatTokens: [Token]) -> String? {
        guard let mediaKindValue = metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyMediaKind).first?.numberValue?.intValue,
              let mediaKind = MediaKind(rawValue: mediaKindValue)
            else { return nil }

        let format = mediaKind == .tvShow ? tvShowFormatTokens : movieFormatTokens
        let separators = CharacterSet(charactersIn: "{}")
        var name = ""

        for token in format {
            if token.isPlaceholder {
                let trimmedToken = token.text.trimmingCharacters(in: separators)
                let metadataItems = metadata.metadataItemsFiltered(byIdentifier: trimmedToken)

                if let item = metadataItems.first {
                    name.append(token.format(metadataItem: item))
                }
            } else {
                name.append(token.text)
            }
        }

        name = name.replacingOccurrences(of: ":", with: "").replacingOccurrences(of: "/", with: "-").condensingWhitespace()

        return name.isEmpty ? nil : name
    }
}

extension MP42AudioTrack {

    var outputChannels: UInt32 {
        if let cs = conversionSettings as? MP42AudioConversionSettings {
            if cs.mixDown == kMP42AudioMixdown_Mono || channels == 1 {
                return 1
            } else if cs.mixDown == kMP42AudioMixdown_None {
                return channels
            } else {
                return 2
            }
        } else {
            return channels
        }
    }

    var prettyTrackName: String {
        let channelCount = outputChannels

        // Use channel count to determine track name
        if channelCount == 1 {
            return NSLocalizedString("Mono Audio", comment: "")
        } else if channelCount == 2 {
            return NSLocalizedString("Stereo Audio", comment: "")
        } else {
            return NSLocalizedString("Surround Audio", comment: "")
        }
    }
}

/// Owns imported subtitle sources for exactly as long as the working file needs them.
/// The archived track references let queue restoration replace temporary imports safely.
final class QueueSubtitleWorkingState: NSObject, NSSecureCoding {
    static var supportsSecureCoding: Bool { true }
    var resources: [UUID: QueueSubtitleImportResource] = [:]
    var managedTracks: [MP42Track] = []
    var localTracks: [MP42Track] = []
    var localImporters: [MP42FileImporter] = []
    var removedVobSub: [MP42Track] = []
    var vobSubOriginals: [MP42Track] = []
    var vobSubGenerated: [MP42Track] = []
    // Keep inactive OCR tracks while conversion is off so their edits can return.
    var inactiveVobSubOriginals: [MP42Track] = []
    var inactiveVobSubGenerated: [MP42Track] = []
    var deletedVobSubOriginals: [MP42Track] = []
    var vobSubOriginalEnabled: [Bool] = []
    var removedOriginals: [MP42Track] = []
    var removedPositions: [Int] = []
    // References displaced by reversible subtitle removal.
    var removedLinkOwners: [MP42Track] = []
    var removedLinkTargets: [MP42Track] = []
    var policy: SubtitleSavePolicy?
    var needsRestoration = false
    var archivedSelectionIDs: [UUID] = []
    var archivedTrackCounts: [Int] = []

    override init() { super.init() }

    func encode(with coder: NSCoder) {
        let ids = resources.keys.sorted { $0.uuidString < $1.uuidString }
        coder.encode(ids.map(\.uuidString), forKey: "selectionIDs")
        coder.encode(ids.map { resources[$0]?.tracks.count ?? 0 }, forKey: "trackCounts")
        coder.encode(ids.flatMap { resources[$0]?.tracks ?? [] }, forKey: "managedTracks")
        coder.encode(removedVobSub, forKey: "removedVobSub")
        coder.encode(vobSubOriginals, forKey: "vobSubOriginals")
        coder.encode(vobSubGenerated, forKey: "vobSubGenerated")
        coder.encode(inactiveVobSubOriginals, forKey: "inactiveVobSubOriginals")
        coder.encode(inactiveVobSubGenerated, forKey: "inactiveVobSubGenerated")
        coder.encode(deletedVobSubOriginals, forKey: "deletedVobSubOriginals")
        coder.encode(vobSubOriginalEnabled, forKey: "vobSubOriginalEnabled")
        coder.encode(localTracks, forKey: "localTracks")
        coder.encode(removedOriginals, forKey: "removedOriginals")
        coder.encode(removedPositions, forKey: "removedPositions")
        coder.encode(removedLinkOwners, forKey: "removedLinkOwners")
        coder.encode(removedLinkTargets, forKey: "removedLinkTargets")
    }

    required init?(coder: NSCoder) {
        if coder.containsValue(forKey: "removedVobSub") {
            removedVobSub = coder.decodeObject(of: [NSArray.self, MP42Track.self], forKey: "removedVobSub") as? [MP42Track] ?? []
        }
        if coder.containsValue(forKey: "vobSubOriginals") {
            vobSubOriginals = coder.decodeObject(of: [NSArray.self, MP42Track.self], forKey: "vobSubOriginals") as? [MP42Track] ?? []
            vobSubGenerated = coder.decodeObject(of: [NSArray.self, MP42Track.self], forKey: "vobSubGenerated") as? [MP42Track] ?? []
            vobSubOriginalEnabled = (coder.decodeObject(of: [NSArray.self, NSNumber.self], forKey: "vobSubOriginalEnabled") as? [NSNumber])?.map(\.boolValue) ?? []
        }
        if coder.containsValue(forKey: "inactiveVobSubOriginals") {
            inactiveVobSubOriginals = coder.decodeObject(of: [NSArray.self, MP42Track.self], forKey: "inactiveVobSubOriginals") as? [MP42Track] ?? []
            inactiveVobSubGenerated = coder.decodeObject(of: [NSArray.self, MP42Track.self], forKey: "inactiveVobSubGenerated") as? [MP42Track] ?? []
        }
        if coder.containsValue(forKey: "deletedVobSubOriginals") {
            deletedVobSubOriginals = coder.decodeObject(of: [NSArray.self, MP42Track.self], forKey: "deletedVobSubOriginals") as? [MP42Track] ?? []
        }
        if coder.containsValue(forKey: "localTracks") {
            localTracks = coder.decodeObject(of: [NSArray.self, MP42Track.self], forKey: "localTracks") as? [MP42Track] ?? []
        }
        managedTracks = coder.decodeObject(of: [NSArray.self, MP42Track.self], forKey: "managedTracks") as? [MP42Track] ?? []
        removedOriginals = coder.decodeObject(of: [NSArray.self, MP42Track.self], forKey: "removedOriginals") as? [MP42Track] ?? []
        removedPositions = (coder.decodeObject(of: [NSArray.self, NSNumber.self], forKey: "removedPositions") as? [NSNumber])?.map(\.intValue) ?? []
        if coder.containsValue(forKey: "removedLinkOwners") {
            removedLinkOwners = coder.decodeObject(of: [NSArray.self, MP42Track.self], forKey: "removedLinkOwners") as? [MP42Track] ?? []
            removedLinkTargets = coder.decodeObject(of: [NSArray.self, MP42Track.self], forKey: "removedLinkTargets") as? [MP42Track] ?? []
        }
        archivedSelectionIDs = (coder.decodeObject(of: [NSArray.self, NSString.self], forKey: "selectionIDs") as? [String] ?? []).compactMap(UUID.init(uuidString:))
        archivedTrackCounts = (coder.decodeObject(of: [NSArray.self, NSNumber.self], forKey: "trackCounts") as? [NSNumber] ?? []).map(\.intValue)
        needsRestoration = true
        super.init()
    }
}

private var queueSubtitleWorkingStateKey: UInt8 = 0

extension MP42File {
    var queueSubtitleWorkingState: QueueSubtitleWorkingState? {
        get { objc_getAssociatedObject(self, &queueSubtitleWorkingStateKey) as? QueueSubtitleWorkingState }
        set { objc_setAssociatedObject(self, &queueSubtitleWorkingStateKey, newValue, .OBJC_ASSOCIATION_RETAIN_NONATOMIC) }
    }

    /// Apply selections to the working model, without writing the media file.
    /// Repeated calls preserve track edits and never import the same selection twice.
    func applyQueueSubtitles(_ selections: [PendingQueueSubtitle], policy: SubtitleSavePolicy?,
                             reactivating: Set<UUID> = []) throws {
        let state = queueSubtitleWorkingState ?? QueueSubtitleWorkingState()
        if reactivating.isEmpty, !state.needsRestoration, state.policy == policy,
           Set(state.resources.keys) == Set(selections.map(\.id)) { return }

        // Validate every new source before changing the model.
        var imported: [UUID: QueueSubtitleImportResource] = [:]
        for subtitle in selections where state.resources[subtitle.id] == nil || reactivating.contains(subtitle.id) {
            let resource = try subtitle.makeImportResource()
            for track in resource.tracks {
                SubtitleFormatPolicy.configure(track: track, convertVobSub: policy?.useVobSub ?? Prefs.subtitleConvertBitmap)
            }
            imported[subtitle.id] = resource
        }
        queueSubtitleWorkingState = state
        for id in reactivating {
            state.resources.removeValue(forKey: id)
        }
        // Reuse generated tracks so edits made in the full editor survive
        // changes to unrelated subtitle selection or retention options.
        var previousGenerated: [ObjectIdentifier: (original: MP42Track, generated: MP42SubtitleTrack)] = [:]
        for (original, generated) in zip(state.inactiveVobSubOriginals, state.inactiveVobSubGenerated) {
            guard let generated = generated as? MP42SubtitleTrack else { continue }
            previousGenerated[ObjectIdentifier(original)] = (original, generated)
        }
        for (original, generated) in zip(state.vobSubOriginals, state.vobSubGenerated) {
            guard let generated = generated as? MP42SubtitleTrack else { continue }
            if tracks.contains(where: { $0 === generated }) {
                previousGenerated[ObjectIdentifier(original)] = (original, generated)
            } else if !state.deletedVobSubOriginals.contains(where: { $0 === original }) {
                // A track removed in the full editor must not reappear during preparation.
                state.deletedVobSubOriginals.append(original)
            }
        }
        let generatedToRemove = state.vobSubGenerated.filter { generated in tracks.contains { $0 === generated } }
        preserveSubtitleLinks(affected: generatedToRemove, replacements: [:], in: state)
        removeTracks(generatedToRemove)
        for (index, original) in state.vobSubOriginals.enumerated() {
            if index < state.vobSubOriginalEnabled.count { original.isEnabled = state.vobSubOriginalEnabled[index] }
            let isRemovedLocal = state.localTracks.contains { $0 === original } && policy?.searchLocalFiles == false
            if !isRemovedLocal && !tracks.contains(where: { $0 === original }) { addTrack(original) }
        }
        for original in state.removedVobSub where !tracks.contains(where: { $0 === original }) {
            addTrack(original)
        }
        state.removedVobSub = []
        state.vobSubOriginals = []
        state.vobSubGenerated = []
        state.vobSubOriginalEnabled = []
        var restoredPositions: [ObjectIdentifier: Int] = [:]
        var restoredTracks: [ObjectIdentifier: MP42Track] = [:]
        let isRestoring = state.needsRestoration
        if isRestoring {
            var offset = 0
            for (id, count) in zip(state.archivedSelectionIDs, state.archivedTrackCounts) {
                let end = min(offset + max(0, count), state.managedTracks.count)
                guard offset <= end else { continue }
                let archived = Array(state.managedTracks[offset..<end])
                offset = end
                guard let resource = imported[id] else { continue }
                if reactivating.contains(id) { continue }
                var retained: [MP42SubtitleTrack] = []
                for (old, replacement) in zip(archived, resource.tracks) {
                    // Preserve both edits and explicit deletions made in the track editor.
                    guard let position = tracks.firstIndex(where: { $0 === old }) else { continue }
                    replacement.name = old.name
                    replacement.language = old.language
                    replacement.isEnabled = old.isEnabled
                    replacement.alternateGroup = old.alternateGroup
                    replacement.startOffset = old.startOffset
                    replacement.conversionSettings = old.conversionSettings
                    replacement.mediaCharacteristicTags = old.mediaCharacteristicTags
                    retained.append(replacement)
                    restoredTracks[ObjectIdentifier(old)] = replacement
                    restoredPositions[ObjectIdentifier(replacement)] = position
                }
                resource.tracks = retained
            }
            let oldManagedTracks = state.managedTracks.filter { track in tracks.contains { $0 === track } }
            let retainedManagedTracks = oldManagedTracks.filter { restoredTracks[ObjectIdentifier($0)] != nil }
            preserveSubtitleLinks(affected: retainedManagedTracks, replacements: restoredTracks, in: state)
            removeTracks(oldManagedTracks)
            state.managedTracks = []
            state.needsRestoration = false
        }
        let wantedIDs = Set(selections.map(\.id))
        for id in Array(state.resources.keys) where !wantedIDs.contains(id) {
            if let resource = state.resources.removeValue(forKey: id) {
                removeTracks(resource.tracks.filter { track in tracks.contains { $0 === track } })
            }
        }

        // Restore originals whose removal was deselected. Add copies so MP42's
        // deletion bookkeeping retains the original track IDs for the eventual save.
        for index in state.removedOriginals.indices.reversed() {
            let track = state.removedOriginals[index]
            if policy?.removes(language: track.language) != true {
                addTrack(track)
                if let current = tracks.firstIndex(where: { $0 === track }) {
                    moveTrack(at: UInt(current), to: UInt(min(state.removedPositions[index], tracks.count - 1)))
                }
                state.removedOriginals.remove(at: index)
                state.removedPositions.remove(at: index)
            }
        }
        let managed = Set(state.resources.values.flatMap(\.tracks).map(ObjectIdentifier.init))
        let originalsToRemove = tracks.enumerated().filter {
            guard $0.element is MP42SubtitleTrack, !managed.contains(ObjectIdentifier($0.element)) else { return false }
            let track = $0.element
            if state.localTracks.contains(where: { $0 === track }) {
                return policy?.retainsLocal(language: track.language) != true
            }
            return policy?.removes(language: track.language) == true
        }
        var removalCopies: [ObjectIdentifier: MP42Track] = [:]
        for (position, track) in originalsToRemove {
            if let backup = track.copy() as? MP42Track {
                removalCopies[ObjectIdentifier(track)] = backup
                // The reversible copy must retain its local-source identity.
                if let localIndex = state.localTracks.firstIndex(where: { $0 === track }) {
                    state.localTracks[localIndex] = backup
                }
                state.removedOriginals.append(backup)
                state.removedPositions.append(position)
            }
        }
        preserveSubtitleLinks(affected: originalsToRemove.map(\.element), replacements: removalCopies, in: state)
        removeTracks(originalsToRemove.map(\.element))

        if !isRestoring, let policy, state.policy != policy || selections.contains(where: { imported[$0.id] != nil && SubtitleSavePolicy.normalized($0.language) == SubtitleSavePolicy.normalized(policy.mainLanguage) }),
           let main = selections.first(where: { SubtitleSavePolicy.normalized($0.language) == SubtitleSavePolicy.normalized(policy.mainLanguage) }) {
            for track in tracks where track is MP42SubtitleTrack { track.isEnabled = false }
            if let existing = state.resources[main.id]?.tracks.first,
               tracks.contains(where: { $0 === existing }) { existing.isEnabled = true }
        }
        var hasEnabled = tracks.contains { $0 is MP42SubtitleTrack && $0.isEnabled }
        for subtitle in selections {
            guard let resource = imported[subtitle.id] else { continue }
            for track in resource.tracks {
                let main = policy.map { SubtitleSavePolicy.normalized(subtitle.language) == SubtitleSavePolicy.normalized($0.mainLanguage) } ?? true
                if !isRestoring || reactivating.contains(subtitle.id) { track.isEnabled = !hasEnabled && main }
                hasEnabled = hasEnabled || track.isEnabled
                addTrack(track)
                if let position = restoredPositions[ObjectIdentifier(track)],
                   let current = tracks.firstIndex(where: { $0 === track }) {
                    moveTrack(at: UInt(current), to: UInt(min(position, tracks.count - 1)))
                }
            }
            state.resources[subtitle.id] = resource
        }
        state.managedTracks = selections.flatMap { state.resources[$0.id]?.tracks ?? [] }
        reconcileVobSub(in: state, policy: policy,
                        previousGenerated: previousGenerated.mapValues(\.generated))
        let activeOriginals = Set(state.vobSubOriginals.map(ObjectIdentifier.init))
        let inactive = previousGenerated.values.filter { !activeOriginals.contains(ObjectIdentifier($0.original)) }
        state.inactiveVobSubOriginals = inactive.map(\.original)
        state.inactiveVobSubGenerated = inactive.map(\.generated)
        if policy?.removeAllVobSub ?? Prefs.subtitleRemoveAllVobSub {
            // OCR copies still report their source format until save; keep those tx3g outputs.
            let generated = Set(state.vobSubGenerated.map(ObjectIdentifier.init))
            let originals = tracks.filter {
                $0 is MP42SubtitleTrack && $0.format == kMP42SubtitleCodecType_VobSub &&
                !generated.contains(ObjectIdentifier($0))
            }
            let newlyRemoved = originals.filter { original in
                !state.removedVobSub.contains { $0 === original }
            }
            state.removedVobSub.append(contentsOf: newlyRemoved)
            preserveSubtitleLinks(affected: originals, replacements: [:], in: state)
            removeTracks(originals)
        }
        // Restore only links whose endpoints are back and whose owner has not
        // been assigned a different relationship while the target was absent.
        let linkCount = min(state.removedLinkOwners.count, state.removedLinkTargets.count)
        for index in (0..<linkCount).reversed() {
            let owner = state.removedLinkOwners[index]
            let target = state.removedLinkTargets[index]
            guard tracks.contains(where: { $0 === owner }),
                  tracks.contains(where: { $0 === target }) else { continue }
            if let audio = owner as? MP42AudioTrack {
                if audio.followsTrack == nil { audio.followsTrack = target }
            } else if let subtitle = owner as? MP42SubtitleTrack {
                if subtitle.forcedTrack == nil { subtitle.forcedTrack = target }
            }
            state.removedLinkOwners.remove(at: index)
            state.removedLinkTargets.remove(at: index)
        }
        state.policy = policy
    }

    private func preserveSubtitleLinks(affected: [MP42Track], replacements: [ObjectIdentifier: MP42Track],
                                       in state: QueueSubtitleWorkingState) {
        guard !affected.isEmpty else { return }
        let affectedIDs = Set(affected.map(ObjectIdentifier.init))
        for index in state.removedLinkOwners.indices {
            let owner = state.removedLinkOwners[index]
            state.removedLinkOwners[index] = replacements[ObjectIdentifier(owner)] ?? owner
        }
        for index in state.removedLinkTargets.indices {
            let target = state.removedLinkTargets[index]
            state.removedLinkTargets[index] = replacements[ObjectIdentifier(target)] ?? target
        }
        for owner in tracks {
            let target: MP42Track?
            if let audio = owner as? MP42AudioTrack {
                target = audio.followsTrack
            } else if let subtitle = owner as? MP42SubtitleTrack {
                target = subtitle.forcedTrack
            } else {
                target = nil
            }
            guard let target,
                  affectedIDs.contains(ObjectIdentifier(owner)) || affectedIDs.contains(ObjectIdentifier(target)) else { continue }
            let savedOwner = replacements[ObjectIdentifier(owner)] ?? owner
            let savedTarget = replacements[ObjectIdentifier(target)] ?? target
            if !zip(state.removedLinkOwners, state.removedLinkTargets).contains(where: { $0.0 === savedOwner && $0.1 === savedTarget }) {
                state.removedLinkOwners.append(savedOwner)
                state.removedLinkTargets.append(savedTarget)
            }
        }
    }

    private func reconcileVobSub(in state: QueueSubtitleWorkingState, policy: SubtitleSavePolicy?,
                                 previousGenerated: [ObjectIdentifier: MP42SubtitleTrack]) {
        guard policy?.useVobSub ?? Prefs.subtitleConvertBitmap else { return }
        let selected = policy?.languages ?? QueueSubtitleSettings.load().selectedLanguages
        var textLanguages = tracks.compactMap { $0 as? MP42SubtitleTrack }
            .filter { $0.format != kMP42SubtitleCodecType_VobSub && $0.format != kMP42SubtitleCodecType_PGS }
            .map(\.language)
        let originals = tracks.compactMap { $0 as? MP42SubtitleTrack }
            .filter { $0.format == kMP42SubtitleCodecType_VobSub }
        for original in originals {
            let key = ObjectIdentifier(original)
            if state.deletedVobSubOriginals.contains(where: { $0 === original }) {
                if !(policy?.keepVobSub ?? Prefs.subtitleKeepVobSub) {
                    state.removedVobSub.append(original)
                    preserveSubtitleLinks(affected: [original], replacements: [:], in: state)
                    removeTracks([original])
                }
                continue
            }
            guard selected.contains(where: { SubtitleSourceSummary.matches(original.language, $0) }),
                  !textLanguages.contains(where: { SubtitleSourceSummary.matches($0, original.language) }),
                  let text = previousGenerated[key] ?? (original.copy() as? MP42SubtitleTrack) else { continue }
            state.vobSubOriginals.append(original)
            state.vobSubOriginalEnabled.append(original.isEnabled)
            if previousGenerated[key] == nil {
                text.conversionSettings = MP42ConversionSettings.subtitlesConversion()
                text.name = SubtitleSourceSummary.languageName(original.language) + " subtitles"
            }
            original.isEnabled = false
            addTrack(text)
            state.vobSubGenerated.append(text)
            textLanguages.append(original.language)
            if !(policy?.keepVobSub ?? Prefs.subtitleKeepVobSub) {
                preserveSubtitleLinks(affected: [original], replacements: [:], in: state)
                removeTracks([original])
            }
        }
    }
}

/// Writes a separate working copy and commits it only after validation.
/// The editor's model remains usable when writing or cancellation fails.
enum ProtectedMediaSave {
    static func sameFile(_ first: URL, _ second: URL) -> Bool {
        if first.resolvingSymlinksInPath().standardizedFileURL == second.resolvingSymlinksInPath().standardizedFileURL { return true }
        guard let a = try? FileManager.default.attributesOfItem(atPath: first.path),
              let b = try? FileManager.default.attributesOfItem(atPath: second.path) else { return false }
        guard let firstVolume = a[.systemNumber] as? NSNumber,
              let secondVolume = b[.systemNumber] as? NSNumber,
              let firstID = a[.systemFileNumber] as? NSNumber,
              let secondID = b[.systemFileNumber] as? NSNumber else { return false }
        return firstVolume == secondVolume && firstID == secondID
    }

    private static func fingerprint(_ url: URL) throws -> NSDictionary? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular else {
            throw CocoaError(.fileWriteUnsupportedScheme)
        }
        return attributes.filter { [.systemNumber, .systemFileNumber, .size, .modificationDate].contains($0.key) } as NSDictionary
    }

    private static func applyQuickTimeFileAssociation(to url: URL, using manager: FileManager) throws {
        let fileType: String
        switch url.pathExtension.lowercased() {
        case "mp4", "mov": fileType = "MooV"
        case "m4v": fileType = "M4V "
        default: return
        }

        let typeCode = NSNumber(value: NSHFSTypeCodeFromFileType(fileType))
        let creatorCode = NSNumber(value: NSHFSTypeCodeFromFileType("TVOD"))
        try manager.setAttributes([.hfsTypeCode: typeCode, .hfsCreatorCode: creatorCode], ofItemAtPath: url.path)

        let attributes = try manager.attributesOfItem(atPath: url.path)
        guard (attributes[.hfsTypeCode] as? NSNumber) == typeCode,
              (attributes[.hfsCreatorCode] as? NSNumber) == creatorCode else {
            throw NSError(
                domain: "org.moover.MediaSave",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "Could not set the output file type and creator to QuickTime Player."]
            )
        }
    }

    static func save(_ file: MP42File, to requestedURL: URL, options: [String: Any],
                     isCancelled: @escaping () -> Bool = { false },
                     confirmOverwrite: (() -> Bool)? = nil) throws -> MP42File {
        let manager = FileManager.default
        let destination = requestedURL.resolvingSymlinksInPath().standardizedFileURL
        let original = try fingerprint(destination)
        if original != nil, let confirmOverwrite, !confirmOverwrite() {
            throw QueueItem.ProcessError.overwriteDeclined
        }
        if isCancelled() { throw CocoaError(.userCancelled) }
        // In-place edits also need room for a full staged copy now.
        if let capacity = try? destination.deletingLastPathComponent()
            .resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity,
           file.dataSize > capacity {
            throw QueueItem.ProcessError.outOfDiskSpace
        }
        let directory = destination.deletingLastPathComponent()
            .appendingPathComponent(".Moover-save-" + UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: directory) }
        let stagedURL = directory.appendingPathComponent(destination.lastPathComponent)

        // Archive a copy so framework writes cannot mutate the editor's track state or URL.
        func archivedCopy() throws -> MP42File {
            let data = try NSKeyedArchiver.archivedData(withRootObject: file, requiringSecureCoding: true)
            guard let copy = try NSKeyedUnarchiver.unarchivedObject(ofClass: MP42File.self, from: data) else {
                throw CocoaError(.fileWriteUnknown)
            }
            return copy
        }
        if let track = file.tracks.first(where: { $0.conversionSettings?.format == 0 }) {
            throw NSError(
                domain: "org.moover.MediaSave",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "The output format for track \\(track.name) is missing. Reconfigure the track before saving."]
            )
        }
        var working = try archivedCopy()
        // The framework's sandbox encoder can clear an already cached file bookmark.
        // Re-encoding regenerates it; never write a represented file without its source URL.
        if file.hasFileRepresentation && working.url == nil { working = try archivedCopy() }
        guard !file.hasFileRepresentation || working.url != nil else { throw CocoaError(.fileReadUnknown) }
        working.progressHandler = { [weak working] progress in
            file.progressHandler?(progress)
            if isCancelled() { working?.cancel() }
        }
        defer { working.progressHandler = nil }
        try working.write(to: stagedURL, options: options)
        if isCancelled() { throw CocoaError(.userCancelled) }
        let validated = try MP42File(url: stagedURL)
        try applyQuickTimeFileAssociation(to: stagedURL, using: manager)
        guard validated.tracks.count >= file.tracks.count else { throw CocoaError(.fileWriteUnknown) }
        // Never replace a file that appeared or changed while the lengthy media write ran.
        let current = try fingerprint(destination)
        guard current == original else { throw CocoaError(.fileWriteFileExists) }
        if isCancelled() { throw CocoaError(.userCancelled) }
        let backupName = ".Moover-backup-" + UUID().uuidString + "." + destination.pathExtension
        let backupURL = destination.deletingLastPathComponent().appendingPathComponent(backupName)
        do {
            if original != nil {
                _ = try manager.replaceItemAt(destination, withItemAt: stagedURL,
                    backupItemName: backupName, options: .withoutDeletingBackupItem)
            } else {
                try manager.moveItem(at: stagedURL, to: destination)
            }
            // A fresh URL avoids retaining the old destination's cached file reference.
            let saved = try MP42File(url: URL(fileURLWithPath: requestedURL.path))
            if original != nil { try? manager.removeItem(at: backupURL) }
            return saved
        } catch {
            // Never clean up the recovery copy if replacement or reopening failed.
            if manager.fileExists(atPath: backupURL.path) {
                let originalError = error as NSError
                var info = originalError.userInfo
                info[NSLocalizedRecoverySuggestionErrorKey] = "The original file is preserved at \(backupURL.path)."
                throw NSError(domain: originalError.domain, code: originalError.code, userInfo: info)
            }
            throw error
        }
    }
}

extension MP42Metadata {
    /// Text view of a custom field. Binary and undecodable elements remain in freeformItems.
    func freeformStrings(name: String, namespace: String = "com.moover") -> [String] {
        freeformItems(forNamespace: namespace, name: name).flatMap { item in
            item.values.compactMap(\.stringValue)
        }
    }

    /// nil removes the key; an empty string is retained as a real text value.
    func setFreeformString(_ value: String?, name: String, namespace: String = "com.moover") {
        setFreeformValues(value.map { [MP42FreeformValue(string: $0)] } ?? [],
                          forNamespace: namespace, name: name)
    }
}

/// File-level freeform rows retain atom occurrence and value positions while editing.
struct FreeformMetadataRow {
    let itemIndex: Int
    let valueIndex: Int?
    let item: MP42FreeformItem

    static let fields: [(name: String, title: String)] = [
        ("ORIGINAL_FILENAME", "Original Filename"), ("CREATION_DATE", "Creation Date"), ("ENCODER_SETTINGS", "Encoding Settings"),
        ("RELEASE_GROUP", "Release Group"), ("PROVIDER", "Streaming Provider"),
        ("EDITION", "Edition"), ("RELEASE_REVISION", "Release Revision"),
        ("RELEASE_STATUS", "Release Status"), ("REMUX", "Remux"),
        ("HARDCODED_SUBTITLES", "Hardcoded Subtitles"), ("SOURCE", "Source Details"),
        ("DIRECTOR_OF_PHOTOGRAPHY", "Director of Photography"),
        ("TMDB_MEDIA_TYPE", "TMDB Media Type"), ("TVDB_SERIES_ID", "TVDB Series ID"),
        ("TVDB_EPISODE_ID", "TVDB Episode ID"), ("TVDB_MOVIE_ID", "TVDB Movie ID")
    ]

    static func rows(in metadata: MP42Metadata) -> [Self] {
        metadata.freeformItems.enumerated()
            .filter { _, item in
                !(item.namespaceName == "com.moover" && ["MKV_TAGS", "MKV_TAGS_EBML"].contains(item.name ?? ""))
            }
            .flatMap { index, item in
                item.values.isEmpty ? [Self(itemIndex: index, valueIndex: nil, item: item)] :
                    item.values.indices.map { Self(itemIndex: index, valueIndex: $0, item: item) }
            }
    }

    var isOriginalHash: Bool { item.namespaceName == "com.moover" && item.name == "ORIGINAL_HASH" }
    var isInternal: Bool {
        item.namespaceName == "com.moover" && ["MKV_TAGS", "MKV_TAGS_EBML", "QT_MOOV_META", "QT_UDTA_META", "QT_UDTA_ITEMS", "RELEASE_PROVENANCE", "RELEASE_SCHEMA_VERSION"].contains(item.name ?? "")
    }
    var value: MP42FreeformValue? { valueIndex.map { item.values[$0] } }
    var isEditable: Bool { !isOriginalHash && !isInternal && value?.stringValue != nil }
    var title: String {
        let name = item.name ?? "(unnamed)"
        let title = item.namespaceName == "com.moover" ?
            Self.fields.first(where: { $0.name == name })?.title ?? (isOriginalHash ? "Original hash" : name) : name
        return item.values.count > 1 ? "\(title) [\((valueIndex ?? 0) + 1)]" : title
    }
    var details: String { "----:\(item.namespaceName ?? "(no namespace)"):\(item.name ?? "(unnamed)")" }
    var displayValue: String {
        guard let value else { return "No data elements" }
        if isInternal { return "Preserved source data (\(value.data.count) bytes)" }
        return value.stringValue ?? "Binary data (\(value.data.count) bytes; type \(value.typeCode))"
    }

    func replaceText(_ text: String, in metadata: MP42Metadata) {
        guard isEditable, let valueIndex, let value else { return }
        var items = metadata.freeformItems
        guard items.indices.contains(itemIndex), items[itemIndex] === item else { return }
        var values = item.values
        values[valueIndex] = MP42FreeformValue(data: Data(text.utf8), typeCode: value.typeCode,
                                             typeSetIdentifier: value.typeSetIdentifier, locale: value.locale)
        items[itemIndex] = MP42FreeformItem(namespace: item.namespaceName, name: item.name, values: values)
        metadata.freeformItems = items
    }

    static func addText(name: String, namespace: String, value: String, appendValue: Bool = false, to metadata: MP42Metadata) throws {
        guard !name.isEmpty, !namespace.isEmpty, !name.contains("\0"), !namespace.contains("\0") else {
            throw NSError(domain: "MooverMetadata", code: 1, userInfo: [NSLocalizedDescriptionKey: "Enter a field name and namespace without null characters."])
        }
        guard MP42Metadata.canStoreFreeform(namespace: namespace, name: name) else {
            throw NSError(domain: "MooverMetadata", code: 2, userInfo: [NSLocalizedDescriptionKey: "This field is managed by the standard metadata editor. Add it from the standard field list."])
        }
        if let index = metadata.freeformItems.lastIndex(where: { $0.namespaceName == namespace && $0.name == name }) {
            guard appendValue else { return }
            // Preserve other atom occurrences and typed values when adding a repeated value.
            var items = metadata.freeformItems
            let item = items[index]
            guard !(namespace == "com.moover" && name == "ORIGINAL_HASH") else { return }
            items[index] = MP42FreeformItem(namespace: namespace, name: name, values: item.values + [MP42FreeformValue(string: value)])
            metadata.freeformItems = items
            return
        }
        metadata.setFreeformString(value, name: name, namespace: namespace)
    }
}
