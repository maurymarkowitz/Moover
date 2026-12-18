//
//  ChapterImporter.swift
//  Moover
//
//  Created by Damiano Galassi on 31/07/2017.
//

import Foundation

public protocol ChapterService {
    func search(query: ChapterLookupQuery) -> [ChapterResult]
    func searchDetailed(query: ChapterLookupQuery) -> ChapterServiceResponse
}

public extension ChapterService {
    func searchDetailed(query: ChapterLookupQuery) -> ChapterServiceResponse {
        let results = search(query: query)
        return results.isEmpty ? .noResults : .results(results)
    }
}

public enum ChapterServiceResponse {
    case results([ChapterResult])
    case noResults
    case failure(ChapterServiceFailure)
}

public enum ChapterServiceFailure: Error {
    case requestFailed(String)
    case invalidResponse
    case httpStatus(Int)
    case malformedResponse
}

extension ChapterServiceFailure: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .requestFailed(let message): return message
        case .invalidResponse: return "The chapter service returned an invalid response."
        case .httpStatus(let status): return "The chapter service returned HTTP status \(status)."
        case .malformedResponse: return "The chapter service returned data that Moover could not read."
        }
    }
}

enum ChapterServiceHTTP {
    static func get(_ url: URL, headers: [String: String] = [:]) -> Result<Data, ChapterServiceFailure> {
        var request = URLRequest(url: url)
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }

        let semaphore = DispatchSemaphore(value: 0)
        var data: Data?
        var response: URLResponse?
        var requestError: Error?
        URLSession.shared.dataTask(with: request) { receivedData, receivedResponse, error in
            data = receivedData
            response = receivedResponse
            requestError = error
            semaphore.signal()
        }.resume()
        semaphore.wait()

        if let requestError {
            return .failure(.requestFailed(requestError.localizedDescription))
        }
        guard let httpResponse = response as? HTTPURLResponse else {
            return .failure(.invalidResponse)
        }
        guard (200..<300).contains(httpResponse.statusCode) else {
            return .failure(.httpStatus(httpResponse.statusCode))
        }
        guard let data else { return .failure(.malformedResponse) }
        return .success(data)
    }
}

public struct ChapterLookupQuery {
    public enum MediaType: Equatable {
        case movie
        case tv
    }

    public let title: String
    public let duration: UInt64
    public let mediaType: MediaType
    public let year: Int?
    public let season: Int?
    public let episode: Int?
    public let tvdbID: String?
    public let imdbID: String?

    public init(title: String, duration: UInt64, mediaType: MediaType = .movie,
                year: Int? = nil, season: Int? = nil, episode: Int? = nil,
                tvdbID: String? = nil, imdbID: String? = nil) {
        self.title = title
        self.duration = duration
        self.mediaType = mediaType
        self.year = year
        self.season = season
        self.episode = episode
        self.tvdbID = tvdbID
        self.imdbID = imdbID
    }
}

public enum ChapterDatabase: String, CaseIterable {
    case plex
    case chaptersDBCom
    case chapterDBNet

    /// Providers currently offered in preferences and used for chapter searches.
    public static let availableCases: [ChapterDatabase] = [.plex, .chaptersDBCom]

    public static func availableCase(for rawValue: String) -> ChapterDatabase {
        availableCases.first(where: { $0.rawValue == rawValue }) ?? .chaptersDBCom
    }

    public var displayName: String {
        switch self {
        case .plex: return "ChapterDB.org"
        case .chaptersDBCom: return "ChaptersDB.com"
        case .chapterDBNet: return "ChapterDB.net"
        }
    }

    public var service: ChapterService {
        switch self {
        case .plex: return ChapterDBPlex()
        case .chaptersDBCom: return ChaptersDBCom()
        case .chapterDBNet: return ChapterDBNet()
        }
    }
}

public enum ChapterSearch {
    case search(service: ChapterService, query: ChapterLookupQuery)

    public func search(completionHandler: @escaping (ChapterServiceResponse) -> Void) -> Runnable {
        switch self {
        case let .search(service, query):
            return RunnableTask(search: service.searchDetailed(query: query),
                                              completionHandler: completionHandler)
        }
    }
}
