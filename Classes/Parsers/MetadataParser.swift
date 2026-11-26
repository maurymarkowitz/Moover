// Shared metadata candidate model and parser coordinator.

import Foundation
import MP42Foundation

enum MetadataCollectorSource: String, Hashable, Sendable {
    case appleIntelligence
    case rulesBasedFilename
    case regexFilename
    case sublerFilename
    case embeddedFile
    case manual

    var trustWeight: Int {
        switch self {
        case .manual: return 500
        case .appleIntelligence: return 400
        case .rulesBasedFilename: return 300
        case .regexFilename: return 250
        case .sublerFilename: return 200
        case .embeddedFile: return 100
        }
    }

    var displayName: String {
        switch self {
        case .appleIntelligence: return "Apple Intelligence"
        case .rulesBasedFilename: return "Rules-based filename parser"
        case .regexFilename: return "Regex filename parser"
        case .sublerFilename: return "Subler filename parser"
        case .embeddedFile: return "Embedded file metadata"
        case .manual: return "Manual"
        }
    }
}

struct ParsedMediaMetadata: Hashable, Sendable {
    enum MediaType: String, Sendable {
        case movie
        case tv
        case unknown
    }

    enum Confidence: String, Sendable {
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
    let year: Int?
    let season: Int?
    let episode: Int?
    let confidence: Confidence
    let collector: MetadataCollectorSource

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

    var menuTitle: String {
        var details = title ?? "No title"
        if let year { details += " · \(year)" }
        if let season, let episode {
            details += String(format: " · S%02dE%02d", season, episode)
        }
        return "\(details) (\(collector.displayName), \(confidence.rawValue))"
    }
}

enum MetadataParser {
    static func parse(_ filename: String, contextURL: URL? = nil) -> MetadataSearchTerms {
        bestSearchTerms(from: parseCandidates(filename, contextURL: contextURL))
    }

    static func parseCandidates(_ filename: String, contextURL: URL? = nil) -> [ParsedMediaMetadata] {
        let url = contextURL ?? URL(fileURLWithPath: filename)
        let originalFilename = contextURL?.lastPathComponent ?? url.lastPathComponent
        let parserInput = contextURL?.path ?? filename
        var results = [ParsedMediaMetadata]()

        if Prefs.filenameParserMode == .appleIntelligence,
           #available(macOS 26.0, *),
           AppleIntelligenceParser.isAvailable {
            results.append(contentsOf: AppleIntelligenceParser.parseSynchronously(
                pathOrFilename: parserInput,
                originalFilename: originalFilename
            ))
        }

        results.append(contentsOf: SublerFilenameParser.parse(from: url))
        results.append(contentsOf: RegexFilenameParser.parse(from: url))
        results.append(contentsOf: RulesBasedFilenameParser.parseNew(
            parserInput,
            originalFilename: originalFilename
        ))
        return rankCandidates(results, filename: url.deletingPathExtension().lastPathComponent)
    }

    static func bestSearchTerms(from candidates: [ParsedMediaMetadata]) -> MetadataSearchTerms {
        for candidate in candidates where candidate.isSelectableCandidate {
            guard let title = candidate.title else { continue }
            switch candidate.mediaType {
            case .movie:
                return .movie(title: title)
            case .tv:
                return .tvShow(seriesName: title, season: candidate.season, episode: candidate.episode)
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
                confidence: .high,
                collector: source
            )]
        case .tvShow(let title, let season, let episode):
            return [ParsedMediaMetadata(
                originalFilename: originalFilename,
                title: title,
                mediaType: .tv,
                year: nil,
                season: season,
                episode: episode,
                confidence: .high,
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
        var season = fields["season"].flatMap(Int.init)
        var episode = fields["episode"].flatMap { Int($0) ?? Double($0).map(Int.init) }
        var year = fields["year"].flatMap(Int.init)

        // A compact "season/episode" parse can mistake a bare release year such
        // as 1981 for S19E81. Confirm the original filename contains that exact
        // four-digit token, then treat it as a year unless the digits are
        // explicitly marked as an episode pattern (for example, S19E81 or 19x81).
        if let parsedSeason = season, let parsedEpisode = episode,
           let combinedYear = Int(String(format: "%02d%02d", parsedSeason, parsedEpisode)),
           (1900...2099).contains(combinedYear),
           originalFilename.range(of: "\\b\(combinedYear)\\b", options: .regularExpression) != nil,
           originalFilename.range(
                of: #"(?i)(?:s|season)\s*\d{1,2}\s*e\s*\d{1,2}|\b\d{1,2}x\d{1,2}\b"#,
                options: .regularExpression
           ) == nil
        {
            year = year ?? combinedYear
            season = nil
            episode = nil
        }

        let isTV = (fields["isTV"] == "1" || fields["type"] == "episode")
            && !(season == nil && episode == nil && year != nil)
            || season != nil || episode != nil || fields["dvd"] != nil
        let title = [fields["title"], fields["name"], fields["movie"]]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
            .map { ($0 as NSString).lastPathComponent }
        guard let title else { return [] }

        let confidence: ParsedMediaMetadata.Confidence
        if isTV, season != nil, episode != nil {
            confidence = .high
        } else if !isTV, year != nil || fields["imdb"] != nil {
            confidence = .high
        } else {
            confidence = .medium
        }

        return [ParsedMediaMetadata(
            originalFilename: originalFilename,
            title: title,
            mediaType: isTV ? .tv : .movie,
            year: year,
            season: season,
            episode: episode,
            confidence: confidence,
            collector: source
        )]
    }

    static func rankCandidates(_ candidates: [ParsedMediaMetadata], filename: String) -> [ParsedMediaMetadata] {
        var ranked = candidates
        let hasHighConfidenceAIResult = ranked.contains {
            $0.collector == .appleIntelligence && $0.confidence == .high
        }
        if hasHighConfidenceAIResult {
            ranked.removeAll {
                [.sublerFilename, .regexFilename, .rulesBasedFilename].contains($0.collector)
                    && $0.title.map { isFilenameEcho($0, filename: filename) } == true
            }
        }

        return ranked.enumerated()
            .sorted {
                if $0.element.collector.trustWeight != $1.element.collector.trustWeight {
                    return $0.element.collector.trustWeight > $1.element.collector.trustWeight
                }
                if $0.element.confidence.rank != $1.element.confidence.rank {
                    return $0.element.confidence.rank < $1.element.confidence.rank
                }
                return $0.offset < $1.offset
            }
            .map(\.element)
    }

    private static func isFilenameEcho(_ title: String, filename: String) -> Bool {
        func normalized(_ value: String) -> String {
            value.lowercased().filter { $0.isLetter || $0.isNumber }
        }
        return normalized(title) == normalized(filename)
    }

    static func collect(from url: URL) async -> [ParsedMediaMetadata] {
        let embeddedResults = EmbeddedFileMetadataParser.parse(from: url)
        if embeddedResults.contains(where: \.isCompleteEmbeddedMediaMetadata) {
            return embeddedResults
        }

        var results = await collectFilenameParsers(from: url)
        results.append(contentsOf: embeddedResults)
        let filename = url.deletingPathExtension().lastPathComponent
        return rankCandidates(results, filename: filename)
    }

    static func collectAllForDiagnostics(from url: URL) async -> [ParsedMediaMetadata] {
        var results = await collectFilenameParsers(from: url)
        results.append(contentsOf: EmbeddedFileMetadataParser.parse(from: url))
        return rankCandidates(results, filename: url.deletingPathExtension().lastPathComponent)
    }

    private static func collectFilenameParsers(from url: URL) async -> [ParsedMediaMetadata] {
        await withTaskGroup(of: [ParsedMediaMetadata].self) { group in
            group.addTask { SublerFilenameParser.parse(from: url) }
            group.addTask { RegexFilenameParser.parse(from: url) }
            group.addTask { RulesBasedFilenameParser.parseNew(url.path, originalFilename: url.lastPathComponent) }
            group.addTask {
                if #available(macOS 26.0, *) {
                    return await AppleIntelligenceParser.parse(from: url)
                }
                return []
            }

            var results = [ParsedMediaMetadata]()
            for await candidates in group {
                results.append(contentsOf: candidates)
            }
            return results
        }
    }
}

private enum EmbeddedFileMetadataParser {
    static func parse(from url: URL) -> [ParsedMediaMetadata] {
        #if SB_SANDBOX
        let fileToken = MP42SecurityAccessToken(object: url as NSURL)
        #endif

        let typeIdentifier = try? url.resourceValues(forKeys: [.typeIdentifierKey]).typeIdentifier
        let metadata: MP42Metadata?
        if ContainerFormatPolicy.opensAsMP42Representation(typeIdentifier: typeIdentifier) {
            metadata = (try? MP42File(url: url))?.metadata
        } else {
            metadata = (try? MP42FileImporter(url: url))?.metadata
        }
        guard let metadata else { return [] }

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
        guard title != nil || mediaType != .unknown || year != nil || season != nil || episode != nil else {
            return []
        }

        return [ParsedMediaMetadata(
            originalFilename: url.lastPathComponent,
            title: title,
            mediaType: mediaType,
            year: year,
            season: season,
            episode: episode,
            confidence: title == nil || (mediaKind != .movie && mediaKind != .tvShow) ? .low : .high,
            collector: .embeddedFile
        )]
    }

    private static func year(in value: String) -> Int? {
        guard let range = value.range(of: #"\b(?:18|19|20|21)\d{2}\b"#, options: .regularExpression) else { return nil }
        return Int(value[range])
    }
}
