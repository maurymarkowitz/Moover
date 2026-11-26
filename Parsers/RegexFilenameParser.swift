// The legacy regex-only pass from ParseVideoFilename, adapted to Moover's metadata model.

import Foundation

enum RegexFilenameParser {
    static func parse(from url: URL) -> [ParsedMediaMetadata] {
        guard let fields = parseLegacyFields(url.path) else { return [] }
        return MetadataParser.candidates(
            from: fields,
            originalFilename: url.lastPathComponent,
            source: .regexFilename
        )
    }

    private static func parseLegacyFields(_ pathOrFilename: String) -> [String: String]? {
        guard !pathOrFilename.isEmpty else { return nil }

        let path = pathOrFilename as NSString
        var fields = [String: String]()

        let extensionName = path.pathExtension
        if !extensionName.isEmpty {
            fields["extension"] = extensionName
        }

        let directory = path.deletingLastPathComponent
        if pathOrFilename.contains("/"), !directory.isEmpty {
            fields["dir"] = directory
        }

        let filenameWithoutExtension = path.deletingPathExtension
        // Match against the file name only. Parent folder years and season labels
        // are context, not part of this parser's filename patterns.
        let filenameForParsing = (filenameWithoutExtension as NSString).lastPathComponent
        let normalized = filenameForParsing
            .replacingOccurrences(of: "480p", with: "")
            .replacingOccurrences(of: "720p", with: "")
            .replacingOccurrences(of: "1080p", with: "")
            .replacingOccurrences(of: "2160p", with: "")
            .replacingOccurrences(of: "x263", with: "")
            .replacingOccurrences(of: "x264", with: "")
            .replacingOccurrences(of: "x265", with: "")

        var context = ParserContext(
            originalFilename: filenameWithoutExtension,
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

    /// Keep this list independent from the newer rules-based parser. The second
    /// DVD rule is intentionally identical to the first in the original parser.
    private static let legacyRules: [RegexParserRule] = [
        RegexParserRule(
            name: "dvd-episode",
            pattern: #"^(?:(?<name>.*?)[\/\s._-]+)?(?:d|dvd|disc|disk)[\s._]?(?<dvd>\d{1,2})[x\/\s._-]*(?:e|ep|episode)[\s._]?(?<episode>\d{1,2}(?:\.\d{1,2})?)(?:-?(?:(?:e|ep)[\s._]*)?(?<endepisode>\d{1,2}))?(?:[\s._]?(?:p|part)[\s._]?(?<part>\d+))?(?<subepisode>[a-z])?(?:[\/\s._-]*(?<episodename>[^\/]+?))?$"#,
            priority: 100
        ),
        RegexParserRule(
            name: "dvd-episode-duplicate",
            pattern: #"^(?:(?<name>.*?)[\/\s._-]+)?(?:d|dvd|disc|disk)[\s._]?(?<dvd>\d{1,2})[x\/\s._-]*(?:e|ep|episode)[\s._]?(?<episode>\d{1,2}(?:\.\d{1,2})?)(?:-?(?:(?:e|ep)[\s._]*)?(?<endepisode>\d{1,2}))?(?:[\s._]?(?:p|part)[\s._]?(?<part>\d+))?(?<subepisode>[a-z])?(?:[\/\s._-]*(?<episodename>[^\/]+?))?$"#,
            priority: 99
        ),
        RegexParserRule(
            name: "movie-imdb",
            pattern: #"^(?<movie>.*?)?(?:[\/\s._-]*(?<openb>\[)?(?<year>(?:19|20)\d{2})(?(<openb>)\]))?(?:[\/\s._-]*(?<openc>\[)?(?:(?:imdb|tt)[\s._-]*)*(?<imdb>\d{7})(?(<openc>)\]))(?:[\s._-]*(?<title>[^\/]+?))?$"#,
            priority: 90
        ),
        RegexParserRule(
            name: "movie-year",
            pattern: #"^(?:(?<movie>.*?)[\/\s._-]*)?(?<openb>\[\(?)?(?<year>(?:19|20)\d{2})(?(<openb>)\)?\])(?:[\s._-]*(?<title>[^\/]+?))?$"#,
            priority: 80
        ),
        RegexParserRule(
            name: "episode-see",
            pattern: #"^(?!.*(?:19|20)\d{2})(?:(?<name>.*?)[\/\s._-]*)?(?<season>\d{1,2}?)(?<episode>\d{2})(?:[^0-9][\s._-]*(?<episodename>.+?))?$"#,
            priority: 70
        ),
        RegexParserRule(
            name: "episode-sxee",
            pattern: #"^(?:(?<name>.*?)[\/\s._-]*)?(?<openb>\[)?(?<season>\d{1,2})[x\/](?<episode>\d{1,2})(?:-(?:\k<season>x)?(?<endepisode>\d{1,2}))?(?(<openb>)\])(?:[\s._-]*(?<episodename>[^\/]+?))?$"#,
            priority: 60
        ),
        RegexParserRule(
            name: "episode-season-only",
            pattern: #"^(?:(?<name>.*?)[\/\s._-]+)?(?:s|se|season|series)[\s._]?(?<season>\d{1,2})(?:[\/\s._-]*(?<episodename>[^\/]+?))?$"#,
            priority: 50
        ),
        RegexParserRule(
            name: "episode-only",
            pattern: #"^(?!.*(?:19|20)\d{2})(?:(?<name>.*?)[\/\s._-]*)?(?:(?:e|ep|episode)[\s._]?)?(?<episode>\d{1,2})(?:-(?:e|ep)?(?<endepisode>\d{1,2}))?(?:(?:p|part)(?<part>\d+))?(?<subepisode>[a-z])?(?:[\/\s._-]*(?<episodename>[^\/]+?))?$"#,
            priority: 40
        ),
        RegexParserRule(
            name: "movie-fallback",
            pattern: #"^(?<movie>.*)$"#,
            priority: 0
        )
    ]
}
