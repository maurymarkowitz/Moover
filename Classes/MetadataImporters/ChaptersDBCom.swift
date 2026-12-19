//
//  ChaptersDBCom.swift
//  Moover
//
//  Created by Maury Markowitz on 2026-12-01.
//

import Foundation
import MP42Foundation

public struct ChaptersDBCom: ChapterService {
    private let baseURL = URL(string: "https://chaptersdb.com/api/v1")!

    public init() {}

    public func search(query: ChapterLookupQuery) -> [ChapterResult] {
        guard case .results(let results) = searchDetailed(query: query) else { return [] }
        return results
    }

    public func searchDetailed(query: ChapterLookupQuery) -> ChapterServiceResponse {
        let searchResponse: SearchResponse
        switch searchCatalog(query: query) {
        case .success(let response): searchResponse = response
        case .failure(let error): return .failure(error)
        }

        let candidates = searchResponse.results
            .filter { query.mediaType == .movie ? $0.type == "movie" : $0.type == "tv" }
            .sorted { first, second in
                let firstYearMatch = first.year.flatMap(Int.init) == query.year
                let secondYearMatch = second.year.flatMap(Int.init) == query.year
                return firstYearMatch && !secondYearMatch
            }

        guard !candidates.isEmpty else { return .noResults }
        var results: [ChapterResult] = []
        var firstFailure: ChapterServiceFailure?
        for item in candidates {
            let candidateResponse = query.mediaType == .movie
                ? movieChapterResults(for: item, query: query)
                : episodeChapterResults(for: item, query: query)
            switch candidateResponse {
            case .success(let candidateResults): results.append(contentsOf: candidateResults)
            case .failure(let error): firstFailure = firstFailure ?? error
            }
        }
        if !results.isEmpty { return .results(results) }
        if let firstFailure { return .failure(firstFailure) }
        return .noResults
    }

    private struct SearchResponse: Decodable {
        let results: [CatalogItem]
    }

    private struct CatalogItem: Decodable {
        let id: String
        let slug: String?
        let title: String
        let type: String
        let year: String?
        let tvdbId: String?
        let imdbId: String?
    }

    private struct ShowDetails: Decodable {
        let id: String
        let slug: String?
        let title: String
        let type: String
        let chapters: [ChapterSet]?
        let episodes: [Episode]?
    }

    private struct Episode: Decodable {
        let id: String
        let slug: String?
        let title: String
        let tvdbId: String?
    }

    private struct EpisodeChapters: Decodable {
        let episodeTitle: String?
        let chapters: [ChapterSet]
    }

    private struct ChapterSet: Decodable {
        let id: String
        let entries: [Entry]
        let note: String?
        let upvotes: Int?
        let downvotes: Int?
    }

    private struct Entry: Decodable {
        let time: String
        let name: String
    }

    private func searchCatalog(query: ChapterLookupQuery) -> Result<SearchResponse, ChapterServiceFailure> {
        var components = URLComponents(url: baseURL.appendingPathComponent("search"), resolvingAgainstBaseURL: false)
        components?.queryItems = [
            URLQueryItem(name: "q", value: query.title),
            URLQueryItem(name: "type", value: query.mediaType == .movie ? "movie" : "tv"),
            URLQueryItem(name: "limit", value: "100")
        ]
        guard let url = components?.url else { return .failure(.invalidResponse) }
        return decode(SearchResponse.self, from: url)
    }

    private func movieChapterResults(for item: CatalogItem, query: ChapterLookupQuery) -> Result<[ChapterResult], ChapterServiceFailure> {
        let details: ShowDetails
        switch fetch(ShowDetails.self, path: "show/\(item.id)") {
        case .success(let value): details = value
        case .failure(let error): return .failure(error)
        }
        guard let sets = details.chapters else { return .success([]) }
        return .success(makeResults(sets, title: details.title, duration: query.duration, year: item.year.flatMap(Int.init)))
    }

    private func episodeChapterResults(for item: CatalogItem, query: ChapterLookupQuery) -> Result<[ChapterResult], ChapterServiceFailure> {
        guard let season = query.season, let episodeNumber = query.episode else { return .success([]) }
        let details: ShowDetails
        switch fetch(ShowDetails.self, path: "show/\(item.id)") {
        case .success(let value): details = value
        case .failure(let error): return .failure(error)
        }
        guard let episodes = details.episodes,
              let episode = episodes.first(where: {
                  if let tvdbID = query.tvdbID, $0.tvdbId == tvdbID { return true }
                  return episodeMatches($0, season: season, episodeNumber: episodeNumber)
              }) else { return .success([]) }
        let response: EpisodeChapters
        switch fetch(EpisodeChapters.self, path: "chapters/\(episode.id)") {
        case .success(let value): response = value
        case .failure(let error): return .failure(error)
        }

        return .success(makeResults(response.chapters,
                                    title: response.episodeTitle ?? episode.title,
                                    duration: query.duration, catalogTitle: item.title))
    }

    private func episodeMatches(_ episode: Episode, season: Int, episodeNumber: Int) -> Bool {
        let marker = String(format: "S%02dE%02d", season, episodeNumber)
        return episode.title.range(of: marker, options: [.caseInsensitive]) != nil
            || episode.slug?.range(of: marker, options: [.caseInsensitive]) != nil
    }

    private func makeResults(_ sets: [ChapterSet], title: String, duration: UInt64, year: Int? = nil, catalogTitle: String? = nil) -> [ChapterResult] {
        sets.compactMap { set in
            let chapters = set.entries.compactMap { entry -> Chapter? in
                let timestamp = TimeFromString(entry.time, 1000)
                return Chapter(name: entry.name, timestamp: timestamp)
            }.sorted { $0.timestamp < $1.timestamp }
            guard !chapters.isEmpty else { return nil }
            let confirmations = UInt(max(0, set.upvotes ?? 0))
            return ChapterResult(title: title,
                                 duration: 0,
                                 id: 0,
                                 confimations: confirmations,
                                 chapters: chapters,
                                 providerID: set.id,
                                 note: set.note,
                                 upvotes: set.upvotes,
                                 downvotes: set.downvotes,
                                 year: year, catalogTitle: catalogTitle)
        }
    }

    private func fetch<T: Decodable>(_ type: T.Type, path: String) -> Result<T, ChapterServiceFailure> {
        guard let escapedPath = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "\(baseURL.absoluteString)/\(escapedPath)") else {
            return .failure(.invalidResponse)
        }
        return decode(type, from: url)
    }

    private func decode<T: Decodable>(_ type: T.Type, from url: URL) -> Result<T, ChapterServiceFailure> {
        switch ChapterServiceHTTP.get(url) {
        case .failure(let error): return .failure(error)
        case .success(let data):
            do {
                return .success(try JSONDecoder().decode(type, from: data))
            } catch {
                return .failure(.malformedResponse)
            }
        }
    }
}
