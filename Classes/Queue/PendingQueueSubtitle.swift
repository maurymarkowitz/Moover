import Foundation
import MP42Foundation

/// Stores the downloaded contents, not an expiring provider URL or credentials.
struct PendingQueueSubtitle: Codable {
    let id: UUID
    let data: Data
    let format: String
    let language: String
    let title: String
    var selectionID: String? = nil
    var providerName: String? = nil

    static func download(result: SubtitlesResult, openSubtitlesKey: String, subDLKey: String = "", subSourceKey: String = "") async throws -> Self {
        let candidates = try await downloadCandidates(result: result, openSubtitlesKey: openSubtitlesKey, subDLKey: subDLKey, subSourceKey: subSourceKey)
        guard candidates.count == 1, let subtitle = candidates.first else {
            throw SubtitleServiceFailure.requestFailed("The archive contains multiple subtitle files. Choose a file in the queue subtitle picker.")
        }
        return subtitle
    }

    static func downloadCandidates(result: SubtitlesResult, openSubtitlesKey: String, subDLKey: String = "", subSourceKey: String = "") async throws -> [Self] {
        try Task.checkCancellation()
        var format = (result.format ?? "srt").lowercased()
        guard ["srt", "ass", "ssa"].contains(format) || (result.source == "SubSource" && format == "zip") else {
            throw SubtitleServiceFailure.requestFailed("This subtitle format cannot be imported: \(format).")
        }
        let url: URL
        if result.openSubtitlesFileID != nil {
            url = try await SubtitlesOpenSubtitles(apiKey: openSubtitlesKey).downloadURL(for: result)
        } else if let directURL = result.downloadURL {
            url = directURL
        } else {
            throw SubtitleServiceFailure.invalidResponse
        }
        try Task.checkCancellation()
        guard url.scheme == "https" else { throw SubtitleServiceFailure.invalidResponse }
        let request: URLRequest
        switch result.source {
        case "SubDL": request = try SubtitlesSubDL.downloadRequest(for: result, apiKey: subDLKey)
        case "SubSource": request = try SubtitlesSubSource.downloadRequest(for: result, apiKey: subSourceKey)
        default: request = URLRequest(url: url)
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        try Task.checkCancellation()
        guard let response = response as? HTTPURLResponse else {
            throw SubtitleServiceFailure.invalidResponse
        }
        guard (200..<300).contains(response.statusCode) else {
            throw SubtitleServiceFailure.httpStatus(response.statusCode)
        }
        if result.source == "SubDL", let filename = response.suggestedFilename {
            let downloadedFormat = (filename as NSString).pathExtension.lowercased()
            if ["srt", "ass", "ssa"].contains(downloadedFormat) { format = downloadedFormat }
        }
        guard !data.isEmpty, data.count <= 10 * 1024 * 1024 else {
            throw SubtitleServiceFailure.requestFailed("The downloaded subtitle is empty or too large.")
        }
        if result.source == "SubSource", format == "zip" {
            let files = try await Task.detached { try SubtitleZIP.files(in: data) }.value
            try Task.checkCancellation()
            let subtitles = try files.compactMap { file -> Self? in
                try Task.checkCancellation()
                let subtitle = Self(id: UUID(), data: file.data, format: file.format,
                                    language: result.language, title: file.name, providerName: result.source)
                guard let resource = try? subtitle.makeImportResource() else { return nil }
                withExtendedLifetime(resource) {}
                return subtitle
            }
            guard !subtitles.isEmpty else {
                throw SubtitleServiceFailure.requestFailed("The archive contains no readable subtitle cues.")
            }
            return subtitles
        }
        let subtitle = Self(
            id: UUID(), data: data, format: format, language: result.language,
            title: result.release ?? result.fileName ?? result.displayLanguage ?? result.language,
            providerName: result.source
        )
        // Validate before accepting the selection; an HTML/JSON error is not a subtitle.
        try Task.checkCancellation()
        let resource = try subtitle.makeImportResource()
        withExtendedLifetime(resource) {}
        return [subtitle]
    }

    func makeImportResource() throws -> QueueSubtitleImportResource {
        try QueueSubtitleImportResource(subtitle: self)
    }
}

/// Retains both the importer and its backing file until MP42 finishes writing.
final class QueueSubtitleImportResource {
    let directory: URL
    let importer: MP42FileImporter
    var tracks: [MP42SubtitleTrack]

    init(subtitle: PendingQueueSubtitle) throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("MooverSubtitle-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            let url = directory.appendingPathComponent("subtitle").appendingPathExtension(subtitle.format)
            try subtitle.data.write(to: url, options: .atomic)
            importer = try MP42FileImporter(url: url)
            tracks = importer.tracks.compactMap { $0 as? MP42SubtitleTrack }
            guard !tracks.isEmpty, tracks.contains(where: { $0.duration > 0 }) else {
                throw SubtitleServiceFailure.requestFailed("The downloaded file contains no readable subtitle cues.")
            }
            for track in tracks {
                track.language = subtitle.language
                let languageName = Locale(identifier: "en").localizedString(forLanguageCode: subtitle.language) ?? subtitle.language
                track.name = languageName + " subtitles"
                SubtitleFormatPolicy.configure(track: track)
            }
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }
}
