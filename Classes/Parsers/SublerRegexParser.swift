// Swift port of Subler's bundled Perl filename parser. The Perl adapter remains
// available separately for direct comparison.

import Foundation

enum SublerRegexParser {
    private enum Kind { case tvSeason, tvEpisodeOnly, movie, seasonOnly }

    private struct Rule {
        let kind: Kind
        let regex: NSRegularExpression

        init(_ kind: Kind, _ pattern: String) {
            self.kind = kind
            self.regex = try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
        }
    }

    static func parse(from url: URL) -> [ParsedMediaMetadata] {
        let stem = url.deletingPathExtension().lastPathComponent
        let terms: MetadataSearchTerms
        if let animeTerms = parseAnimeFilename(stem) {
            terms = animeTerms
        } else if let parsedTerms = parseSwiftRules(parserFilename(from: url), fallbackFilename: stem) {
            // Subler's output adapter replaces dots in its returned name/movie.
            terms = normalizeDots(in: parsedTerms)
        } else {
            return []
        }
        return MetadataParser.candidates(
            from: terms,
            originalFilename: url.lastPathComponent,
            source: .sublerRegexParser
        )
    }

    private static func normalizeDots(in terms: MetadataSearchTerms) -> MetadataSearchTerms {
        switch terms {
        case .tvShow(let name, let season, let episode, let year):
            return .tvShow(seriesName: name.replacingOccurrences(of: ".", with: " "), season: season, episode: episode, year: year)
        case .movie(let title):
            return .movie(title: title.replacingOccurrences(of: ".", with: " "))
        case .none:
            return .none
        }
    }

    // Subler's caller removes the media extension before invoking
    // Video::Filename, whose constructor then strips one more final suffix.
    private static func parserFilename(from url: URL) -> String {
        let stem = url.deletingPathExtension().lastPathComponent
        guard let dot = stem.lastIndex(of: "."), dot < stem.index(before: stem.endIndex) else { return stem }
        let suffix = stem[stem.index(after: dot)...]
        guard !suffix.isEmpty, suffix.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return stem }
        return String(stem[..<dot])
    }

    private static func parseAnimeFilename(_ filename: String) -> MetadataSearchTerms? {
        let pattern = #"^\[(.+)\](?:(?:\s|_)+)?([^()]+)(?:(?:\s|_)+)(?:(?:-\s|-_|Ep)+)([0-9]+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: filename, range: NSRange(filename.startIndex..., in: filename)),
              let nameRange = Range(match.range(at: 2), in: filename),
              let episodeRange = Range(match.range(at: 3), in: filename) else { return nil }
        let name = String(filename[nameRange])
        guard !name.isEmpty else { return nil }
        return .tvShow(seriesName: name, season: 1, episode: Int(filename[episodeRange]), year: nil)
    }

    private static func parseSwiftRules(_ filename: String, fallbackFilename: String) -> MetadataSearchTerms? {
        let input = preprocess(filename)
        for rule in rules {
            guard let match = rule.regex.firstMatch(in: input, range: NSRange(input.startIndex..., in: input)) else { continue }
            func capture(_ index: Int) -> String? {
                guard index < match.numberOfRanges,
                      let range = Range(match.range(at: index), in: input) else { return nil }
                return String(input[range])
            }

            switch rule.kind {
            case .tvSeason:
                let series = clean(capture(1) ?? fallbackFilename, replacingDots: true)
                let season = Int(capture(2) ?? "1")
                let episodeText = capture(3)
                let episode = episodeText.flatMap { Int($0) ?? Double($0).map(Int.init) }
                return .tvShow(seriesName: series.isEmpty ? fallbackFilename : series, season: season, episode: episode, year: nil)
            case .tvEpisodeOnly:
                let series = clean(capture(1) ?? fallbackFilename, replacingDots: true)
                return .tvShow(seriesName: series.isEmpty ? fallbackFilename : series, season: nil, episode: capture(2).flatMap(Int.init), year: nil)
            case .seasonOnly:
                // The original command-line adapter reports season-only matches as unknown.
                return nil
            case .movie:
                let title = clean(capture(1) ?? fallbackFilename, replacingDots: true)
                    .replacingOccurrences(of: "[", with: " ")
                    .replacingOccurrences(of: "]", with: " ")
                    .replacingOccurrences(of: "(", with: " ")
                    .replacingOccurrences(of: ")", with: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                return title.isEmpty ? nil : .movie(title: title)
            }
        }
        return nil
    }

    // Ordered after Video::Filename's original rule list: DVD episode,
    // season/episode, IMDb, movie year, compact SEE, 1x02, season only,
    // episode only, and the fallback movie rule.
    private static let rules: [Rule] = [
        Rule(.tvSeason, #"^(?:(.*?)[/\s._-]+)?(?:d|dvd|disc|disk)[\s._]?(\d{1,2})[x/\s._-]*(?:e|ep|episode)[\s._]?(\d{1,2}(?:\.\d{1,2})?)(?:-?(?:(?:e|ep)[\s._]*)?\d{1,2})?(?:[\s._]?(?:p|part)[\s._]?\d+)?[a-z]?(?:[/\s._-]*[^/]+?)?$"#),
        Rule(.tvSeason, #"^(?:(.*?)[/\s._-]+)?(?:s|se|season|series)[\s._-]?(\d+)[x/\s._-]*(?:e|ep|episode|[/\s._-]+)[\s._-]?(\d+)(?:-?(?:(?:e|ep)[\s._]*)?\d+)?(?:[\s._]?(?:p|part)[\s._]?\d+)?[a-z]?(?:[/\s._-]*[^/]+?)?$"#),
        Rule(.movie, #"^(.*?)(?:[/\s._-]*\[?(?:19|20)\d{2}\]?)?[/\s._-]*(?:(?:imdb|tt)[\s._-]*)?\d{7}\]?(?:[\s._-]*[^/]+?)?$"#),
        Rule(.movie, #"^(?:(.*?)[/\s._-]*)?(?:\[\(?)?(?:19|20)\d{2}(?:[\s._-]*[^/]+?)?$"#),
        Rule(.tvSeason, #"^(?:(.*?)[/\s._-]*)?(\d{1,2}?)(\d{2})(?:[^0-9][\s._-]*.+?)?$"#),
        Rule(.tvSeason, #"^(?:(.*?)[/\s._-]*)?\[?(\d{1,2})[x/](\d{1,2})(?:-(?:\d{1,2}x)?\d{1,2})?\]?(?:[\s._-]*[^/]+?)?$"#),
        Rule(.seasonOnly, #"^(?:(.*?)[/\s._-]+)?(?:s|se|season|series)[\s._]?(\d{1,2})(?:[/\s._-]*[^/]+?)?$"#),
        Rule(.tvEpisodeOnly, #"^(?:(.*?)[/\s._-]*)?(?:(?:e|ep|episode)[\s._]?)?(\d{1,2})(?:-(?:e|ep)?\d{1,2})?(?:(?:p|part)\d+)?[a-z]?(?:[/\s._-]*[^/]+?)?$"#),
        Rule(.movie, #"^(.*)$"#)
    ]

    private static func preprocess(_ filename: String) -> String {
        var value = filename
        // Keep the original Video::Filename preprocessing order.
        value = convertRomanNumerals(value)
        value = convertNumberWords(value)
        for token in ["480p", "720p", "1080p", "x264", "x265"] {
            value = value.replacingOccurrences(of: token, with: "")
        }
        return value
    }

    private static func convertNumberWords(_ input: String) -> String {
        let single = #"zero|one|two|three|five|(?:twen|thir|four|fif|six|seven|nine)(?:teen|ty)?|eight(?:een|y)?|ten|eleven|twelve"#
        let prefix = #"(?:d|dvd|disc|disk|s|se|season|e|ep|episode)[\s._-]+"#
        let end = #"(?:day|part)[\s._-]+"#
        return replacingCapture(in: input, pattern: #"(?i)"# + prefix + #"\b("# + single + #")\b|"# + end + #"\b("# + single + #")$"#) { match, source in
            let captureIndex = match.range(at: 1).location == NSNotFound ? 2 : 1
            guard let range = Range(match.range(at: captureIndex), in: source) else { return nil }
            return String(numberValue(String(source[range])))
        }
    }

    private static func convertRomanNumerals(_ input: String) -> String {
        let roman = #"[MC]*[DC]*[CX]*[LX]*[XI]*[VI]*"#
        let prefix = #"(?:d|dvd|disc|disk|s|se|season|e|ep|episode)[\s._-]+"#
        let end = #"(?:day|part)[\s._-]+"#
        return replacingCapture(in: input, pattern: #"(?i)\b"# + prefix + #"("# + roman + #")\b|\b"# + end + #"("# + roman + #")$"#) { match, source in
            let captureIndex = match.range(at: 1).location == NSNotFound ? 2 : 1
            guard let range = Range(match.range(at: captureIndex), in: source) else { return nil }
            let numeral = String(source[range])
            // Text::Roman returns an empty value for the empty Roman match;
            // treating it as zero corrupts ordinary words after a marker.
            return numeral.isEmpty ? "" : String(romanValue(numeral))
        }
    }

    private static func replacingCapture(
        in input: String,
        pattern: String,
        replacement: (NSTextCheckingResult, String) -> String?
    ) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return input }
        var output = input
        for match in regex.matches(in: input, range: NSRange(input.startIndex..., in: input)).reversed() {
            let captureIndex = (1..<match.numberOfRanges).first { match.range(at: $0).location != NSNotFound }
            guard let captureIndex,
                  let value = replacement(match, input),
                  let range = Range(match.range(at: captureIndex), in: output) else { continue }
            output.replaceSubrange(range, with: value)
        }
        return output
    }

    private static func numberValue(_ phrase: String) -> Int {
        var remaining = phrase.lowercased()
        var number = 0
        var hundreds = 0
        var sum = 0
        while !remaining.isEmpty {
            remaining = String(remaining.drop(while: { $0.isWhitespace || $0 == "," }))
            let token = ["zero", "and", "eleven", "twelve", "one", "twen", "two", "thir", "three", "four", "fif", "five", "six", "seven", "eight", "nine", "teen", "ten", "een", "ty", "y", "hundred", "thousand", "million", "billion", "trillion", "&"]
                .first(where: { remaining.hasPrefix($0) })
            guard let token else { break }
            remaining.removeFirst(token.count)
            if token == "and" || token == "zero" || token == "&" { continue }
            if token == "one" { number += 1 }
            else if token == "twen" || token == "two" { number += 2 }
            else if token == "thir" || token == "three" { number += 3 }
            else if token == "four" { number += 4 }
            else if token == "fif" || token == "five" { number += 5 }
            else if token == "six" { number += 6 }
            else if token == "seven" { number += 7 }
            else if token == "eight" { number += 8 }
            else if token == "nine" { number += 9 }
            else if token == "teen" || token == "ten" || token == "een" { number += 10 }
            else if token == "eleven" { number += 11 }
            else if token == "twelve" { number += 12 }
            else if token == "ty" || token == "y" { number *= 10 }
            else if token == "hundred" { hundreds += number * 100; number = 0 }
            else if token == "thousand" { sum += (hundreds + number) * 1_000; hundreds = 0; number = 0 }
            else if token == "million" { sum += (hundreds + number) * 1_000_000; hundreds = 0; number = 0 }
            else if token == "billion" { sum += (hundreds + number) * 1_000_000_000; hundreds = 0; number = 0 }
            else if token == "trillion" { sum += (hundreds + number) * 1_000_000_000_000; hundreds = 0; number = 0 }
        }
        return sum + hundreds + number
    }

    private static func romanValue(_ roman: String) -> Int {
        let values: [Character: Int] = ["i": 1, "v": 5, "x": 10, "l": 50, "c": 100, "d": 500, "m": 1000]
        let numbers = roman.lowercased().compactMap { values[$0] }
        return numbers.enumerated().reduce(0) { total, pair in
            total + (pair.offset + 1 < numbers.count && pair.element < numbers[pair.offset + 1] ? -pair.element : pair.element)
        }
    }

    private static func clean(_ value: String, replacingDots: Bool) -> String {
        let result = replacingDots ? value.replacingOccurrences(of: ".", with: " ") : value
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
