// The legacy regex-only pass from ParseVideoFilename, adapted to Moover's metadata model.

import Foundation

enum RegexFilenameParser {
    static func parse(from url: URL) -> [ParsedMediaMetadata] {
        let filename = url.deletingPathExtension().lastPathComponent
        guard let fields = parseLegacyFields(filename) else { return [] }
        return MetadataParser.candidates(
            from: fields,
            originalFilename: url.lastPathComponent,
            source: .regexFilename
        )
    }

    private static func parseLegacyFields(_ filename: String) -> [String: String]? {
        guard !filename.isEmpty else { return nil }

        var fields = [String: String]()
        let extensionName = (filename as NSString).pathExtension
        if !extensionName.isEmpty {
            fields["extension"] = extensionName
        }

        var normalized = (filename as NSString).deletingPathExtension
        normalized = normalized
            .replacingOccurrences(of: "480p", with: "")
            .replacingOccurrences(of: "720p", with: "")
            .replacingOccurrences(of: "1080p", with: "")
            .replacingOccurrences(of: "2160p", with: "")
            .replacingOccurrences(of: "x263", with: "")
            .replacingOccurrences(of: "x264", with: "")
            .replacingOccurrences(of: "x265", with: "")

        let legacyRules = RulesBasedFilenameParser.setupRules()
            .filter { $0.phase == .property }
            .compactMap { $0 as? RegexParserRule }
            .sorted { $0.priority > $1.priority }

        var context = ParserContext(
            originalFilename: normalized,
            normalizedFilename: normalized,
            result: fields,
            markerValues: [:]
        )
        for rule in legacyRules where rule.apply(context: &context) {
            break
        }

        guard context.result["didParse"] != nil else { return nil }
        return context.result
    }
}
