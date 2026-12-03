import Foundation
import Security
import MP42Foundation

/// Transient lookup state; queue setup only discovers subtitles, never downloads them.
/// Accessed on the main thread with the rest of the queue's presentation state.
final class QueueSubtitleLookup {
    enum Status {
        case waiting, searching, found, notFound, failed, notConfigured, disabled
    }

    private(set) var status: Status = .waiting
    private(set) var results: [SubtitlesResult] = []
    private(set) var message = "Waiting for metadata lookup to finish."
    private(set) var generation = UUID()

    func reset() {
        generation = UUID()
        status = .waiting
        results = []
        message = "Waiting for metadata lookup to finish."
    }

    func skip(_ status: Status, message: String) {
        self.status = status
        self.message = message
    }

    func begin() -> UUID {
        status = .searching
        message = "Searching for subtitles."
        return generation
    }

    func finish(_ responses: [(String, SubtitleServiceResponse)], generation: UUID) {
        guard self.generation == generation else { return }
        var found: [SubtitlesResult] = []
        var lines: [String] = []
        var failed = false
        for (provider, response) in responses {
            switch response {
            case .results(let results):
                found.append(contentsOf: results)
                lines.append("\(provider): \(results.count) subtitle files found.")
            case .noResults:
                lines.append("\(provider): no matching subtitles.")
            case .failure(let error):
                failed = true
                lines.append("\(provider): \(error.localizedDescription)")
            }
        }
        results = found
        status = !found.isEmpty ? .found : (failed ? .failed : .notFound)
        message = lines.joined(separator: "\n")
        if !found.isEmpty {
            message += "\nSubtitles are available online; no files have been downloaded."
        }
    }

    static func canSearch(query: SubtitleLookupQuery, metadataCompleted: Bool) -> Bool {
        metadataCompleted || hasIdentifier(query)
    }

    static func hasIdentifier(_ query: SubtitleLookupQuery) -> Bool {
        query.imdbID?.isEmpty == false || query.tmdbID?.isEmpty == false
    }

    /// Reads IDs independently of filename-parser selection, including ID-only metadata.
    static func embeddedQuery(fileURL: URL, metadata: MP42Metadata?, language: String) -> SubtitleLookupQuery? {
        guard let metadata else { return nil }
        func string(_ identifier: String) -> String? {
            metadata.metadataItemsFiltered(byIdentifier: identifier).first?.stringValue
        }
        let query = SubtitleLookupQuery(
            fileURL: fileURL,
            language: language,
            imdbID: string(MP42MetadataKeyIMDB),
            tmdbID: string(MP42MetadataKeyTMDB),
            tvdbID: string(MP42MetadataKeyTVDB),
            season: metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyTVSeason).first?.numberValue?.intValue,
            episode: metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyTVEpisodeNumber).first?.numberValue?.intValue
        )
        return hasIdentifier(query) ? query : nil
    }

    static func query(for item: QueueItem, language: String) -> SubtitleLookupQuery {
        let candidate = item.selectedParsedMetadataResult
        return SubtitleLookupQuery(
            fileURL: item.fileURL,
            language: language,
            imdbID: candidate?.imdbID,
            tmdbID: candidate?.tmdbID.map(String.init),
            tvdbID: candidate?.tvdbID.map(String.init),
            season: item.seasonNumber,
            episode: item.episodeNumber,
            videoFileName: item.fileURL.lastPathComponent,
            openSubtitlesHash: item.subtitleFileHash,
            hashCalculationCompleted: true
        )
    }
}

struct QueueSubtitleSettings {
    enum Provider: String, CaseIterable {
        case openSubtitles, wyzie, both

        var title: String {
            switch self {
            case .openSubtitles: return "OpenSubtitles"
            case .wyzie: return "Wyzie"
            case .both: return "Both"
            }
        }
    }

    var enabled: Bool
    var provider: Provider
    var language: String
    var openSubtitlesKey: String
    var wyzieKey: String

    static func load() -> Self {
        let defaults = UserDefaults.standard
        let environment = ProcessInfo.processInfo.environment
        return Self(
            enabled: defaults.object(forKey: "MooverSubtitleLookupEnabled") as? Bool ?? true,
            provider: Provider(rawValue: defaults.string(forKey: "MooverSubtitleProvider") ?? "") ?? .openSubtitles,
            language: defaults.string(forKey: "MooverSubtitleLanguage") ?? "en",
            openSubtitlesKey: environment["OPENSUBTITLES_API_KEY"] ?? credential("OpenSubtitles"),
            wyzieKey: environment["WYZIE_API_KEY"] ?? credential("Wyzie")
        )
    }

    func save() throws {
        try Self.store(openSubtitlesKey, account: "OpenSubtitles")
        try Self.store(wyzieKey, account: "Wyzie")
        let defaults = UserDefaults.standard
        defaults.set(enabled, forKey: "MooverSubtitleLookupEnabled")
        defaults.set(provider.rawValue, forKey: "MooverSubtitleProvider")
        defaults.set(language, forKey: "MooverSubtitleLanguage")
    }

    var services: [(String, SubtitleService)] {
        var services: [(String, SubtitleService)] = []
        if provider != .wyzie, !openSubtitlesKey.isEmpty {
            services.append(("OpenSubtitles", SubtitlesOpenSubtitles(apiKey: openSubtitlesKey)))
        }
        if provider != .openSubtitles, !wyzieKey.isEmpty {
            services.append(("Wyzie", SubtitlesWyzie(apiKey: wyzieKey)))
        }
        return services
    }

    private static func keychainQuery(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "Moover.Subtitles",
            kSecAttrAccount as String: account
        ]
    }

    private static func credential(_ account: String) -> String {
        var query = keychainQuery(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }

    private static func store(_ value: String, account: String) throws {
        let query = keychainQuery(account)
        let status: OSStatus
        if value.isEmpty {
            status = SecItemDelete(query as CFDictionary)
        } else {
            let attributes = [kSecValueData as String: Data(value.utf8)]
            let update = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
            if update == errSecItemNotFound {
                status = SecItemAdd(query.merging(attributes) { _, new in new } as CFDictionary, nil)
            } else {
                status = update
            }
        }
        guard status == errSecSuccess || (value.isEmpty && status == errSecItemNotFound) else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
    }
}
