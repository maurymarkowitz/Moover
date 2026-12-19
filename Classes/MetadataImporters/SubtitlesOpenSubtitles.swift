//
//  SubtitlesOpenSubtitles.swift
//  Moover
//

import Foundation

/// Searches OpenSubtitles.com using a caller-supplied API key.
/// An optional account token lets downloads use the account's allowance.
/// Like the other subtitle importers, synchronous searches run through SubtitleSearch.
public struct SubtitlesOpenSubtitles: SubtitleService {
    private let apiKey: String
    private let token: String?
    private let userAgent: String
    private let endpoint = "https://api.opensubtitles.com/api/v1"

    public init(apiKey: String, token: String? = nil, userAgent: String? = nil) {
        self.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        self.token = token
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        self.userAgent = userAgent ?? "Moover v\(version)"
    }

    private var headers: [String: String] {
        var values = ["Api-Key": apiKey, "User-Agent": userAgent, "Accept": "application/json"]
        if let token, !token.isEmpty {
            values["Authorization"] = "Bearer \(token)"
        }
        return values
    }

    public func search(query: SubtitleLookupQuery) -> [SubtitlesResult] {
        guard case .results(let results) = searchDetailed(query: query) else { return [] }
        return results
    }

    public func searchDetailed(query: SubtitleLookupQuery) -> SubtitleServiceResponse {
        guard !apiKey.isEmpty else {
            return .failure(.requestFailed("OpenSubtitles requires an API key to search."))
        }
        let url: URL
        do { url = try searchURL(query: query) }
        catch let error as SubtitleServiceFailure { return .failure(error) }
        catch { return .failure(.invalidResponse) }

        switch SubtitleServiceHTTP.get(url, headers: headers, cancellation: query.cancellation) {
        case .failure(let error):
            return .failure(error)
        case .success(let data):
            do {
                let response = try JSONDecoder().decode(OpenSubtitlesSearchResponse.self, from: data)
                let results = response.data.flatMap { $0.results }
                return results.isEmpty ? .noResults : .results(results)
            } catch {
                return .failure(.malformedResponse)
            }
        }
    }

    /// Shared request construction lets callers verify lookup identity without networking.
    func searchURL(query: SubtitleLookupQuery) throws -> URL {
        guard var components = URLComponents(string: endpoint + "/subtitles") else {
            throw SubtitleServiceFailure.invalidResponse
        }

        var items = [URLQueryItem]()
        if let language = query.language, !language.isEmpty {
            items.append(URLQueryItem(name: "languages", value: language.lowercased()))
        }
        let hash = query.openSubtitlesHash ?? (query.hashCalculationCompleted ? nil : (try? openSubtitlesHash(for: query.fileURL)))
        if let hash, !hash.isEmpty {
            items.append(URLQueryItem(name: "moviehash", value: hash.lowercased()))
        }
        if let imdbID = query.imdbID, !imdbID.isEmpty {
            let digits = imdbID.lowercased().hasPrefix("tt") ? String(imdbID.dropFirst(2)) : imdbID
            guard let identifier = Int(digits), identifier > 0 else {
                throw SubtitleServiceFailure.requestFailed("OpenSubtitles requires a valid numeric IMDb ID or an ID starting with tt.")
            }
            let name = query.season != nil || query.episode != nil ? "parent_imdb_id" : "imdb_id"
            items.append(URLQueryItem(name: name, value: String(identifier)))
        } else if let tmdbID = query.tmdbID, !tmdbID.isEmpty {
            // Episode searches use the parent series ID rather than an episode/movie ID.
            let name = query.season != nil || query.episode != nil ? "parent_tmdb_id" : "tmdb_id"
            items.append(URLQueryItem(name: name, value: tmdbID))
        } else {
            let filename = query.videoFileName ?? query.fileURL.lastPathComponent
            let title = (filename as NSString).deletingPathExtension
                .replacingOccurrences(of: ".", with: " ")
                .replacingOccurrences(of: "_", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !title.isEmpty {
                items.append(URLQueryItem(name: "query", value: title.lowercased()))
            }
        }
        if let season = query.season {
            items.append(URLQueryItem(name: "season_number", value: String(season)))
        }
        if let episode = query.episode {
            items.append(URLQueryItem(name: "episode_number", value: String(episode)))
        }
        guard items.contains(where: { ["moviehash", "imdb_id", "parent_imdb_id", "tmdb_id", "parent_tmdb_id", "query"].contains($0.name) }) else {
            throw SubtitleServiceFailure.requestFailed("OpenSubtitles requires a media ID, filename, or movie hash to search.")
        }
        components.queryItems = items.sorted { $0.name < $1.name }
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "%20", with: "+")
        guard let url = components.url else { throw SubtitleServiceFailure.invalidResponse }

        return url
    }

    /// Requests a temporary link only for the chosen file; searching never spends download quota.
    public func downloadURL(for result: SubtitlesResult) async throws -> URL {
        if let url = result.downloadURL { return url }
        guard !apiKey.isEmpty else {
            throw SubtitleServiceFailure.requestFailed("OpenSubtitles requires an API key to download.")
        }
        guard result.source == "OpenSubtitles", let fileID = result.openSubtitlesFileID, fileID > 0,
              let url = URL(string: endpoint + "/download") else {
            throw SubtitleServiceFailure.invalidResponse
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(OpenSubtitlesDownloadRequest(file_id: fileID, sub_format: "srt"))
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw SubtitleServiceFailure.requestFailed(error.localizedDescription)
        }
        guard let response = response as? HTTPURLResponse else {
            throw SubtitleServiceFailure.invalidResponse
        }
        guard (200..<300).contains(response.statusCode) else {
            throw SubtitleServiceFailure.httpStatus(response.statusCode)
        }
        guard let download = try? JSONDecoder().decode(OpenSubtitlesDownloadResponse.self, from: data),
              download.link.scheme == "https", download.link.host != nil else {
            throw SubtitleServiceFailure.malformedResponse
        }
        return download.link
    }
}

private struct OpenSubtitlesDownloadRequest: Encodable {
    let file_id: Int
    let sub_format: String
}

private struct OpenSubtitlesDownloadResponse: Decodable {
    let link: URL
}

private struct OpenSubtitlesSearchResponse: Decodable {
    let data: [OpenSubtitlesSubtitle]
}

private struct OpenSubtitlesSubtitle: Decodable {
    struct Attributes: Decodable {
        struct File: Decodable {
            let file_id: Int
            let file_name: String
        }

        let language: String
        let release: String?
        let hearing_impaired: Bool?
        let download_count: Int?
        let ai_translated: Bool?
        let machine_translated: Bool?
        let moviehash_match: Bool?
        let files: [File]
    }

    let id: String
    let attributes: Attributes

    var results: [SubtitlesResult] {
        attributes.files.filter { $0.file_id > 0 }.map { file in
            SubtitlesResult(
                id: "opensubtitles:\(id):\(file.file_id)",
                downloadURL: nil,
                language: attributes.language,
                openSubtitlesFileID: file.file_id,
                displayLanguage: Locale.current.localizedString(forLanguageCode: attributes.language),
                format: "srt",
                source: "OpenSubtitles",
                release: attributes.release,
                fileName: file.file_name,
                isHearingImpaired: attributes.hearing_impaired ?? false,
                downloadCount: attributes.download_count,
                matchedFilter: attributes.moviehash_match == true ? "moviehash" : nil,
                isAI: attributes.ai_translated ?? false,
                isMachineTranslated: attributes.machine_translated ?? false
            )
        }
    }
}
