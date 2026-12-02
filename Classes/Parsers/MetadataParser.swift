// Shared metadata candidate model and parser coordinator.

import Foundation
import MP42Foundation

enum MetadataCollectorSource: String, Hashable, Sendable {
    case appleIntelligence
    case rulesBasedFilename
    case regexFilename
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

enum MetadataParser {
    static func parse(_ filename: String, contextURL: URL? = nil) -> MetadataSearchTerms {
        bestSearchTerms(from: parseCandidates(filename, contextURL: contextURL))
    }

    static func parseCandidates(_ filename: String, contextURL: URL? = nil) -> [ParsedMediaMetadata] {
        let url = contextURL ?? URL(fileURLWithPath: filename)
        let originalFilename = contextURL?.lastPathComponent ?? url.lastPathComponent
        let parserInput = contextURL?.path ?? filename
        var results = [ParsedMediaMetadata]()

        results.append(contentsOf: SublerFilenameParser.parse(from: url))
        results.append(contentsOf: SublerRegexParser.parse(from: url))
        results.append(contentsOf: RegexFilenameParser.parse(from: url))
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
                [.sublerFilename, .sublerRegexParser, .regexFilename, .rulesBasedFilename].contains($0.collector)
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
                && [.sublerFilename, .sublerRegexParser, .rulesBasedFilename].contains(candidate.collector)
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

    static func collect(from url: URL) async -> [ParsedMediaMetadata] {
        let embeddedResults = EmbeddedFileMetadataParser.parse(from: url)
        if embeddedResults.contains(where: \.isConfidentIdentification) {
            return embeddedResults
        }

        var results = await collectFilenameParsers(from: url)
        results.append(contentsOf: embeddedResults)
        let filename = url.deletingPathExtension().lastPathComponent
        return rankCandidates(results, filename: filename)
    }

    static func collectAllForDiagnostics(from url: URL) async -> [ParsedMediaMetadata] {
        let embeddedResults = EmbeddedFileMetadataParser.parse(from: url)
        if embeddedResults.contains(where: \.isConfidentIdentification) {
            return embeddedResults
        }

        var results = await collectFilenameParsers(from: url)
        results.append(contentsOf: embeddedResults)
        return rankCandidates(results, filename: url.deletingPathExtension().lastPathComponent)
    }

    private static func collectFilenameParsers(from url: URL) async -> [ParsedMediaMetadata] {
        var results = await withTaskGroup(of: [ParsedMediaMetadata].self) { group in
            group.addTask { SublerFilenameParser.parse(from: url) }
            group.addTask { SublerRegexParser.parse(from: url) }
            group.addTask { RegexFilenameParser.parse(from: url) }
            group.addTask { RulesBasedFilenameParser.parseNew(url.path, originalFilename: url.lastPathComponent) }

            var candidates = [ParsedMediaMetadata]()
            for await parsedCandidates in group {
                candidates.append(contentsOf: parsedCandidates)
            }
            return candidates
        }

        guard Prefs.filenameParserMode == .appleIntelligence,
              !hasHighConfidenceLocalFilenameResult(in: results) else {
            return results
        }

        if #available(macOS 26.0, *) {
            results.append(contentsOf: await AppleIntelligenceParser.parse(from: url))
        }
        return results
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
