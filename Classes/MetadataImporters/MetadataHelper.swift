//
//  MetadataHelper.swift
//  Moover
//
//  Created by Damiano Galassi on 31/07/2017.
//

import Foundation

// MARK: - Filename

public enum MetadataSearchTerms {
    case none
    case movie(title: String)
    case tvShow(seriesName: String, season: Int?, episode: Int?, year: Int?)

    public var isMovie: Bool { get {
            switch self {
            case .movie:
                return true
            case .tvShow, .none:
                return false
            }
        }
    }

    public var isTVShow: Bool {
        get {
            return !self.isMovie
        }
    }
}

extension String {

    func parsedAsFilename() -> MetadataSearchTerms {
        MetadataParser.parse(self)
    }

    func parsedFilenameCandidates() -> [ParsedMediaMetadata] {
        MetadataParser.parseCandidates(self)
    }

    func trimmingWhitespacesAndNewlinews() -> String {
        return trimmingCharacters(in: CharacterSet.whitespacesAndNewlines)
    }
}
