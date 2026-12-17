//
//  ChapterResult.swift
//  Moover
//
//  Created by Damiano Galassi on 31/07/2017.
//

import Foundation

public struct Chapter {
    public let name: String
    public let timestamp: UInt64
}

public struct ChapterResult {
    public let title: String
    public let duration: UInt64
    public let id: UInt64
    public let confimations: UInt
    public let chapters: [Chapter]
    public let providerID: String?
    public let note: String?
    public let upvotes: Int?
    public let downvotes: Int?
    public let year: Int?
    public let catalogTitle: String?
    public let isPreview: Bool
    public let totalChapterCount: Int?

    public var confirmations: UInt { confimations }

    /// The service does not always report a source runtime; zero means unknown.
    var hasDescriptiveNames: Bool {
        let warning = note?.lowercased() ?? ""
        if warning.range(of: #"\bno\s+(?:chapter\s+)?names(?:\s+were)?\s+detected\b"#, options: .regularExpression) != nil ||
            warning.contains("no chapter names") || warning.contains("unnamed chapters") { return false }
        guard !chapters.isEmpty else { return false }
        let genericCount = chapters.filter {
            ChapterNameQuality.classify(chapters: [(title: $0.name, timestamp: $0.timestamp)]) != .high
        }.count
        return genericCount == 0 || (chapters.count >= 10 && genericCount * 10 <= chapters.count)
    }

    var voteScore: Int {
        if upvotes != nil || downvotes != nil { return (upvotes ?? 0) - (downvotes ?? 0) }
        return Int(clamping: confirmations)
    }

    static func rankedMatches(_ results: [ChapterResult], title: String, duration: UInt64,
                              existingCount: Int, year: Int? = nil) -> [ChapterResult] {
        results.filter { $0.rejectionReason(title: title, duration: duration, existingCount: existingCount, year: year) == nil }
            .sorted { $0.voteScore > $1.voteScore }
    }

    func rejectionReason(title: String, duration: UInt64, existingCount: Int, year: Int?) -> String? {
        func normalized(_ value: String) -> String {
            value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
                .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ")
        }
        if isPreview { return "incomplete preview" }
        let searchTitle = normalized(title)
        let returnedTitle = normalized(catalogTitle ?? self.title)
        if searchTitle.isEmpty || !(" " + returnedTitle + " ").contains(" " + searchTitle + " ") { return "title differs" }
        if !hasDescriptiveNames || chapters.isEmpty { return "missing or generic names" }
        if let year, let resultYear = self.year, year != resultYear { return "year differs" }
        if existingCount > 0 && chapters.count != existingCount { return "chapter count differs" }
        if duration > 0 && chapters.contains(where: { $0.timestamp >= duration }) { return "chapter marker at or beyond file duration" }
        return nil
    }

    public init(title: String, duration: UInt64, id: UInt64, confimations: UInt,
                chapters: [Chapter], providerID: String? = nil, note: String? = nil,
                upvotes: Int? = nil, downvotes: Int? = nil, year: Int? = nil, catalogTitle: String? = nil,
                isPreview: Bool = false, totalChapterCount: Int? = nil) {
        self.title = title
        self.duration = duration
        self.id = id
        self.confimations = confimations
        self.chapters = chapters
        self.providerID = providerID
        self.note = note
        self.upvotes = upvotes
        self.downvotes = downvotes
        self.year = year
        self.catalogTitle = catalogTitle
        self.isPreview = isPreview
        self.totalChapterCount = totalChapterCount
    }
}
