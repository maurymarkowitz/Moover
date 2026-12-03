import Foundation
import MP42Foundation

/// Stores the downloaded contents, not an expiring provider URL or credentials.
struct PendingQueueSubtitle: Codable {
    let id: UUID
    let data: Data
    let format: String
    let language: String
    let title: String

    static func download(result: SubtitlesResult, openSubtitlesKey: String, subDLKey: String = "") async throws -> Self {
        var format = (result.format ?? "srt").lowercased()
        guard ["srt", "ass", "ssa"].contains(format) else {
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
        guard url.scheme == "https" else { throw SubtitleServiceFailure.invalidResponse }
        let request = result.source == "SubDL"
            ? try SubtitlesSubDL.downloadRequest(for: result, apiKey: subDLKey)
            : URLRequest(url: url)
        let (data, response) = try await URLSession.shared.data(for: request)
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
        let subtitle = Self(
            id: UUID(), data: data, format: format, language: result.language,
            title: result.release ?? result.fileName ?? result.displayLanguage ?? result.language
        )
        // Validate before accepting the selection; an HTML/JSON error is not a subtitle.
        let resource = try subtitle.makeImportResource()
        withExtendedLifetime(resource) {}
        return subtitle
    }

    func makeImportResource() throws -> QueueSubtitleImportResource {
        try QueueSubtitleImportResource(subtitle: self)
    }
}

/// Retains both the importer and its backing file until MP42 finishes writing.
final class QueueSubtitleImportResource {
    let directory: URL
    let importer: MP42FileImporter
    let tracks: [MP42SubtitleTrack]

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
                track.name = subtitle.title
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
