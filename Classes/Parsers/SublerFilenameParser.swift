// Adapter for Subler's original bundled Perl filename parser.

import Foundation

/// Deprecated legacy implementation retained for reference. Use SublerRegexParser.
@available(*, deprecated, renamed: "SublerRegexParser")
enum SublerFilenameParser {
    static func parse(from url: URL) -> [ParsedMediaMetadata] {
        let filename = url.deletingPathExtension().lastPathComponent

        if let animeTerms = parseAnimeFilename(filename) {
            return MetadataParser.candidates(
                from: animeTerms,
                originalFilename: url.lastPathComponent,
                source: .sublerFilename
            )
        }

        guard let terms = parseWithBundledParser(filename) else { return [] }
        return MetadataParser.candidates(
            from: terms,
            originalFilename: url.lastPathComponent,
            source: .sublerFilename
        )
    }

    static func parseAnimeFilename(_ filename: String) -> MetadataSearchTerms? {
        guard let regex = try? NSRegularExpression(
            pattern: "^\\[(.+)\\](?:(?:\\s|_)+)?([^()]+)(?:(?:\\s|_)+)(?:(?:-\\s|-_|Ep)+)([0-9]+)",
            options: [.caseInsensitive]
        ) else { return nil }

        var result: MetadataSearchTerms?
        regex.enumerateMatches(in: filename, range: NSRange(filename.startIndex..., in: filename)) { match, _, _ in
            guard let match,
                  let seriesRange = Range(match.range(at: 2), in: filename),
                  let episodeRange = Range(match.range(at: 3), in: filename) else { return }
            let seriesName = String(filename[seriesRange])
            guard !seriesName.isEmpty else { return }
            result = .tvShow(seriesName: seriesName, season: 1, episode: Int(filename[episodeRange]), year: nil)
        }
        return result
    }

    private static func parseWithBundledParser(_ filename: String) -> MetadataSearchTerms? {
        guard let path = Bundle.main.path(forResource: "ParseFilename", ofType: "") else { return nil }

        let stdout = Pipe()
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        task.arguments = ["-I\(path)/lib", "\(path)/ParseFilename.pl", filename]
        task.standardOutput = stdout

        do {
            try task.run()
        } catch {
            return nil
        }
        task.waitUntilExit()

        guard task.terminationStatus == 0,
              let output = String(data: stdout.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) else {
            return nil
        }

        let lines = output.split(separator: "\n", omittingEmptySubsequences: false)
        if lines.count >= 4, lines[0] == "tv" {
            let seriesName = lines[1].isEmpty ? filename : lines[1].replacingOccurrences(of: ".", with: " ")
            return .tvShow(seriesName: seriesName, season: Int(lines[2]), episode: Int(lines[3]), year: nil)
        }
        if lines.count >= 2, lines[0] == "movie" {
            let title = lines[1]
                .replacingOccurrences(of: ".", with: " ")
                .replacingOccurrences(of: "(", with: " ")
                .replacingOccurrences(of: ")", with: " ")
                .replacingOccurrences(of: "[", with: " ")
                .replacingOccurrences(of: "]", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return .movie(title: title)
        }
        return nil
    }
}
