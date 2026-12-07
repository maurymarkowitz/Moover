//
//  SubtitlesImporter.swift
//  Moover
//

import Foundation

public protocol SubtitleService {
    func search(query: SubtitleLookupQuery) -> [SubtitlesResult]
    func searchDetailed(query: SubtitleLookupQuery) -> SubtitleServiceResponse
    func downloadURL(for result: SubtitlesResult) async throws -> URL
}

public extension SubtitleService {
    func downloadURL(for result: SubtitlesResult) async throws -> URL {
        guard let url = result.downloadURL else {
            throw SubtitleServiceFailure.invalidResponse
        }
        return url
    }

    func searchDetailed(query: SubtitleLookupQuery) -> SubtitleServiceResponse {
        let results = search(query: query)
        return results.isEmpty ? .noResults : .results(results)
    }

    func openSubtitlesHash(for url: URL) throws -> String? {
        try SubtitleFileHash.calculate(for: url)
    }
}

/// Shared by queue setup and standalone subtitle searches.
enum SubtitleFileHash {
    /// Validation is separate from storage: malformed originals must still be retained.
    static func normalized(_ value: String) -> String? {
        guard value.utf8.count == 16, value.utf8.allSatisfy({
            (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
        }) else { return nil }
        return value.lowercased()
    }

    static func calculate(for url: URL) throws -> String? {
        let chunkSize = 65536
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }

        let fileSize = try file.seekToEnd()
        guard fileSize >= UInt64(chunkSize * 2) else { return nil }

        var hash = fileSize

        for offset in [UInt64(0), fileSize - UInt64(chunkSize)] {
            try file.seek(toOffset: offset)

            guard let data = try file.read(upToCount: chunkSize),
                  data.count == chunkSize else {
                return nil
            }

            data.withUnsafeBytes { buffer in
                for index in stride(from: 0, to: chunkSize, by: 8) {
                    let value = buffer.loadUnaligned(fromByteOffset: index, as: UInt64.self)
                    hash &+= UInt64(littleEndian: value)
                }
            }
        }

        return String(format: "%016llx", hash)
    }
}

public enum SubtitleServiceResponse {
    case results([SubtitlesResult])
    case noResults
    case failure(SubtitleServiceFailure)
}

public enum SubtitleServiceFailure: Error {
    case requestFailed(String)
    case invalidResponse
    case httpStatus(Int)
    case malformedResponse
}

extension SubtitleServiceFailure: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .requestFailed(let message): return message
        case .invalidResponse: return "The subtitle service returned an invalid response."
        case .httpStatus(let status): return "The subtitle service returned HTTP status \(status)."
        case .malformedResponse: return "The subtitle service returned data that Moover could not read."
        }
    }
}

enum SubtitleServiceHTTP {
    static func get(_ url: URL, headers: [String: String] = [:], cancellation: SubtitleWorkCancellation? = nil,
                    session: URLSession = .shared) -> Result<Data, SubtitleServiceFailure> {
        guard cancellation?.isCancelled != true else { return .failure(.requestFailed("Subtitle lookup was stopped.")) }
        var request = URLRequest(url: url)
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }

        let debugID = UUID().uuidString
        let debugSecrets = SubtitleServiceDebug.secrets(in: request)
        SubtitleServiceDebug.logRequest(request, id: debugID)
        let semaphore = DispatchSemaphore(value: 0)
        var data: Data?
        var response: URLResponse?
        var requestError: Error?
        let task = session.dataTask(with: request) { receivedData, receivedResponse, error in
            data = receivedData
            response = receivedResponse
            requestError = error
            semaphore.signal()
        }
        let handler = cancellation?.onCancel { task.cancel() }
        defer { if let handler { cancellation?.removeHandler(handler) } }
        task.resume()
        semaphore.wait()
        SubtitleServiceDebug.logResponse(data: data, response: response, error: requestError, id: debugID, secrets: debugSecrets)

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

/// Keeps subtitle diagnostics together by request ID and removes credentials before printing.
enum SubtitleServiceDebug {
    private static let credentialNames: Set<String> = [
        "key", "api-key", "api_key", "apikey", "x-api-key", "authorization", "token", "access_token", "password"
    ]

    static func secrets(in request: URLRequest) -> [String] {
        let items = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems } ?? []
        var values = items.filter { credentialNames.contains($0.name.lowercased()) }.compactMap(\.value)
        for (name, value) in request.allHTTPHeaderFields ?? [:] where credentialNames.contains(name.lowercased()) {
            values.append(value)
            if value.hasPrefix("Bearer ") { values.append(String(value.dropFirst(7))) }
        }
        return values.filter { !$0.isEmpty }.sorted { $0.count > $1.count }
    }

    static func redacted(_ text: String, secrets: [String]) -> String {
        secrets.reduce(text) { result, secret in
            var result = result.replacingOccurrences(of: secret, with: "<redacted>")
            if let encoded = secret.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
                result = result.replacingOccurrences(of: encoded, with: "<redacted>")
            }
            // JSON may escape slashes in echoed credentials.
            return result.replacingOccurrences(of: secret.replacingOccurrences(of: "/", with: "\\/"), with: "<redacted>")
        }
    }

    static func logRequest(_ request: URLRequest, id: String) {
        var components = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }
        let queryItems = components?.queryItems?.map {
            URLQueryItem(name: $0.name, value: credentialNames.contains($0.name.lowercased()) ? "<redacted>" : $0.value)
        }
        components?.queryItems = queryItems
        let headers = (request.allHTTPHeaderFields ?? [:]).map { name, value in
            "\(name): \(credentialNames.contains(name.lowercased()) ? "<redacted>" : value)"
        }.sorted().joined(separator: "\n")
        let message = """
        [Moover Subtitle Debug] Request \(id)
        \(request.httpMethod ?? "GET") \(components?.string ?? "<invalid URL>")
        \(headers)
        """
        print(redacted(message, secrets: secrets(in: request)))
    }

    static func logResponse(data: Data?, response: URLResponse?, error: Error?, id: String, secrets: [String]) {
        let body: String
        if let data,
           let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
           let prettyData = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .fragmentsAllowed]),
           let json = String(data: prettyData, encoding: .utf8) {
            body = json
        } else {
            body = data.flatMap { String(data: $0, encoding: .utf8) } ?? "<no readable response body>"
        }
        let status = (response as? HTTPURLResponse).map { String($0.statusCode) } ?? "<no HTTP response>"
        print(redacted("""
        [Moover Subtitle Debug] Response \(id)
        HTTP status: \(status)
        Error: \(error?.localizedDescription ?? "none")
        Returned collection/body:
        \(body)
        """, secrets: secrets))
    }
}

public struct SubtitleLookupQuery: Sendable {
    public enum MediaType: String, Sendable { case movie, tv }
    public let mediaType: MediaType?
    public let title: String?
    public let year: Int?
    public let fileURL: URL
    public let language: String?
    public let imdbID: String?
    public let tmdbID: String?
    public let tvdbID: String?
    public let season: Int?
    public let episode: Int?
    public let videoFileName: String?
    public let openSubtitlesHash: String?
    /// Also true when hashing was attempted but the file was too small or unreadable.
    public let hashCalculationCompleted: Bool
    var cancellation: SubtitleWorkCancellation?

    public init(
        fileURL: URL,
        mediaType: MediaType? = nil,
        title: String? = nil,
        year: Int? = nil,
        language: String? = nil,
        imdbID: String? = nil,
        tmdbID: String? = nil,
        tvdbID: String? = nil,
        season: Int? = nil,
        episode: Int? = nil,
        videoFileName: String? = nil,
        openSubtitlesHash: String? = nil,
        hashCalculationCompleted: Bool = false
    ) {
        self.fileURL = fileURL
        self.mediaType = mediaType
        self.title = title
        self.year = year
        self.language = language
        self.imdbID = imdbID
        self.tmdbID = tmdbID
        self.tvdbID = tvdbID
        self.season = season
        self.episode = episode
        self.videoFileName = videoFileName
        self.openSubtitlesHash = openSubtitlesHash
        self.hashCalculationCompleted = hashCalculationCompleted
    }
}

public enum SubtitleSearch {
    case search(service: SubtitleService, query: SubtitleLookupQuery)

    public func search(completionHandler: @escaping (SubtitleServiceResponse) -> Void) -> Runnable {
        switch self {
        case let .search(service, query):
            return RunnableTask(search: service.searchDetailed(query: query), completionHandler: completionHandler)
        }
    }
}
