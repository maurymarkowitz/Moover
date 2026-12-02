//
//  MP42FileAdditions.swift
//  Moover
//
//  Created by Damiano Galassi on 09/10/2017.
//

import Foundation
import MP42Foundation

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

    static func applySaveOption(to options: inout [String: Any]) {
        if Prefs.forceHvc1 {
            options[MP42ForceHvc1] = true
        }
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
    }

    static func plan(for track: MP42AudioTrack) -> TrackPlan {
        let inputFormat = track.formatSummary
        let isSupported = isTrackMuxable(track.format) || trackNeedConversion(track.format)
        var outputFormats = [inputFormat]
        var requiresConversion = false

        if track.format == kMP42AudioCodecType_AC3 ||
            track.format == kMP42AudioCodecType_EnhancedAC3 {
            if Prefs.audioConvertAC3 {
                if Prefs.audioKeepAC3 && track.fallbackTrack == nil {
                    outputFormats = [inputFormat, "AAC"]
                } else {
                    outputFormats = ["AAC"]
                }
                requiresConversion = true
            }
        } else if track.format == kMP42AudioCodecType_DTS, Prefs.audioConvertDts {
            switch Prefs.audioDtsOptions {
            case 1:
                outputFormats = ["AC-3", "AAC"]
                requiresConversion = true
            case 2:
                outputFormats = [inputFormat, "AAC"]
                requiresConversion = true
            default:
                outputFormats = ["AAC"]
                requiresConversion = true
            }
        }

        if trackNeedConversion(track.format) {
            outputFormats = ["AAC"]
            requiresConversion = true
        }

        return TrackPlan(
            outputFormats: outputFormats,
            requiresConversion: requiresConversion,
            isSupported: isSupported
        )
    }

    static func configure(track: MP42AudioTrack, in mp4: MP42File) {
        var conversionNeeded = false
        let bitrate = Prefs.audioBitrate
        let drc = Prefs.audioDRC
        let mixdown = MP42AudioMixdown(Prefs.audioMixdown)

        if track.format == kMP42AudioCodecType_AC3 ||
            track.format == kMP42AudioCodecType_EnhancedAC3 {
            if Prefs.audioConvertAC3 {
                if Prefs.audioKeepAC3 && track.fallbackTrack == nil {
                    let copy = track.copy() as! MP42AudioTrack
                    let settings = MP42AudioConversionSettings(format: kMP42AudioCodecType_MPEG4AAC, bitRate: bitrate, mixDown: mixdown, drc: drc)
                    copy.conversionSettings = settings
                    track.fallbackTrack = copy
                    track.isEnabled = false
                    mp4.addTrack(copy)
                } else {
                    conversionNeeded = true
                }
            }
        } else if track.format == kMP42AudioCodecType_DTS, Prefs.audioConvertDts {
            switch Prefs.audioDtsOptions {
            case 1:
                let copy = track.copy() as! MP42AudioTrack
                let settings = MP42AudioConversionSettings(format: kMP42AudioCodecType_MPEG4AAC, bitRate: bitrate, mixDown: mixdown, drc: drc)
                copy.conversionSettings = settings
                track.fallbackTrack = copy
                track.isEnabled = false
                track.conversionSettings = MP42AudioConversionSettings(format: kMP42AudioCodecType_AC3, bitRate: 640, mixDown: kMP42AudioMixdown_None, drc: drc)
                mp4.addTrack(copy)
            case 2:
                let copy = track.copy() as! MP42AudioTrack
                let settings = MP42AudioConversionSettings(format: kMP42AudioCodecType_MPEG4AAC, bitRate: bitrate, mixDown: mixdown, drc: drc)
                copy.conversionSettings = settings
                track.fallbackTrack = copy
                track.isEnabled = false
                mp4.addTrack(copy)
            default:
                conversionNeeded = true
            }
        }

        if trackNeedConversion(track.format) || conversionNeeded {
            track.conversionSettings = MP42AudioConversionSettings(
                format: kMP42AudioCodecType_MPEG4AAC,
                bitRate: bitrate,
                mixDown: mixdown,
                drc: drc
            )
        }
    }
}

enum SubtitleFormatPolicy {
    struct TrackPlan {
        let outputFormat: String
        let requiresConversion: Bool
        let isSupported: Bool
    }

    static func plan(for track: MP42SubtitleTrack) -> TrackPlan {
        let requiresConversion = (track.format == kMP42SubtitleCodecType_VobSub && Prefs.subtitleConvertBitmap) ||
            trackNeedConversion(track.format)
        return TrackPlan(
            outputFormat: requiresConversion ? "Tx3g" : track.formatSummary,
            requiresConversion: requiresConversion,
            isSupported: isTrackMuxable(track.format) || trackNeedConversion(track.format)
        )
    }

    static func configure(track: MP42SubtitleTrack) {
        if (track.format == kMP42SubtitleCodecType_VobSub && Prefs.subtitleConvertBitmap) ||
            trackNeedConversion(track.format) {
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
        for track in tracks(withMediaType: kMP42MediaType_Video) as! [MP42VideoTrack] {
            if (track.width > 1920 && track.height > 1088) {
                return Prefs.set4KHDVideoMetadata ? .hd4k : nil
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
        guard let mediaKindValue = metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyMediaKind).first?.numberValue?.intValue,
              let mediaKind = MediaKind(rawValue: mediaKindValue)
            else { return nil }

        let format = outputNameFormat(mediaKind: mediaKind)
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
