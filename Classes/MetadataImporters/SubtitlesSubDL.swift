import Foundation

/// SubDL API v2. Uses individual unpacked files so selections can be imported without ZIP extraction.
public struct SubtitlesSubDL: SubtitleService {
    private let apiKey: String

    public init(apiKey: String) {
        self.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func search(query: SubtitleLookupQuery) -> [SubtitlesResult] {
        guard case .results(let results) = searchDetailed(query: query) else { return [] }
        return results
    }

    public func searchDetailed(query: SubtitleLookupQuery) -> SubtitleServiceResponse {
        guard !apiKey.isEmpty else {
            return .failure(.requestFailed("SubDL requires an API key to search."))
        }
        guard var components = URLComponents(string: "https://api.subdl.com/api/v2/subtitles/search") else {
            return .failure(.invalidResponse)
        }
        var items = [
            URLQueryItem(name: "unpack", value: "1"),
            URLQueryItem(name: "subs_per_page", value: "30"),
            URLQueryItem(name: "type", value: query.mediaType?.rawValue ?? (query.season != nil || query.episode != nil ? "tv" : "movie"))
        ]
        if let imdbID = query.imdbID, !imdbID.isEmpty {
            let digits = imdbID.lowercased().hasPrefix("tt") ? String(imdbID.dropFirst(2)) : imdbID
            guard let number = Int(digits), number > 0 else {
                return .failure(.requestFailed("SubDL requires a valid IMDb ID."))
            }
            let identifier = String(number)
            items.append(URLQueryItem(name: "imdb_id", value: "tt" + String(repeating: "0", count: max(0, 7 - identifier.count)) + identifier))
        } else if let tmdbID = query.tmdbID, !tmdbID.isEmpty {
            items.append(URLQueryItem(name: "tmdb_id", value: tmdbID))
        } else {
            let filename = query.videoFileName ?? query.fileURL.lastPathComponent
            guard !filename.isEmpty else {
                return .failure(.requestFailed("SubDL requires a media ID or filename to search."))
            }
            items.append(URLQueryItem(name: "file_name", value: filename))
        }
        if let language = query.language, !language.isEmpty {
            items.append(URLQueryItem(name: "languages", value: language.lowercased()))
        }
        if let season = query.season { items.append(URLQueryItem(name: "season", value: String(season))) }
        if let episode = query.episode { items.append(URLQueryItem(name: "episode", value: String(episode))) }
        components.queryItems = items.sorted { $0.name < $1.name }
        guard let url = components.url else { return .failure(.invalidResponse) }
        switch SubtitleServiceHTTP.get(url, headers: ["Authorization": "Bearer " + apiKey, "Accept": "application/json"], cancellation: query.cancellation) {
        case .failure(let error):
            return .failure(error)
        case .success(let data):
            do {
                let response = try JSONDecoder().decode(SubDLSearchResponse.self, from: data)
                guard response.status != false else {
                    return .failure(.requestFailed("SubDL: " + (response.message ?? response.error ?? "Search failed.")))
                }
                guard let subtitles = response.subtitles else { return .failure(.malformedResponse) }
                let results = subtitles.flatMap { $0.results(query: query) }
                if !subtitles.isEmpty && results.isEmpty {
                    return .failure(.requestFailed("SubDL returned no supported individual subtitle files for the requested episode or language."))
                }
                return results.isEmpty ? .noResults : .results(results)
            } catch {
                return .failure(.malformedResponse)
            }
        }
    }

    /// Only attach the account key to SubDL's own HTTPS download hosts.
    static func downloadRequest(for result: SubtitlesResult, apiKey: String) throws -> URLRequest {
        guard result.source == "SubDL", let url = result.downloadURL, url.scheme == "https",
              ["api.subdl.com", "dl.subdl.com"].contains(url.host?.lowercased() ?? "") else {
            throw SubtitleServiceFailure.invalidResponse
        }
        guard !apiKey.isEmpty else {
            throw SubtitleServiceFailure.requestFailed("SubDL requires an API key to download.")
        }
        var request = URLRequest(url: url)
        request.setValue(apiKey, forHTTPHeaderField: "X-API-Key")
        return request
    }
}

private struct SubDLSearchResponse: Decodable {
    let status: Bool?
    let subtitles: [SubDLSubtitle]?
    let error: String?
    let message: String?
}

private struct SubDLIdentifier: Decodable {
    let value: String

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let string = try? container.decode(String.self) {
            value = string
        } else {
            value = String(try container.decode(Int.self))
        }
    }
}

private struct SubDLSubtitle: Decodable {
    struct File: Decodable {
        let file_n_id: SubDLIdentifier?
        let name: String
        let release_name: String?
        let season: Int?
        let episode: Int?
        let language: String?
        let hi: Bool?
        let format: String?
        let url: String
    }

    let n_id: SubDLIdentifier?
    let name: String?
    let release_name: String?
    let language: String?
    let lang: String?
    let hi: Bool?
    let full_season: Bool?
    let season: Int?
    let episode: Int?
    let unpack_files: [File]?

    func results(query: SubtitleLookupQuery) -> [SubtitlesResult] {
        if let files = unpack_files, !files.isEmpty {
            return files.compactMap { file in
                // Never silently choose an unrelated episode from a season pack.
                if let requested = query.season, let actual = file.season ?? season, requested != actual { return nil }
                if let requested = query.episode {
                    guard let actual = file.episode ?? (full_season == true ? nil : episode),
                          actual == requested else { return nil }
                }
                let code = Self.languageCode(file.language ?? language ?? lang ?? query.language ?? "und")
                if let requested = query.language, !requested.isEmpty,
                   !requested.lowercased().split(separator: ",").contains(Substring(code)) { return nil }
                let format = (file.format ?? (file.name as NSString).pathExtension).lowercased()
                guard ["srt", "ass", "ssa"].contains(format), let url = Self.downloadURL(file.url) else { return nil }
                return SubtitlesResult(
                    id: "subdl:\(n_id?.value ?? name ?? ""):\(file.file_n_id?.value ?? file.name)",
                    downloadURL: url, language: code,
                    displayLanguage: Locale.current.localizedString(forLanguageCode: code),
                    format: format, source: "SubDL",
                    release: file.release_name ?? release_name,
                    fileName: file.name, isHearingImpaired: file.hi ?? hi ?? false
                )
            }
        }
        // The v2 download endpoint can return a single file directly. Avoid ambiguous packs.
        guard full_season != true, let identifier = n_id?.value,
              !identifier.isEmpty, identifier.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) else { return [] }
        if let requested = query.season, let actual = season, requested != actual { return [] }
        if let requested = query.episode, episode != requested { return [] }
        let code = Self.languageCode(language ?? lang ?? query.language ?? "und")
        if let requested = query.language, !requested.isEmpty,
           !requested.lowercased().split(separator: ",").contains(Substring(code)) { return [] }
        guard let url = URL(string: "https://api.subdl.com/api/v2/subtitles/\(identifier)/download?format=file") else { return [] }
        let extensionName = ((name ?? "") as NSString).pathExtension.lowercased()
        return [SubtitlesResult(
            id: "subdl:" + identifier, downloadURL: url, language: code,
            displayLanguage: Locale.current.localizedString(forLanguageCode: code),
            format: ["srt", "ass", "ssa"].contains(extensionName) ? extensionName : "srt",
            source: "SubDL", release: release_name, fileName: name, isHearingImpaired: hi ?? false
        )]
    }

    private static func downloadURL(_ path: String) -> URL? {
        guard let base = URL(string: "https://dl.subdl.com"),
              let url = URL(string: path, relativeTo: base)?.absoluteURL,
              url.scheme == "https", ["dl.subdl.com", "api.subdl.com"].contains(url.host?.lowercased() ?? ""),
              url.pathExtension.lowercased() != "zip" else { return nil }
        return url
    }

    private static func languageCode(_ language: String) -> String {
        let value = language.lowercased().replacingOccurrences(of: "_", with: "-")
        let english = Locale(identifier: "en")
        if let code = Locale.LanguageCode.isoLanguageCodes.first(where: {
            english.localizedString(forLanguageCode: $0.identifier)?.lowercased() == value
        }) { return code.identifier }
        return value
    }
}
