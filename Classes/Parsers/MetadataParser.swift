// Shared metadata candidate model and parser coordinator.

import Foundation
import MP42Foundation

/// Opens a media file once and shares its parsed tracks and metadata with all
/// startup readers for the queue row.
final class QueueItemMediaRead: @unchecked Sendable {
    let mp42File: MP42File?
    let importer: MP42FileImporter?
    let metadata: MP42Metadata?
    let tracks: [MP42Track]
    let technicalMetadataSource: TechnicalMetadataSource
    let hasTruncatedNCLXColorAtom: Bool

    var chapterEntries: [(title: String, timestamp: UInt64)] {
        if let chapters = mp42File?.chapters?.chapters, !chapters.isEmpty {
            return chapters.map { (title: $0.title, timestamp: $0.timestamp) }
        }
        if let chapters = importer?.tracks.compactMap({ $0 as? MP42ChapterTrack }).first?.chapters,
           !chapters.isEmpty {
            return chapters.map { (title: $0.title, timestamp: $0.timestamp) }
        }
        return []
    }

    #if SB_SANDBOX
    private let securityToken: MP42SecurityAccessToken
    #endif

    init(url: URL) {
        #if SB_SANDBOX
        let securityToken = MP42SecurityAccessToken(object: url as NSURL)
        self.securityToken = securityToken
        #endif

        let typeIdentifier = try? url.resourceValues(forKeys: [.typeIdentifierKey]).typeIdentifier
        let isMP42Representation = ContainerFormatPolicy.opensAsMP42Representation(typeIdentifier: typeIdentifier)
        let colrDiagnostics = isMP42Representation ? Self.colrAtomDiagnostics(at: url) : ""
        hasTruncatedNCLXColorAtom = colrDiagnostics.contains("declaredSize=18, colorType=nclx")

        let directFile: MP42File?
        let fileImporter: MP42FileImporter?
        if isMP42Representation, !hasTruncatedNCLXColorAtom {
            do {
                directFile = try MP42File(url: url)
                fileImporter = nil
            } catch {
                directFile = nil
                fileImporter = try? MP42FileImporter(url: url)
                let nsError = error as NSError
                let details = "domain=\(nsError.domain), code=\(nsError.code), description=\(nsError.localizedDescription), userInfo=\(nsError.userInfo)"
                NSLog("[MP42 direct read failure] %@: %@; %@", url.path, details, colrDiagnostics)
            }
        } else {
            directFile = nil
            fileImporter = try? MP42FileImporter(url: url)
        }

        mp42File = directFile
        importer = fileImporter
        metadata = directFile?.metadata ?? fileImporter?.metadata
        tracks = directFile?.tracks ?? fileImporter?.tracks ?? []

        if directFile != nil {
            technicalMetadataSource = .mp42Atoms
        } else if url.pathExtension.caseInsensitiveCompare("mkv") == .orderedSame {
            technicalMetadataSource = .matroskaImporter
        } else if ContainerFormatPolicy.opensAsMP42Representation(typeIdentifier: typeIdentifier) {
            technicalMetadataSource = .avFoundationImporter
        } else {
            technicalMetadataSource = .mp42Importer
        }
    }

    private static func colrAtomDiagnostics(at url: URL) -> String {
        let maximumMoovSize: UInt64 = 64 * 1024 * 1024
        do {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            let fileSize = try handle.seekToEnd()
            var offset: UInt64 = 0

            while offset <= fileSize, fileSize - offset >= 8 {
                try handle.seek(toOffset: offset)
                guard let header = try handle.read(upToCount: 8), header.count == 8 else { break }
                let size32 = (UInt32(header[0]) << 24)
                    | (UInt32(header[1]) << 16)
                    | (UInt32(header[2]) << 8)
                    | UInt32(header[3])
                let atomType = String(bytes: header[4..<8], encoding: .ascii) ?? "????"
                var headerSize: UInt64 = 8
                var atomSize = UInt64(size32)

                if size32 == 1 {
                    guard let extendedSize = try handle.read(upToCount: 8), extendedSize.count == 8 else {
                        return "colr diagnostics unavailable: truncated extended atom header"
                    }
                    atomSize = extendedSize.reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
                    headerSize = 16
                } else if size32 == 0 {
                    atomSize = fileSize - offset
                }

                guard atomSize >= headerSize, atomSize <= fileSize - offset else {
                    return "colr diagnostics unavailable: invalid top-level atom size at offset \(offset)"
                }

                if atomType == "moov" {
                    guard atomSize <= maximumMoovSize, atomSize <= UInt64(Int.max) else {
                        return "colr diagnostics skipped: moov atom exceeds 64 MiB scan limit"
                    }
                    try handle.seek(toOffset: offset)
                    guard let moovData = try handle.read(upToCount: Int(atomSize)), moovData.count == Int(atomSize) else {
                        return "colr diagnostics unavailable: incomplete moov atom read"
                    }
                    return Self.colrAtomDiagnostics(in: moovData, fileOffset: offset)
                }

                offset += atomSize
            }
            return "colr diagnostics unavailable: no top-level moov atom found"
        } catch {
            return "colr diagnostics unavailable: \(error.localizedDescription)"
        }
    }

    private static func colrAtomDiagnostics(in data: Data, fileOffset: UInt64) -> String {
        let marker = Data("colr".utf8)
        let recognizedColorTypes: Set<String> = ["nclc", "nclx", "prof", "rICC"]
        var searchStart = data.startIndex
        var matches: [String] = []

        while searchStart < data.endIndex, matches.count < 8,
              let markerRange = data.range(of: marker, options: [], in: searchStart..<data.endIndex) {
            let atomTypeOffset = markerRange.lowerBound
            searchStart = markerRange.upperBound
            guard atomTypeOffset >= data.startIndex + 4,
                  atomTypeOffset + 8 <= data.endIndex,
                  let colorType = String(bytes: data[(atomTypeOffset + 4)..<(atomTypeOffset + 8)], encoding: .ascii),
                  recognizedColorTypes.contains(colorType) else { continue }

            let atomOffset = atomTypeOffset - 4
            let size32 = (UInt32(data[atomOffset]) << 24)
                | (UInt32(data[atomOffset + 1]) << 16)
                | (UInt32(data[atomOffset + 2]) << 8)
                | UInt32(data[atomOffset + 3])
            let declaredSize = UInt64(size32)
            let availableCount = data.count - atomOffset
            let byteCount = Int(min(declaredSize, UInt64(availableCount), 32))
            let bytes = data[atomOffset..<(atomOffset + byteCount)]
                .map { String(format: "%02X", $0) }
                .joined(separator: " ")
            matches.append("offset=\(fileOffset + UInt64(atomOffset)), declaredSize=\(declaredSize), colorType=\(colorType), bytes=\(bytes)")
        }

        return matches.isEmpty
            ? "No recognized colr atom signature found in moov"
            : "colr atoms: " + matches.joined(separator: "; ")
    }
}

enum TechnicalMetadataSource: String, Hashable, Sendable {
    case mp42Atoms
    case mp42Importer
    case avFoundationImporter
    case matroskaImporter
    case embeddedMetadata
    case filenameParser
    case manual
}

enum TechnicalValueInterpretation: String, Hashable, Sendable {
    case measured
    case classified
    case estimated
    case derived
}

struct SourcedTechnicalValue<Value: Hashable & Sendable>: Hashable, Sendable {
    let value: Value
    let source: TechnicalMetadataSource
    let interpretation: TechnicalValueInterpretation
}

struct MediaDimensions: Hashable, Sendable {
    let width: Double
    let height: Double
}

struct TechnicalTrackProperties: Hashable, Sendable {
    let trackID: UInt64?
    let codec: SourcedTechnicalValue<String>?
    let language: SourcedTechnicalValue<String>?
    let durationSeconds: SourcedTechnicalValue<Double>?
    let bitrateBitsPerSecond: SourcedTechnicalValue<UInt64>?
    let dataLengthBytes: SourcedTechnicalValue<UInt64>?
}

struct MasteringDisplayProperties: Hashable, Sendable {
    let displayPrimaries: [Double]
    let whitePoint: [Double]
    let maximumLuminance: Double?
    let minimumLuminance: Double?
}

struct ContentLightLevelProperties: Hashable, Sendable {
    let maximumContentLightLevel: Int?
    let maximumFrameAverageLightLevel: Int?
}

struct DolbyVisionProperties: Hashable, Sendable {
    let profile: Int
    let level: Int
    let rpuPresent: Bool
    let enhancementLayerPresent: Bool
    let baseLayerPresent: Bool
    let baseLayerCompatibilityID: Int
}

struct VideoTechnicalProperties: Hashable, Sendable {
    let track: TechnicalTrackProperties
    let encodedDimensions: SourcedTechnicalValue<MediaDimensions>?
    let displayDimensions: SourcedTechnicalValue<MediaDimensions>?
    let pixelAspectRatio: SourcedTechnicalValue<Double>?
    let cleanApertureDimensions: SourcedTechnicalValue<MediaDimensions>?
    let codecProfile: SourcedTechnicalValue<String>?
    let bitDepth: SourcedTechnicalValue<Int>?
    let frameRate: SourcedTechnicalValue<Double>?
    let fieldOrder: SourcedTechnicalValue<String>?
    let colorPrimaries: SourcedTechnicalValue<String>?
    let transferCharacteristics: SourcedTechnicalValue<String>?
    let matrixCoefficients: SourcedTechnicalValue<String>?
    let masteringDisplay: SourcedTechnicalValue<MasteringDisplayProperties>?
    let contentLightLevel: SourcedTechnicalValue<ContentLightLevelProperties>?
    let dolbyVision: SourcedTechnicalValue<DolbyVisionProperties>?

    var resolutionLabel: SourcedTechnicalValue<String>? {
        guard let encodedDimensions, encodedDimensions.value.height > 0 else { return nil }
        return SourcedTechnicalValue(
            value: "\(Int(encodedDimensions.value.height.rounded()))p",
            source: encodedDimensions.source,
            interpretation: .derived
        )
    }
}

struct AudioTechnicalProperties: Hashable, Sendable {
    let track: TechnicalTrackProperties
    let codecProfile: SourcedTechnicalValue<String>?
    let channels: SourcedTechnicalValue<Int>?
    let sampleRateHz: SourcedTechnicalValue<Int>?
    let bitDepth: SourcedTechnicalValue<Int>?
}

struct ContainerTechnicalProperties: Hashable, Sendable {
    let filenameExtension: String?
    let majorBrand: SourcedTechnicalValue<String>?
    let compatibleBrands: SourcedTechnicalValue<[String]>?
    let minorVersion: SourcedTechnicalValue<UInt32>?
}

struct TechnicalMediaProperties: Hashable, Sendable {
    let container: ContainerTechnicalProperties?
    let hdClassification: SourcedTechnicalValue<Int>?
    let encodingApplication: SourcedTechnicalValue<String>?
    let videoTracks: [VideoTechnicalProperties]
    let audioTracks: [AudioTechnicalProperties]
    let otherTracks: [TechnicalTrackProperties]
}

struct ParsedMediaCollection: Sendable {
    let candidates: [ParsedMediaMetadata]
    let technicalProperties: TechnicalMediaProperties?
}

private struct EmbeddedFileMetadataCollection {
    let candidates: [ParsedMediaMetadata]
    let technicalProperties: TechnicalMediaProperties?
}

struct MooverReleaseMetadataValue: Hashable, Sendable {
    let key: String
    let value: String
    let source: TechnicalMetadataSource
}

struct MooverReleaseMetadata: Hashable, Sendable {
    static let currentSchemaVersion: UInt16 = 1

    let schemaVersion: UInt16
    let values: [MooverReleaseMetadataValue]
    let originalFilename: SourcedTechnicalValue<String>?
}

extension MooverReleaseMetadata {
    /// Capture source-file release evidence once when a working file is prepared.
    /// Existing entries (including binary/empty values) always take precedence.
    static func apply(to metadata: MP42Metadata, sourceURL: URL, candidate: ParsedMediaMetadata? = nil, addOriginalFilename: Bool = true) {
        let namespace = "com.moover"
        let provenanceKey = "RELEASE_PROVENANCE"
        let existingProvenance = metadata.freeformItems(forNamespace: namespace, name: provenanceKey)
        let decodedProvenance = metadata.freeformStrings(name: provenanceKey).first
            .flatMap { $0.data(using: .utf8) }
            .flatMap { try? JSONDecoder().decode([String: String].self, from: $0) }
        var provenance = decodedProvenance ?? [:]
        let canWriteProvenance = existingProvenance.isEmpty || decodedProvenance != nil
        var changed = false
        func fill(_ key: String, _ values: [String], source: String) {
            guard metadata.freeformItems(forNamespace: namespace, name: key).isEmpty else { return }
            let values = values.reduce(into: [String]()) { result, value in
                let value = key == "ORIGINAL_FILENAME" ? value : value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty && !result.contains(value) { result.append(value) }
            }
            guard !values.isEmpty else { return }
            metadata.setFreeformValues(values.map { MP42FreeformValue(string: $0) }, forNamespace: namespace, name: key)
            provenance[key] = source
            changed = true
        }

        if addOriginalFilename { fill("ORIGINAL_FILENAME", [sourceURL.lastPathComponent], source: "sourceFile") }
        // Prefer a preserved original name after a previous output rename.
        // A lookup's selected title must never become release evidence.
        let filename: String? = metadata.freeformStrings(name: "ORIGINAL_FILENAME").first ?? sourceURL.lastPathComponent
        let releaseURL = filename.map { sourceURL.deletingLastPathComponent().appendingPathComponent($0) }
        let parsed = candidate ?? releaseURL.flatMap {
            RulesBasedFilenameParser.parseNew($0.path, originalFilename: filename).first
        }
        if canWriteProvenance, let filename,
           filename == URL(fileURLWithPath: filename).lastPathComponent,
           let parsed, parsed.originalFilename == filename {
            let source = "filenameParser:" + parsed.collector.rawValue
            var sources = Array(Set(parsed.source ?? [])).sorted()
            if sources.contains("Ultra HD Blu-ray") { sources.removeAll { $0 == "Blu-ray" } }
            let hasSource = !metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyOriginalSource).isEmpty
                || !metadata.freeformItems(forNamespace: namespace, name: "SOURCE").isEmpty
            if !hasSource, sources.count == 1 {
                metadata.addItem(MP42MetadataItem(identifier: MP42MetadataKeyOriginalSource, value: sources[0] as NSString,
                                                  dataType: .string, extendedLanguageTag: nil))
                provenance["udta:©src"] = source
                changed = true
            } else if !hasSource, sources.count > 1 {
                // Preserve ambiguous source hints without choosing an official source value.
                fill("SOURCE", sources, source: source)
            }
            fill("EDITION", parsed.edition ?? [], source: source)
            fill("RELEASE_GROUP", parsed.releaseGroup.map { [$0] } ?? [], source: source)
            fill("PROVIDER", parsed.streamingService.map { [$0] } ?? [], source: source)
            var revision = parsed.version.map { ["v\($0)"] } ?? []
            let other = Set((parsed.other ?? []).map { $0.lowercased() })
            if other.contains("proper") {
                let count = parsed.properCount ?? 1
                revision.append(count > 1 ? "PROPER\(count)" : "PROPER")
            }
            if other.contains("repack") { revision.append("REPACK") }
            fill("RELEASE_REVISION", revision, source: source)
            if other.contains("remux") { fill("REMUX", ["true"], source: source) }
            if other.contains("hardcoded subtitles") { fill("HARDCODED_SUBTITLES", ["true"], source: source) }
        }
        guard changed else { return }
        fill("RELEASE_SCHEMA_VERSION", [String(currentSchemaVersion)], source: "moover")
        // Preserve foreign/unknown provenance formats instead of overwriting them.
        if canWriteProvenance {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            if let data = try? encoder.encode(provenance), let text = String(data: data, encoding: .utf8) {
                metadata.setFreeformString(text, name: provenanceKey)
            }
        }
    }
}

enum MetadataCollectorSource: String, Hashable, Sendable, Encodable {
    case appleIntelligence
    case rulesBasedFilename
    @available(*, deprecated, renamed: "sublerRegexParser")
    case regexFilename
    @available(*, deprecated, renamed: "sublerRegexParser")
    case sublerFilename
    case sublerRegexParser
    case embeddedFile
    case manual

    var trustWeight: Int {
        switch self {
        case .manual: return 500
        case .appleIntelligence: return 400
        case .rulesBasedFilename: return 300
        case .regexFilename: return 250
        case .sublerFilename: return 200
        case .sublerRegexParser: return 200
        case .embeddedFile: return 100
        }
    }

    var displayName: String {
        switch self {
        case .appleIntelligence: return "Apple Intelligence"
        case .rulesBasedFilename: return "Rules-based filename parser"
        case .regexFilename: return "Regex filename parser"
        case .sublerFilename: return "Subler filename parser"
        case .sublerRegexParser: return "Subler Swift regex parser"
        case .embeddedFile: return "Embedded file metadata"
        case .manual: return "Manual"
        }
    }
}

struct ParsedMediaMetadata: Hashable, Sendable, Encodable {
    enum MediaType: String, Sendable, Encodable {
        case movie
        case tv
        case unknown
    }

    enum Confidence: String, Sendable, Encodable {
        case high
        case medium
        case low

        var rank: Int {
            switch self {
            case .high: return 0
            case .medium: return 1
            case .low: return 2
            }
        }
    }

    let originalFilename: String
    let title: String?
    let mediaType: MediaType
    var year: Int?
    var season: Int?
    var episode: Int?
    let confidence: Confidence
    let collector: MetadataCollectorSource
    var absoluteEpisode: [Int]? = nil
    var alternativeTitle: [String]? = nil
    var another: String? = nil
    var aspectRatio: Double? = nil
    var audioBitRate: String? = nil
    var audioChannels: [String]? = nil
    var audioCodec: [String]? = nil
    var audioProfile: [String]? = nil
    var bonus: Int? = nil
    var bonusTitle: String? = nil
    var cd: Int? = nil
    var cdCount: Int? = nil
    var colorDepth: String? = nil
    var container: [String]? = nil
    var country: [String]? = nil
    var crc32: String? = nil
    var creditsNumber: String? = nil
    var date: String? = nil
    var disc: [Int]? = nil
    var edition: [String]? = nil
    var episodeCount: Int? = nil
    var episodeDetails: [String]? = nil
    var episodeFormat: String? = nil
    var episodeTitle: String? = nil
    var film: Int? = nil
    var filmTitle: String? = nil
    var frameRate: String? = nil
    var height: String? = nil
    var imdbID: String? = nil
    var language: [String]? = nil
    var mimetype: String? = nil
    var other: [String]? = nil
    var part: [Int]? = nil
    var properCount: Int? = nil
    var releaseGroup: String? = nil
    var scanType: String? = nil
    var screenSize: String? = nil
    var seasonCount: Int? = nil
    var size: String? = nil
    var source: [String]? = nil
    var streamingService: String? = nil
    var subtitleLanguage: [String]? = nil
    var tmdbID: Int? = nil
    var tvdbID: Int? = nil
    var uuid: String? = nil
    var version: Int? = nil
    var videoAPI: String? = nil
    var videoBitRate: String? = nil
    var videoCodec: String? = nil
    var videoProfile: [String]? = nil
    var volume: Int? = nil
    var website: String? = nil
    var week: Int? = nil
    var width: String? = nil

    var isSelectableCandidate: Bool {
        guard let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        return mediaType != .unknown || collector == .manual
    }

    var isCompleteEmbeddedMediaMetadata: Bool {
        guard collector == .embeddedFile, isSelectableCandidate, confidence == .high else { return false }
        switch mediaType {
        case .movie: return year != nil
        case .tv: return season != nil && episode != nil
        case .unknown: return false
        }
    }

    var isConfidentIdentification: Bool {
        guard isSelectableCandidate, confidence == .high else { return false }
        switch mediaType {
        case .movie: return true
        // A filename can identify an episode without encoding its season.
        // Keep season nil so metadata providers can search across seasons.
        case .tv: return episode != nil
        case .unknown: return false
        }
    }

    var menuTitle: String {
        var details = title ?? "No title"
        if let year { details += " · \(year)" }
        if let season, let episode {
            details += String(format: " · S%02dE%02d", season, episode)
        } else if let episode {
            details += String(format: " · E%02d", episode)
        }
        return "\(details) (\(collector.displayName), \(confidence.rawValue))"
    }
}

actor SerialIdentificationGate {
    private var tail: Task<Void, Never>?

    func run<Value: Sendable>(_ operation: @escaping @Sendable () async -> Value) async -> Value {
        let previous = tail
        let work = Task {
            await previous?.value
            return await operation()
        }
        tail = Task { _ = await work.value }
        return await work.value
    }
}

enum MetadataParser {
    private static let queueAIGate = SerialIdentificationGate()
    static func parse(_ filename: String, contextURL: URL? = nil) -> MetadataSearchTerms {
        bestSearchTerms(from: parseCandidates(filename, contextURL: contextURL))
    }

    static func parseCandidates(_ filename: String, contextURL: URL? = nil) -> [ParsedMediaMetadata] {
        let url = contextURL ?? URL(fileURLWithPath: filename)
        let originalFilename = contextURL?.lastPathComponent ?? url.lastPathComponent
        let parserInput = contextURL?.path ?? filename
        var results = [ParsedMediaMetadata]()

        results.append(contentsOf: SublerRegexParser.parse(from: url))
        results.append(contentsOf: RulesBasedFilenameParser.parseNew(
            parserInput,
            originalFilename: originalFilename
        ))

        if Prefs.filenameParserMode == .appleIntelligence,
           !hasHighConfidenceLocalFilenameResult(in: results),
           #available(macOS 26.0, *),
           AppleIntelligenceParser.isAvailable {
            results.append(contentsOf: AppleIntelligenceParser.parseSynchronously(
                pathOrFilename: parserInput,
                originalFilename: originalFilename
            ))
        }

        return rankCandidates(results, filename: url.deletingPathExtension().lastPathComponent)
    }

    static func bestSearchTerms(from candidates: [ParsedMediaMetadata]) -> MetadataSearchTerms {
        for candidate in candidates where candidate.isSelectableCandidate {
            guard let title = candidate.title else { continue }
            switch candidate.mediaType {
            case .movie:
                return .movie(title: title)
            case .tv:
                return .tvShow(seriesName: title, season: candidate.season, episode: candidate.episode, year: candidate.year)
            case .unknown:
                continue
            }
        }
        return .none
    }

    static func candidates(
        from terms: MetadataSearchTerms,
        originalFilename: String,
        source: MetadataCollectorSource
    ) -> [ParsedMediaMetadata] {
        switch terms {
        case .none:
            return []
        case .movie(let title):
            return [ParsedMediaMetadata(
                originalFilename: originalFilename,
                title: title,
                mediaType: .movie,
                year: nil,
                season: nil,
                episode: nil,
                confidence: isFilenameEcho(title, filename: originalFilename) ? .medium : .high,
                collector: source
            )]
        case .tvShow(let title, let season, let episode, let year):
            return [ParsedMediaMetadata(
                originalFilename: originalFilename,
                title: title,
                mediaType: .tv,
                year: year,
                season: season,
                episode: episode,
                confidence: isFilenameEcho(title, filename: originalFilename) ? .medium : .high,
                collector: source
            )]
        }
    }

    static func candidates(
        from fields: [String: String],
        originalFilename: String,
        source: MetadataCollectorSource
    ) -> [ParsedMediaMetadata] {
        guard fields["didParse"] != nil else { return [] }
        let season = fields["season"].flatMap(Int.init)
        let episode = fields["episode"].flatMap { Int($0) ?? Double($0).map(Int.init) }
        let year = fields["year"].flatMap(Int.init)

        let isTV = (fields["isTV"] == "1" || fields["type"] == "episode")
            && !(season == nil && episode == nil && year != nil)
            || season != nil || episode != nil || fields["dvd"] != nil
        // Filename parsers expose semantic names separately from generic title text.
        // For TV episodes, "title" can be the episode description; for movies, it can
        // be a trailing filename suffix. Prefer the cleaned series or movie name.
        let titleFields = isTV
            ? [fields["name"], fields["title"], fields["movie"]]
            : [fields["movie"], fields["name"], fields["title"]]
        let title = titleFields
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
            .map { ($0 as NSString).lastPathComponent }
        guard let title else { return [] }

        var confidence: ParsedMediaMetadata.Confidence
        if isTV, episode != nil {
            confidence = .high
        } else if !isTV, year != nil || fields["imdb"] != nil {
            confidence = .high
        } else {
            confidence = .medium
        }
        if confidence == .high, isFilenameEcho(title, filename: originalFilename) {
            confidence = .medium
        }

        var candidate = ParsedMediaMetadata(
            originalFilename: originalFilename,
            title: title,
            mediaType: isTV ? .tv : .movie,
            year: year,
            season: season,
            episode: episode,
            confidence: confidence,
            collector: source
        )
        guard source == .rulesBasedFilename else { return [candidate] }

        func string(_ key: String) -> String? { fields[key] }
        func integer(_ key: String) -> Int? { fields[key].flatMap(Int.init) }
        func strings(_ key: String) -> [String]? {
            guard let value = fields[key], !value.isEmpty else { return nil }
            return value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        }
        func integers(_ key: String) -> [Int]? { strings(key)?.compactMap(Int.init) }

        candidate.absoluteEpisode = integers("absolute_episode")
        candidate.alternativeTitle = strings("alternative_title")
        candidate.another = string("another")
        candidate.aspectRatio = string("aspect_ratio").flatMap(Double.init)
        candidate.audioBitRate = string("audio_bit_rate")
        candidate.audioChannels = strings("audio_channels")
        candidate.audioCodec = strings("audio_codec")
        candidate.audioProfile = strings("audio_profile")
        candidate.bonus = integer("bonus")
        candidate.bonusTitle = string("bonus_title")
        candidate.cd = integer("cd")
        candidate.cdCount = integer("cd_count")
        candidate.colorDepth = string("color_depth")
        candidate.container = strings("container")
        candidate.country = strings("country")
        candidate.crc32 = string("crc32")
        candidate.creditsNumber = string("credits_number")
        candidate.date = string("date")
        candidate.disc = integers("disc")
        candidate.edition = strings("edition")
        candidate.episodeCount = integer("episode_count")
        candidate.episodeDetails = strings("episode_details")
        candidate.episodeFormat = string("episode_format")
        candidate.episodeTitle = string("episode_title")
        candidate.film = integer("film")
        candidate.filmTitle = string("film_title")
        candidate.frameRate = string("frame_rate")
        candidate.height = string("height")
        candidate.imdbID = string("imdb_id") ?? string("imdb")
        candidate.language = strings("language")
        candidate.mimetype = string("mimetype")
        candidate.other = strings("other")
        candidate.part = integers("part")
        candidate.properCount = integer("proper_count")
        candidate.releaseGroup = string("release_group")
        candidate.scanType = string("scan_type")
        candidate.screenSize = string("screen_size")
        candidate.seasonCount = integer("season_count")
        candidate.size = string("size")
        candidate.source = strings("source")
        candidate.streamingService = string("streaming_service")
        candidate.subtitleLanguage = strings("subtitle_language")
        candidate.tmdbID = integer("tmdb_id")
        candidate.tvdbID = integer("tvdb_id")
        candidate.uuid = string("uuid")
        candidate.version = integer("version")
        candidate.videoAPI = string("video_api")
        candidate.videoBitRate = string("video_bit_rate")
        candidate.videoCodec = string("video_codec")
        candidate.videoProfile = strings("video_profile")
        candidate.volume = integer("volume")
        candidate.website = string("website")
        candidate.week = integer("week")
        candidate.width = string("width")
        return [candidate]
    }

    static func rankCandidates(_ candidates: [ParsedMediaMetadata], filename: String) -> [ParsedMediaMetadata] {
        var ranked = candidates
        let hasHighConfidenceAIResult = ranked.contains {
            $0.collector == .appleIntelligence && $0.confidence == .high
        }
        if hasHighConfidenceAIResult {
            ranked.removeAll {
                [.sublerRegexParser, .rulesBasedFilename].contains($0.collector)
                    && $0.title.map { isExactFilenameEcho($0, filename: filename) } == true
            }
        }

        return ranked.enumerated()
            .sorted {
                if $0.element.confidence.rank != $1.element.confidence.rank {
                    return $0.element.confidence.rank < $1.element.confidence.rank
                }
                if $0.element.collector.trustWeight != $1.element.collector.trustWeight {
                    return $0.element.collector.trustWeight > $1.element.collector.trustWeight
                }
                return $0.offset < $1.offset
            }
            .map(\.element)
    }

    private static func hasHighConfidenceLocalFilenameResult(in candidates: [ParsedMediaMetadata]) -> Bool {
        candidates.contains { candidate in
            candidate.confidence == .high
                && candidate.isSelectableCandidate
                && [.sublerRegexParser, .rulesBasedFilename].contains(candidate.collector)
        }
    }

    private static func isExactFilenameEcho(_ title: String, filename: String) -> Bool {
        func normalized(_ value: String) -> String {
            value.lowercased().filter { $0.isLetter || $0.isNumber }
        }
        return normalized(title) == normalized(filename)
    }

    private static func isFilenameEcho(_ title: String, filename: String) -> Bool {
        let knownFilenameParts = [
            #"(?:480|576|720|1080|2160)p"#,
            #"(?:x|h[._-]?)264"#,
            #"(?:x|h[._-]?)265"#,
            #"(?:hevc|av1|h264|h265|mp4|mkv|web[-_. ]?dl|webrip|bluray|brrip|hdtv|dvdrip|aac|ac3|dts|hdr|10bit)"#
        ]

        func cleanedTokens(_ value: String) -> [String] {
            var cleaned = value
            for pattern in knownFilenameParts {
                cleaned = cleaned.replacingOccurrences(
                    of: pattern,
                    with: " ",
                    options: [.regularExpression, .caseInsensitive]
                )
            }
            return cleaned.lowercased()
                .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
                .enumerated()
                .compactMap { index, token in
                    let isYear = token.range(of: #"^(?:18|19|20|21)\d{2}$"#, options: .regularExpression) != nil
                    return isYear && index > 0 ? nil : String(token)
                }
        }

        let titleTokens = cleanedTokens(title)
        let filenameStem = URL(fileURLWithPath: filename).deletingPathExtension().lastPathComponent
        let filenameTokens = cleanedTokens(filenameStem)
        guard !titleTokens.isEmpty, !filenameTokens.isEmpty else { return false }

        func titleCoversFilenamePrefix(_ filenameTokens: [String]) -> Bool {
            guard titleTokens.count >= 2,
                  titleTokens.count <= filenameTokens.count,
                  Double(titleTokens.count) / Double(filenameTokens.count) >= 0.75 else {
                return false
            }
            return Array(filenameTokens.prefix(titleTokens.count)) == titleTokens
        }

        if titleTokens == filenameTokens || titleCoversFilenamePrefix(filenameTokens) {
            return true
        }

        if let firstToken = filenameTokens.first,
           firstToken.allSatisfy(\.isNumber),
           titleTokens == Array(filenameTokens.dropFirst()) ||
                titleCoversFilenamePrefix(Array(filenameTokens.dropFirst())) {
            return true
        }
        return false
    }

    static func collect(from url: URL) async -> ParsedMediaCollection {
        let mediaRead = QueueItemMediaRead(url: url)
        return await collect(from: url, mediaRead: mediaRead)
    }

    static func collect(
        from url: URL,
        mediaRead: QueueItemMediaRead,
        allowAppleIntelligence: Bool = true,
        onAppleIntelligenceStart: (@MainActor @Sendable () -> Bool)? = nil
    ) async -> ParsedMediaCollection {
        let embeddedCollection = EmbeddedFileMetadataParser.collect(from: url, mediaRead: mediaRead)
        if embeddedCollection.candidates.contains(where: \.isCompleteEmbeddedMediaMetadata) {
            return ParsedMediaCollection(
                candidates: embeddedCollection.candidates,
                technicalProperties: embeddedCollection.technicalProperties
            )
        }

        var results = await collectFilenameParsers(from: url, allowAppleIntelligence: allowAppleIntelligence, onAppleIntelligenceStart: onAppleIntelligenceStart)
        results.append(contentsOf: embeddedCollection.candidates)
        let filename = url.deletingPathExtension().lastPathComponent
        let ranked = rankCandidates(results, filename: filename)
        return ParsedMediaCollection(
            candidates: ranked,
            technicalProperties: embeddedCollection.technicalProperties
        )
    }

    static func collectAllForDiagnostics(from url: URL) async -> [ParsedMediaMetadata] {
        let embeddedResults = EmbeddedFileMetadataParser.parse(from: url)
        if embeddedResults.contains(where: \.isCompleteEmbeddedMediaMetadata) {
            return embeddedResults
        }

        var results = await collectFilenameParsers(from: url)
        results.append(contentsOf: embeddedResults)
        return rankCandidates(results, filename: url.deletingPathExtension().lastPathComponent)
    }

    private static func collectFilenameParsers(
        from url: URL,
        allowAppleIntelligence: Bool = true,
        onAppleIntelligenceStart: (@MainActor @Sendable () -> Bool)? = nil
    ) async -> [ParsedMediaMetadata] {
        var results = await withTaskGroup(of: [ParsedMediaMetadata].self) { group in
            group.addTask { SublerRegexParser.parse(from: url) }
            group.addTask { RulesBasedFilenameParser.parseNew(url.path, originalFilename: url.lastPathComponent) }

            var candidates = [ParsedMediaMetadata]()
            for await parsedCandidates in group {
                candidates.append(contentsOf: parsedCandidates)
            }
            return candidates
        }

        guard allowAppleIntelligence, Prefs.filenameParserMode == .appleIntelligence,
              !hasHighConfidenceLocalFilenameResult(in: results) else {
            return results
        }

        if #available(macOS 26.0, *) {
            let candidates: [ParsedMediaMetadata] = await queueAIGate.run {
                guard !Task.isCancelled, await onAppleIntelligenceStart?() ?? true else { return [] }
                return await AppleIntelligenceParser.parse(from: url)
            }
            results.append(contentsOf: candidates)
        }
        return results
    }
}

private enum EmbeddedFileMetadataParser {
    static func parse(from url: URL) -> [ParsedMediaMetadata] {
        collect(from: url).candidates
    }

    static func collect(from url: URL) -> EmbeddedFileMetadataCollection {
        collect(from: url, mediaRead: QueueItemMediaRead(url: url))
    }

    static func collect(from url: URL, mediaRead: QueueItemMediaRead) -> EmbeddedFileMetadataCollection {
        let metadata = mediaRead.metadata
        guard let metadata else {
            return EmbeddedFileMetadataCollection(candidates: [], technicalProperties: nil)
        }

        let tracks = mediaRead.tracks
        let source = mediaRead.technicalMetadataSource

        let tvShow = metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyTVShow)
            .first?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
        let fileTitle = metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyName)
            .first?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
        let mediaKindValue = metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyMediaKind)
            .first?.numberValue?.intValue
        let mediaKind = mediaKindValue.flatMap(MediaKind.init(rawValue:))
        let mediaType: ParsedMediaMetadata.MediaType
        if tvShow?.isEmpty == false || mediaKind == .tvShow {
            mediaType = .tv
        } else if mediaKind == .movie {
            mediaType = .movie
        } else {
            mediaType = .unknown
        }

        let title: String?
        switch mediaType {
        case .tv:
            title = tvShow.flatMap { $0.isEmpty ? nil : $0 }
        case .movie:
            title = fileTitle.flatMap { $0.isEmpty ? nil : $0 }
        case .unknown:
            title = tvShow.flatMap { $0.isEmpty ? nil : $0 } ?? fileTitle.flatMap { $0.isEmpty ? nil : $0 }
        }

        let releaseDate = metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyReleaseDate).first
        let year = releaseDate?.dateValue.map {
            Calendar(identifier: .gregorian).component(.year, from: $0)
        } ?? releaseDate?.stringValue.flatMap { Self.year(in: $0) }
        let season = metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyTVSeason)
            .first?.numberValue?.intValue
        let episode = metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyTVEpisodeNumber)
            .first?.numberValue?.intValue
        let imdbID = metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyIMDB)
            .first?.stringValue
        let tmdbID = metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyTMDB)
            .first?.stringValue
            .flatMap(Int.init)
        let tvdbID = metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyTVDB)
            .first?.stringValue
            .flatMap(Int.init)
        let candidates: [ParsedMediaMetadata]
        if title != nil || mediaType != .unknown || year != nil || season != nil || episode != nil {
            candidates = [ParsedMediaMetadata(
                originalFilename: url.lastPathComponent,
                title: title,
                mediaType: mediaType,
                year: year,
                season: season,
                episode: episode,
                confidence: title == nil || (mediaKind != .movie && mediaKind != .tvShow)
                    || (mediaType == .tv && fileTitle?.isEmpty != false) ? .low : .high,
                collector: .embeddedFile,
                imdbID: imdbID,
                tmdbID: tmdbID,
                tvdbID: tvdbID
            )]
        } else {
            candidates = []
        }

        let technicalProperties = Self.technicalProperties(
            metadata: metadata,
            tracks: tracks,
            url: url,
            source: source
        )
        return EmbeddedFileMetadataCollection(candidates: candidates, technicalProperties: technicalProperties)
    }

    private static func technicalProperties(
        metadata: MP42Metadata,
        tracks: [MP42Track],
        url: URL,
        source: TechnicalMetadataSource
    ) -> TechnicalMediaProperties {
        func sourced<Value: Hashable & Sendable>(
            _ value: Value?,
            source valueSource: TechnicalMetadataSource? = nil,
            interpretation: TechnicalValueInterpretation = .measured
        ) -> SourcedTechnicalValue<Value>? {
            guard let value else { return nil }
            return SourcedTechnicalValue(value: value, source: valueSource ?? source, interpretation: interpretation)
        }

        func commonProperties(for track: MP42Track) -> TechnicalTrackProperties {
            TechnicalTrackProperties(
                trackID: UInt64(track.trackId),
                codec: sourced(track.formatSummary),
                language: sourced(track.language),
                durationSeconds: sourced(Double(track.duration) / 1_000),
                bitrateBitsPerSecond: sourced(UInt64(track.bitrate), interpretation: .estimated),
                dataLengthBytes: sourced(
                    track.dataLength,
                    interpretation: source == .mp42Atoms ? .measured : .estimated
                )
            )
        }

        let videoTracks = tracks.compactMap { track -> VideoTechnicalProperties? in
            guard let videoTrack = track as? MP42VideoTrack else { return nil }
            let sourceWidth = videoTrack.width > 0 ? Double(videoTrack.width) : nil
            let sourceHeight = videoTrack.height > 0 ? Double(videoTrack.height) : nil
            let displayWidth = videoTrack.trackWidth > 0 ? Double(videoTrack.trackWidth) : nil
            let displayHeight = videoTrack.trackHeight > 0 ? Double(videoTrack.trackHeight) : nil
            let encodedDimensions: MediaDimensions?
            if let sourceWidth, let sourceHeight {
                encodedDimensions = MediaDimensions(width: sourceWidth, height: sourceHeight)
            } else {
                encodedDimensions = nil
            }
            let displayDimensions: MediaDimensions?
            if let displayWidth, let displayHeight {
                displayDimensions = MediaDimensions(width: displayWidth, height: displayHeight)
            } else {
                displayDimensions = nil
            }
            let aspectRatio = videoTrack.vSpacing > 0
                ? Double(videoTrack.hSpacing) / Double(videoTrack.vSpacing)
                : nil
            let apertureWidth = videoTrack.cleanApertureWidthD > 0
                ? Double(videoTrack.cleanApertureWidthN) / Double(videoTrack.cleanApertureWidthD)
                : nil
            let apertureHeight = videoTrack.cleanApertureHeightD > 0
                ? Double(videoTrack.cleanApertureHeightN) / Double(videoTrack.cleanApertureHeightD)
                : nil
            let aperture: MediaDimensions?
            if let apertureWidth, let apertureHeight, apertureWidth > 0, apertureHeight > 0 {
                aperture = MediaDimensions(width: apertureWidth, height: apertureHeight)
            } else {
                aperture = nil
            }
            let dolbyVision: DolbyVisionProperties?
            if videoTrack.dolbyVision.versionMajor > 0 {
                dolbyVision = DolbyVisionProperties(
                    profile: Int(videoTrack.dolbyVision.profile),
                    level: Int(videoTrack.dolbyVision.level),
                    rpuPresent: videoTrack.dolbyVision.rpuPresentFlag,
                    enhancementLayerPresent: videoTrack.dolbyVision.elPresentFlag,
                    baseLayerPresent: videoTrack.dolbyVision.blPresentFlag,
                    baseLayerCompatibilityID: Int(videoTrack.dolbyVision.blSignalCompatibilityId)
                )
            } else {
                dolbyVision = nil
            }

            return VideoTechnicalProperties(
                track: commonProperties(for: videoTrack),
                encodedDimensions: sourced(encodedDimensions),
                displayDimensions: sourced(displayDimensions),
                pixelAspectRatio: sourced(aspectRatio),
                cleanApertureDimensions: sourced(aperture),
                codecProfile: videoTrack.format == kMP42VideoCodecType_H264
                    ? sourced("H.264 profile \(videoTrack.origProfile), level \(videoTrack.origLevel)")
                    : nil,
                bitDepth: nil,
                frameRate: nil,
                fieldOrder: nil,
                colorPrimaries: videoTrack.colorPrimaries > 0 ? sourced(String(videoTrack.colorPrimaries)) : nil,
                transferCharacteristics: videoTrack.transferCharacteristics > 0
                    ? sourced(String(videoTrack.transferCharacteristics))
                    : nil,
                matrixCoefficients: videoTrack.matrixCoefficients > 0
                    ? sourced(String(videoTrack.matrixCoefficients))
                    : nil,
                masteringDisplay: nil,
                contentLightLevel: videoTrack.coll.MaxCLL > 0 || videoTrack.coll.MaxFALL > 0
                    ? sourced(ContentLightLevelProperties(
                        maximumContentLightLevel: Int(videoTrack.coll.MaxCLL),
                        maximumFrameAverageLightLevel: Int(videoTrack.coll.MaxFALL)
                    ))
                    : nil,
                dolbyVision: sourced(dolbyVision)
            )
        }

        let audioTracks = tracks.compactMap { track -> AudioTechnicalProperties? in
            guard let audioTrack = track as? MP42AudioTrack else { return nil }
            return AudioTechnicalProperties(
                track: commonProperties(for: audioTrack),
                codecProfile: nil,
                channels: audioTrack.channels > 0 ? sourced(Int(audioTrack.channels)) : nil,
                sampleRateHz: nil,
                bitDepth: nil
            )
        }
        let otherTracks = tracks
            .filter { !($0 is MP42VideoTrack) && !($0 is MP42AudioTrack) }
            .map(commonProperties)
        let hdClassification = metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyHDVideo)
            .first?.numberValue?.intValue
        let encodingApplication = metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyEncodingTool)
            .first?.stringValue
        let fileTypeBox = MP4FileTypeBoxReader.read(from: url)

        return TechnicalMediaProperties(
            container: ContainerTechnicalProperties(
                filenameExtension: url.pathExtension.isEmpty ? nil : url.pathExtension.lowercased(),
                majorBrand: sourced(fileTypeBox?.majorBrand, source: .mp42Atoms),
                compatibleBrands: sourced(fileTypeBox?.compatibleBrands, source: .mp42Atoms),
                minorVersion: sourced(fileTypeBox?.minorVersion, source: .mp42Atoms)
            ),
            hdClassification: sourced(hdClassification, interpretation: .classified),
            encodingApplication: sourced(encodingApplication),
            videoTracks: videoTracks,
            audioTracks: audioTracks,
            otherTracks: otherTracks
        )
    }

    private static func year(in value: String) -> Int? {
        guard let range = value.range(of: #"\b(?:18|19|20|21)\d{2}\b"#, options: .regularExpression) else { return nil }
        return Int(value[range])
    }
}

private enum MP4FileTypeBoxReader {
    struct FileTypeBox {
        let majorBrand: String
        let minorVersion: UInt32
        let compatibleBrands: [String]
    }

    static func read(from url: URL) -> FileTypeBox? {
        guard let fileSize = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? NSNumber,
              let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }

        let totalSize = fileSize.uint64Value
        var offset: UInt64 = 0
        while offset + 8 <= totalSize {
            guard (try? handle.seek(toOffset: offset)) != nil,
                  let header = try? handle.read(upToCount: 8), header.count == 8,
                  let sizeValue = readUInt32(header, at: 0),
                  let atomType = String(data: header[4..<8], encoding: .ascii) else { return nil }

            var headerSize: UInt64 = 8
            var atomSize = UInt64(sizeValue)
            if sizeValue == 1 {
                guard let extendedSizeData = try? handle.read(upToCount: 8),
                      extendedSizeData.count == 8,
                      let extendedSize = readUInt64(extendedSizeData, at: 0) else { return nil }
                headerSize = 16
                atomSize = extendedSize
            } else if sizeValue == 0 {
                atomSize = totalSize - offset
            }

            guard atomSize >= headerSize, atomSize <= totalSize - offset else { return nil }
            if atomType == "ftyp" {
                let payloadSize = atomSize - headerSize
                guard payloadSize >= 8, payloadSize <= UInt64(Int.max),
                      let payload = try? handle.read(upToCount: Int(payloadSize)),
                      payload.count == Int(payloadSize),
                      (payload.count - 8).isMultiple(of: 4),
                      let minorVersion = readUInt32(payload, at: 4) else { return nil }
                let majorBrand = brand(in: payload[0..<4])
                let compatibleBrands = stride(from: 8, to: payload.count, by: 4).map { index in
                    brand(in: payload[index..<(index + 4)])
                }
                return FileTypeBox(
                    majorBrand: majorBrand,
                    minorVersion: minorVersion,
                    compatibleBrands: compatibleBrands
                )
            }

            offset += atomSize
        }
        return nil
    }

    private static func readUInt32(_ data: Data, at offset: Int) -> UInt32? {
        guard data.count >= offset + 4 else { return nil }
        return data[offset..<(offset + 4)].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
    }

    private static func readUInt64(_ data: Data, at offset: Int) -> UInt64? {
        guard data.count >= offset + 8 else { return nil }
        return data[offset..<(offset + 8)].reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
    }

    private static func brand(in bytes: Data.SubSequence) -> String {
        String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
