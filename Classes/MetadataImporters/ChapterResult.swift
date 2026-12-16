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
        let normalizedTitle = title.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ")
        guard !normalizedTitle.isEmpty else { return [] }
        return results.filter { result in
            let candidateTitle = (result.catalogTitle ?? result.title).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
                .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ")
            guard candidateTitle == normalizedTitle, result.hasDescriptiveNames, !result.chapters.isEmpty else { return false }
            if let year, let resultYear = result.year, year != resultYear { return false }
            if existingCount > 0 && result.chapters.count != existingCount { return false }
            if duration > 0 && result.chapters.contains(where: { $0.timestamp >= duration }) { return false }
            return true
        }.sorted { $0.voteScore > $1.voteScore }
    }

    public init(title: String, duration: UInt64, id: UInt64, confimations: UInt,
                chapters: [Chapter], providerID: String? = nil, note: String? = nil,
                upvotes: Int? = nil, downvotes: Int? = nil, year: Int? = nil, catalogTitle: String? = nil) {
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
    }
}
