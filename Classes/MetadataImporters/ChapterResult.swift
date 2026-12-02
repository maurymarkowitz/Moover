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

    public var confirmations: UInt { confimations }

    public init(title: String, duration: UInt64, id: UInt64, confimations: UInt,
                chapters: [Chapter], providerID: String? = nil, note: String? = nil,
                upvotes: Int? = nil, downvotes: Int? = nil) {
        self.title = title
        self.duration = duration
        self.id = id
        self.confimations = confimations
        self.chapters = chapters
        self.providerID = providerID
        self.note = note
        self.upvotes = upvotes
        self.downvotes = downvotes
    }
}
