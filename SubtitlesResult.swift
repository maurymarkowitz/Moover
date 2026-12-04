//
//  SubtitlesResult.swift
//  Moover
//

import Foundation

public struct SubtitlesResult {
    public struct Score: Decodable {
        public let score: Int?
        public let reasons: [String]?
        public let flags: [String]?

        public init(score: Int? = nil, reasons: [String]? = nil, flags: [String]? = nil) {
            self.score = score
            self.reasons = reasons
            self.flags = flags
        }
    }

    public let id: String
    /// Direct link, when supplied by the provider. OpenSubtitles resolves this on demand.
    public let downloadURL: URL?
    public let openSubtitlesFileID: Int?
    public let language: String
    public let displayLanguage: String?
    public let format: String?
    public let encoding: String?
    public let media: String?
    public let source: String?
    public let release: String?
    public let releases: [String]
    public let fileName: String?
    public let isHearingImpaired: Bool
    public let downloadCount: Int?
    public let origin: String?
    public let matchedRelease: String?
    public let matchedFilter: String?
    public let isAI: Bool
    public let isMachineTranslated: Bool
    public let match: Score?
    public let quality: Score?
    public let rank: Score?

    public init(
        id: String,
        downloadURL: URL?,
        language: String,
        openSubtitlesFileID: Int? = nil,
        displayLanguage: String? = nil,
        format: String? = nil,
        encoding: String? = nil,
        media: String? = nil,
        source: String? = nil,
        release: String? = nil,
        releases: [String] = [],
        fileName: String? = nil,
        isHearingImpaired: Bool = false,
        downloadCount: Int? = nil,
        origin: String? = nil,
        matchedRelease: String? = nil,
        matchedFilter: String? = nil,
        isAI: Bool = false,
        isMachineTranslated: Bool = false,
        match: Score? = nil,
        quality: Score? = nil,
        rank: Score? = nil
    ) {
        self.id = id
        self.downloadURL = downloadURL
        self.openSubtitlesFileID = openSubtitlesFileID
        self.language = language
        self.displayLanguage = displayLanguage
        self.format = format
        self.encoding = encoding
        self.media = media
        self.source = source
        self.release = release
        self.releases = releases
        self.fileName = fileName
        self.isHearingImpaired = isHearingImpaired
        self.downloadCount = downloadCount
        self.origin = origin
        self.matchedRelease = matchedRelease
        self.matchedFilter = matchedFilter
        self.isAI = isAI
        self.isMachineTranslated = isMachineTranslated
        self.match = match
        self.quality = quality
        self.rank = rank
    }
}

/// Shared ordering for automatic selection and the manual results menu.
enum SubtitleRanking {
    static func ordered(_ results: [SubtitlesResult], fileName: String, language: String) -> [SubtitlesResult] {
        let requested = language.lowercased().replacingOccurrences(of: "_", with: "-")
        let base = requested.split(separator: "-").first.map(String.init) ?? requested
        func components(_ value: String) -> Set<String> {
            Set(value.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty })
        }
        let video = components(fileName)
        func scores(_ result: SubtitlesResult) -> [Int] {
            let candidateLanguage = result.language.lowercased().replacingOccurrences(of: "_", with: "-")
            let release = components(([result.release, result.fileName, result.origin].compactMap { $0 } + result.releases).joined(separator: " "))
            let resolutions: Set<String> = ["480p", "576p", "720p", "1080p", "2160p"]
            let resolutionMatch = !video.intersection(resolutions).intersection(release).isEmpty
            return [
                candidateLanguage == requested ? 2 : (candidateLanguage.split(separator: "-").first.map(String.init) == base ? 1 : 0),
                result.matchedFilter?.lowercased().contains("hash") == true ? 1 : 0,
                result.isAI || result.isMachineTranslated ? 0 : 1,
                resolutionMatch ? 1 : 0,
                max(0, min(100, result.match?.score ?? 0)),
                video.intersection(release).count,
                result.isHearingImpaired ? 0 : 1,
                result.downloadCount ?? 0
            ]
        }
        // Preserve provider order when every ranking signal ties.
        return results.enumerated().filter {
            let code = $0.element.language.lowercased().replacingOccurrences(of: "_", with: "-")
            let supported = ["srt", "ass", "ssa"].contains($0.element.format?.lowercased() ?? "srt")
                || ($0.element.source == "SubSource" && $0.element.format?.lowercased() == "zip")
            return supported && code.split(separator: "-").first.map(String.init) == base
        }.sorted { left, right in
            let lhs = scores(left.element), rhs = scores(right.element)
            return lhs == rhs ? left.offset < right.offset : rhs.lexicographicallyPrecedes(lhs)
        }.map(\.element)
    }

    static func archiveCandidate(_ candidates: [PendingQueueSubtitle], for fileName: String, season: Int?, episode: Int?) -> PendingQueueSubtitle? {
        let matching = candidates.filter { candidate in
            guard let episode else { return true }
            let name = candidate.title.lowercased()
            let marker = season.map { String(format: "s%02de%02d", $0, episode) } ?? String(format: "e%02d", episode)
            let episodeMatches = name.range(of: marker + "(?![0-9])", options: .regularExpression) != nil
                || name.range(of: "\\b" + String(season ?? 0) + "x" + String(format: "%02d", episode) + "(?![0-9])", options: .regularExpression) != nil
            return episodeMatches
        }
        // A single-file release was already filtered by the provider's episode query.
        if candidates.count == 1 { return candidates.first }
        return matching.sorted {
            func overlap(_ title: String) -> Int {
                let video = Set(fileName.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty })
                return video.intersection(title.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted)).count
            }
            return overlap($0.title) > overlap($1.title)
        }.first
    }
}
