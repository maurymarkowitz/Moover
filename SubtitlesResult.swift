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
