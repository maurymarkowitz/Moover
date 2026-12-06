import Foundation

/// SubSource v1: resolve a title/season first, then list its subtitles.
public struct SubtitlesSubSource: SubtitleService {
    private let apiKey: String
    private let baseURL = "https://api.subsource.net/api/v1"

    public init(apiKey: String) {
        self.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func search(query: SubtitleLookupQuery) -> [SubtitlesResult] {
        guard case .results(let results) = searchDetailed(query: query) else { return [] }
        return results
    }

    public func searchDetailed(query: SubtitleLookupQuery) -> SubtitleServiceResponse {
        guard !apiKey.isEmpty else { return .failure(.requestFailed("SubSource requires an API key to search.")) }
        do {
            var items: [URLQueryItem] = []
            if let imdb = query.imdbID, !imdb.isEmpty {
                let digits = imdb.lowercased().hasPrefix("tt") ? String(imdb.dropFirst(2)) : imdb
                guard let number = Int(digits), number > 0 else {
                    return .failure(.requestFailed("SubSource requires a valid IMDb ID."))
                }
                let value = String(number)
                items += [URLQueryItem(name: "searchType", value: "imdb"),
                          URLQueryItem(name: "imdb", value: "tt" + String(repeating: "0", count: max(0, 7 - value.count)) + value)]
            } else {
                let title = query.title ?? query.videoFileName ?? query.fileURL.lastPathComponent
                guard !title.isEmpty else { return .failure(.requestFailed("SubSource requires an IMDb ID or title/filename.")) }
                items += [URLQueryItem(name: "searchType", value: "text"), URLQueryItem(name: "q", value: title)]
            }
            if let season = query.season { items.append(URLQueryItem(name: "season", value: String(season))) }
            if let year = query.year { items.append(URLQueryItem(name: "year", value: String(year))) }
            if let type = query.mediaType {
                items.append(URLQueryItem(name: "type", value: type == .tv ? "series" : "movie"))
            }
            let movieResponse: SubSourceResponse<[SubSourceMovie]> = try get("/movies/search", items: items, cancellation: query.cancellation)
            var movies = (movieResponse.data ?? []).filter {
                if let requested = query.season, let actual = $0.season, requested != actual { return false }
                if let requested = query.year, let actual = $0.releaseYear, requested != actual { return false }
                if query.mediaType == .movie, $0.type != "movie" { return false }
                if query.mediaType == .tv, !["series", "tvseries", "tv"].contains($0.type) { return false }
                if query.imdbID == nil, let tmdb = query.tmdbID { return $0.tmdbId?.value == tmdb }
                return true
            }
            if movies.count > 1, let title = query.title {
                let exact = movies.filter { $0.title.compare(title, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
                if !exact.isEmpty { movies = exact }
            }
            var seen = Set<Int>()
            movies = movies.filter { seen.insert($0.movieId).inserted }
            guard let movie = movies.first else { return .noResults }
            guard movies.count == 1 else {
                return .failure(.requestFailed("SubSource found several titles. Set the title, year, or season before searching again."))
            }

            let codes = (query.language ?? "en").split(separator: ",").map {
                String($0).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            }
            var results: [SubtitlesResult] = []
            for code in codes where !code.isEmpty {
                let baseCode = code.split(separator: "-").first.map(String.init) ?? code
                guard let language = Locale(identifier: "en").localizedString(forLanguageCode: baseCode) else {
                    return .failure(.requestFailed("SubSource does not recognize the requested language code: " + code))
                }
                let response: SubSourceResponse<[SubSourceSubtitle]> = try get("/subtitles", items: [
                    URLQueryItem(name: "movieId", value: String(movie.movieId)),
                    URLQueryItem(name: "language", value: language.lowercased()),
                    URLQueryItem(name: "limit", value: "100")
                ], cancellation: query.cancellation)
                results += (response.data ?? []).compactMap { subtitle in
                    guard subtitle.subtitleId > 0,
                          let url = URL(string: baseURL + "/subtitles/\(subtitle.subtitleId)/download") else { return nil }
                    let releases = subtitle.releaseInfo ?? []
                    return SubtitlesResult(
                        id: "subsource:\(subtitle.subtitleId)", downloadURL: url, language: baseCode,
                        displayLanguage: Locale.current.localizedString(forLanguageCode: baseCode),
                        format: "zip", media: movie.title, source: "SubSource",
                        release: releases.isEmpty ? movie.title : releases.joined(separator: " "),
                        releases: releases, isHearingImpaired: subtitle.hearingImpaired ?? false,
                        downloadCount: subtitle.downloads, origin: subtitle.productionType
                    )
                }
            }
            return results.isEmpty ? .noResults : .results(results)
        } catch let error as SubtitleServiceFailure {
            return .failure(error)
        } catch {
            return .failure(.malformedResponse)
        }
    }

    private func get<Value: Decodable>(_ path: String, items: [URLQueryItem], cancellation: SubtitleWorkCancellation?) throws -> SubSourceResponse<Value> {
        guard var components = URLComponents(string: baseURL + path) else { throw SubtitleServiceFailure.invalidResponse }
        components.queryItems = items.sorted { $0.name < $1.name }
        guard let url = components.url else { throw SubtitleServiceFailure.invalidResponse }
        let data = try SubtitleServiceHTTP.get(url, headers: ["X-API-Key": apiKey, "Accept": "application/json"], cancellation: cancellation).get()
        let response = try JSONDecoder().decode(SubSourceResponse<Value>.self, from: data)
        guard response.success else {
            throw SubtitleServiceFailure.requestFailed("SubSource: " + (response.message ?? response.error ?? "Search failed."))
        }
        guard response.data != nil else { throw SubtitleServiceFailure.malformedResponse }
        return response
    }

    static func downloadRequest(for result: SubtitlesResult, apiKey: String) throws -> URLRequest {
        guard result.source == "SubSource", let url = result.downloadURL, url.scheme == "https",
              url.host == "api.subsource.net", url.path.hasPrefix("/api/v1/subtitles/"),
              url.path.hasSuffix("/download") else { throw SubtitleServiceFailure.invalidResponse }
        guard !apiKey.isEmpty else { throw SubtitleServiceFailure.requestFailed("SubSource requires an API key to download.") }
        var request = URLRequest(url: url)
        request.setValue(apiKey, forHTTPHeaderField: "X-API-Key")
        return request
    }
}

private struct SubSourceResponse<Value: Decodable>: Decodable {
    let success: Bool
    let data: Value?
    let message: String?
    let error: String?
}

private struct SubSourceIdentifier: Decodable {
    let value: String
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let string = try? container.decode(String.self) { value = string }
        else { value = String(try container.decode(Int.self)) }
    }
}

private struct SubSourceMovie: Decodable {
    let movieId: Int
    let title: String
    let type: String
    let releaseYear: Int?
    let tmdbId: SubSourceIdentifier?
    let season: Int?
}

private struct SubSourceSubtitle: Decodable {
    let subtitleId: Int
    let releaseInfo: [String]?
    let hearingImpaired: Bool?
    let downloads: Int?
    let productionType: String?
}
