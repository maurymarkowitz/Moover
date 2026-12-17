import Foundation
import Security

/// ChapterDB.net's public catalog. Without a key its chapter lists are previews.
public struct ChapterDBNet: ChapterService {
    private let apiKey: String?
    private let baseURL = URL(string: "https://chapterdb.net/v1")!

    public init(apiKey: String? = nil) {
        let key = (apiKey ?? Self.savedAPIKey())?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.apiKey = key?.isEmpty == false ? key : nil
    }

    private static func savedAPIKey() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.moover.chapterdb.net",
            kSecAttrAccount as String: "ChapterDB.net",
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public func search(query: ChapterLookupQuery) -> [ChapterResult] {
        guard case .results(let results) = searchDetailed(query: query) else { return [] }
        return results
    }

    public func searchDetailed(query: ChapterLookupQuery) -> ChapterServiceResponse {
        let title = query.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return .noResults }
        guard var components = URLComponents(url: baseURL.appendingPathComponent("titles"), resolvingAgainstBaseURL: false) else {
            return .failure(.invalidResponse)
        }
        components.queryItems = [URLQueryItem(name: "q", value: title), URLQueryItem(name: "limit", value: "50")]
        guard let url = components.url else { return .failure(.invalidResponse) }
        let titles: [Title]
        switch fetch([Title].self, url: url) {
        case .success(let value): titles = value
        case .failure(let error): return .failure(error)
        }
        var results: [ChapterResult] = []
        var firstFailure: ChapterServiceFailure?
        for candidate in titles where candidate.matches(query) {
            var offset = 0
            while true {
                guard var detailsURL = URLComponents(url: baseURL.appendingPathComponent("titles/\(candidate.id)"), resolvingAgainstBaseURL: false) else {
                    firstFailure = firstFailure ?? .invalidResponse
                    break
                }
                detailsURL.queryItems = [URLQueryItem(name: "limit", value: "20"),
                                         URLQueryItem(name: "offset", value: String(offset))]
                guard let pageURL = detailsURL.url else { firstFailure = firstFailure ?? .invalidResponse; break }
                switch fetch(TitleDetail.self, url: pageURL) {
                case .failure(let error):
                    firstFailure = firstFailure ?? error
                    offset = -1
                case .success(let detail):
                    results.append(contentsOf: Self.results(from: detail, fallbackTitle: title, authenticated: apiKey != nil))
                    offset = detail.releases.count < 20 ? -1 : offset + detail.releases.count
                }
                if offset < 0 { break }
            }
        }
        if !results.isEmpty { return .results(results.sorted { $0.voteScore > $1.voteScore }) }
        if let firstFailure { return .failure(firstFailure) }
        return .noResults
    }

    struct Title: Decodable {
        let id: Int
        let mediaType: String
        let name: String?
        let seriesName: String?
        let year: Int?
        let season: Int?
        let episode: Int?

        func matches(_ query: ChapterLookupQuery) -> Bool {
            if query.mediaType == .movie {
                return mediaType == "movie" && (query.year == nil || year == nil || year == query.year)
            }
            guard mediaType != "movie", let season = query.season, let episode = query.episode else { return false }
            return self.season == season && self.episode == episode
        }
    }

    struct TitleDetail: Decodable {
        let title: Title
        let releases: [Release]
    }

    struct Release: Decodable {
        let durationMs: UInt64?
        let chapterSets: [ChapterSet]
    }

    struct ChapterSet: Decodable {
        let id: UInt64
        let confirmations: Int?
        let status: String?
        let names: String?
        let chapters: [Entry]
        let chaptersTotal: Int?
        let chapterCount: Int?
        let chaptersPreview: Bool?
    }

    struct Entry: Decodable {
        let startMs: UInt64
        let name: String?
        let kind: String?
    }

    static func results(from detail: TitleDetail, fallbackTitle: String, authenticated: Bool = false) -> [ChapterResult] {
        let title = detail.title.name ?? fallbackTitle
        return detail.releases.flatMap { release in
            release.chapterSets.compactMap { set in
                guard set.status != "rejected" else { return nil }
                let chapters = set.chapters.filter { $0.kind == nil || $0.kind == "chapter" }
                    .map { Chapter(name: $0.name ?? "", timestamp: $0.startMs) }
                    .sorted { $0.timestamp < $1.timestamp }
                let total = set.chaptersTotal ?? set.chapterCount
                let preview = set.chaptersPreview == true || (total.map { $0 > set.chapters.count } ?? (set.chaptersPreview == nil && !authenticated))
                guard !chapters.isEmpty else { return nil }
                return ChapterResult(title: title, duration: release.durationMs ?? 0, id: set.id,
                                     confimations: UInt(max(0, set.confirmations ?? 0)), chapters: chapters,
                                     note: set.names == "unnamed" || set.names == "markers" ? "No chapter names" : nil,
                                     year: detail.title.year, catalogTitle: detail.title.seriesName,
                                     isPreview: preview, totalChapterCount: total)
            }
        }
    }

    private func fetch<T: Decodable>(_ type: T.Type, url: URL) -> Result<T, ChapterServiceFailure> {
        let headers = apiKey.map { ["X-API-Key": $0] } ?? [:]
        switch ChapterServiceHTTP.get(url, headers: headers) {
        case .failure(let error): return .failure(error)
        case .success(let data):
            do {
                let decoder = JSONDecoder()
                decoder.keyDecodingStrategy = .convertFromSnakeCase
                return .success(try decoder.decode(type, from: data))
            } catch {
                return .failure(.malformedResponse)
            }
        }
    }
}
