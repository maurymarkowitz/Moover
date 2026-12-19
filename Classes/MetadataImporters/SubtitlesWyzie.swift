//
//  SubtitlesWyzie.swift
//  Moover
//

import Foundation

/// Searches Wyzie Subs using an API key supplied by the caller.
public struct SubtitlesWyzie: SubtitleService {
    private let apiKey: String
    private let endpoint = "https://sub.wyzie.io/search"

    public init(apiKey: String) {
        self.apiKey = apiKey
    }

    public func search(query: SubtitleLookupQuery) -> [SubtitlesResult] {
        guard case .results(let results) = searchDetailed(query: query) else { return [] }
        return results
    }

    public func searchDetailed(query: SubtitleLookupQuery) -> SubtitleServiceResponse {
        guard let identifier = query.imdbID ?? query.tmdbID else {
            return .failure(.requestFailed("Wyzie requires an IMDb or TMDB ID to search."))
        }
        guard var components = URLComponents(string: endpoint) else {
            return .failure(.invalidResponse)
        }

        var items = [
            URLQueryItem(name: "id", value: identifier),
            URLQueryItem(name: "key", value: apiKey)
        ]

        if let language = query.language, !language.isEmpty {
            items.append(URLQueryItem(name: "language", value: language))
        }
        if let season = query.season, let episode = query.episode {
            items.append(URLQueryItem(name: "season", value: String(season)))
            items.append(URLQueryItem(name: "episode", value: String(episode)))
        }

        let videoFileName = query.videoFileName ?? query.fileURL.lastPathComponent
        if !videoFileName.isEmpty {
            items.append(URLQueryItem(name: "video", value: videoFileName))
        }

        let hash = query.openSubtitlesHash ?? (query.hashCalculationCompleted ? nil : (try? openSubtitlesHash(for: query.fileURL)))
        if let hash, !hash.isEmpty {
            items.append(URLQueryItem(name: "hash", value: hash))
        }

        components.queryItems = items
        guard let url = components.url else {
            return .failure(.invalidResponse)
        }

        let data: Data
        switch SubtitleServiceHTTP.get(url, cancellation: query.cancellation) {
        case .success(let responseData):
            data = responseData
        case .failure(.httpStatus(404)):
            return .noResults
        case .failure(let error):
            return .failure(error)
        }

        do {
            let results = try JSONDecoder().decode([WyzieSubtitle].self, from: data).compactMap(\.result)
            return results.isEmpty ? .noResults : .results(results)
        } catch {
            return .failure(.malformedResponse)
        }
    }
}

private struct WyzieSubtitle: Decodable {
    let id: String
    let url: URL
    let format: String?
    let encoding: String?
    let display: String?
    let language: String
    let media: String?
    let isHearingImpaired: Bool?
    let source: String?
    let release: String?
    let releases: [String]?
    let fileName: String?
    let downloadCount: Int?
    let origin: String?
    let matchedRelease: String?
    let matchedFilter: String?
    let ai: Bool?
    let machine: Bool?
    let match: SubtitlesResult.Score?
    let quality: SubtitlesResult.Score?
    let rank: SubtitlesResult.Score?

    var result: SubtitlesResult? {
        SubtitlesResult(
            id: id,
            downloadURL: url,
            language: language,
            displayLanguage: display,
            format: format,
            encoding: encoding,
            media: media,
            source: source,
            release: release,
            releases: releases ?? [],
            fileName: fileName,
            isHearingImpaired: isHearingImpaired ?? false,
            downloadCount: downloadCount,
            origin: origin,
            matchedRelease: matchedRelease,
            matchedFilter: matchedFilter,
            isAI: ai ?? false,
            isMachineTranslated: machine ?? false,
            match: match,
            quality: quality,
            rank: rank
        )
    }
}
