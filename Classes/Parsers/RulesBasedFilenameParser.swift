// Rules-based filename parser adapted from ParseVideoFilename by Maury Markowitz.
// Original source is preserved in one file here to keep parser rules isolated.
// Licensed under the MIT License; see Documentation/ParseVideoFilename-LICENSE.md.

/**
 * @file RegexHelpers.swift
 * @author Maury Markowitz
 * @date 1 February 2023
 *
 * @title RegexHelpers
 * @brief Various functions to ease use of NSRegularExpression
 *
 * This file contains helper methods that make NSRegularExpression slightly easier to use
 * when your pattern contains named capture groups. Is is not, not is it meant to be, very
 * robust. For instance, it there are multiple hits for a given named group, it will only
 * return one value for that key. This is in keeping with the use-case for file names where
 * more than one episode, for instance, is likely going to fail anyway.
 *
 */

import Foundation

/**
 * Returns the names of capture groups in the regular expression.
 *
 * @param inPattern the NSRegularExpression to examine.
 * @return an array of Strings with the names of the capture groups.
 *
 * So, for example, the regular expression 'a(?<middleChar.)z returns one capture group named "middleChar".
 */
func namedCaptureGroups(inPattern regularExpression:NSRegularExpression) -> [String]
{
  let regexString = regularExpression.pattern
  let range = NSRange(regexString.startIndex..<regexString.endIndex, in:regexString)
  let nameRegex = try! NSRegularExpression(pattern: "\\(\\?\\<(\\w+)\\>", options: [])
  let nameMatches = nameRegex.matches(in: regexString, options: [], range: range)
  let names = nameMatches.map { (textCheckingResult) -> String in
    return (regexString as NSString).substring(with: textCheckingResult.range(at: 1))
  }
  return names
}

/**
 * Returns the names and values for any matching capture groups in the regular expression.
 *
 * @param inPattern the NSRegularExpression to examine.
 * @param andString the string to match against.
 * @return an array of dictionaries of [[String:Substring?]] with the names of the groups and the values of any matches.
 *
 * In the return value, every element represents a distinct match of the entire regular expression against the string.
 * Every element is itself a `Dictionary<String,Substring?>`, mapping the name of the capture groups to the Substring
 * which matched that capture group.
 *
 * So, for example, a match on the regular expression 'a(?<middleChar.)z includes one capture group named "middleChar".
 * It would match three times against against the string "aaz abz acz". This would be expressed as the array
 * [["middleChar":"a"], ["middleChar":"b"], ["middleChar":"c"]]
 */
func namedCaptureGroupMatches(forPattern regularExpression:NSRegularExpression, inString string:String) -> [String:String] //"][[String:Substring?]]
{
    var results = [String:String]()

    let names = namedCaptureGroups(inPattern: regularExpression)
    let range = NSRange(string.startIndex..<string.endIndex, in:string)

    let match = regularExpression.firstMatch(in: string, options: [], range: range)

    for name in names {
        guard let nsrange = match?.range(withName: name) else { return results }
        if nsrange.location != NSNotFound,
            let range = Range(nsrange, in: string)
        {
            results[name] = String(string[range])
        }
    }

//    let ms = regularExpression.matches(in: string, options: [], range:range)
//    let ret = ms.map({
//        (tcr:NSTextCheckingResult) -> [String:Substring?] in
//        let keyvalues = names.map({ (name:String) -> (String,Substring?) in
//          let captureGroupRange = tcr.range(withName: name)
//          if captureGroupRange.location == NSNotFound {
//            return (name,nil)
//          }
//          else {
//            return (name,string[Range(captureGroupRange, in: string)!])
//          }
//        })
//
//        return Dictionary(uniqueKeysWithValues: keyvalues)
//      })

    return results
}


// MARK: - Rules and matching engine

import Foundation

enum ParserPhase: Int {
    case marker = 0
    case property = 1
    case postprocess = 2
}

protocol ParserRule {
    var name: String { get }
    var phase: ParserPhase { get }
    var priority: Int { get }

    func apply(context: inout ParserContext) -> Bool
}

struct ParserContext {
    let originalFilename: String
    let normalizedFilename: String
    var result: [String: String]
    var markerValues: [String: String]
}

struct RegexParserRule: ParserRule {
    let name: String
    let phase: ParserPhase
    let priority: Int
    let pattern: String

    init(name: String, pattern: String, priority: Int, phase: ParserPhase = .property) {
        self.name = name
        self.pattern = pattern
        self.priority = priority
        self.phase = phase
    }

    func apply(context: inout ParserContext) -> Bool {
        RulesBasedFilenameParser.findMatches(withPattern: pattern, inFilename: context.normalizedFilename, addTo: &context.result)
    }
}

struct PathMarkerRule: ParserRule {
    let name = "path-marker"
    let phase: ParserPhase = .marker
    let priority = 100

    func apply(context: inout ParserContext) -> Bool {
        let path = (context.originalFilename as NSString).deletingLastPathComponent
        guard !path.isEmpty else { return false }

        var changed = false
        let components = path.split(separator: "/").map(String.init).filter { !$0.isEmpty }
        for component in components.reversed() {
            if context.markerValues["season"] == nil,
               let season = component.firstCapture(#"(?i)\b(?:s|se|season)\s*([0-9]{1,2})\b"#, index: 1)
            {
                context.markerValues["season"] = season
                changed = true
            }

            if context.markerValues["name"] == nil,
               !component.containsRegex(#"(?i)\b(?:season|series|tv|shows?)\b"#),
               !component.containsRegex(#"^[0-9]+$"#)
            {
                context.markerValues["name"] = component.normalizedTitleCandidate()
                changed = true
            }

            if context.markerValues["season"] != nil && context.markerValues["name"] != nil {
                break
            }
        }
        return changed
    }
}

struct MarkerFallbackRule: ParserRule {
    let name = "marker-fallback"
    let phase: ParserPhase = .postprocess
    let priority = 95

    func apply(context: inout ParserContext) -> Bool {
        guard context.result["didParse"] != nil else { return false }
        var changed = false
        for (key, value) in context.markerValues where context.result[key] == nil {
            context.result[key] = value
            changed = true
        }
        return changed
    }
}

struct InferTypeRule: ParserRule {
    let name = "infer-type"
    let phase: ParserPhase = .postprocess
    let priority = 100

    func apply(context: inout ParserContext) -> Bool {
        guard context.result["didParse"] != nil else { return false }

        var isEpisode = context.result["season"] != nil
            || context.result["episode"] != nil
            || context.result["dvd"] != nil
            || context.result["endepisode"] != nil

        if isEpisode
            && context.result["year"] != nil
            && context.result["movie"] != nil
            && !context.originalFilename.containsRegex(#"(?:\b(?:s|se|season)[\s._-]?\d{1,2}[\s._-]?(?:e|ep|episode)[\s._-]?\d{1,2}\b|\b\d{1,2}x\d{1,2}\b|\b(?:d|dvd|disc|disk)[\s._-]?\d{1,2}[\s._-]?(?:e|ep|episode)[\s._-]?\d{1,2}\b)"#)
        {
            isEpisode = false
        }

        if isEpisode {
            context.result["isTV"] = "1"
            context.result["type"] = "episode"
            return true
        }

        context.result["isMovie"] = "1"
        context.result["type"] = "movie"
        return true
    }
}

struct NormalizeTitleRule: ParserRule {
    let name = "normalize-title"
    let phase: ParserPhase = .postprocess
    let priority = 90

    func apply(context: inout ParserContext) -> Bool {
        guard context.result["title"] == nil else { return false }
        if let name = context.result["name"], !name.isEmpty {
            context.result["title"] = name.pathLeaf().normalizedTitleCandidate()
            return true
        }
        if let movie = context.result["movie"], !movie.isEmpty {
            context.result["title"] = movie.pathLeaf().normalizedTitleCandidate()
            return true
        }
        return false
    }
}

struct MediaTagRule: ParserRule {
    let name = "media-tags"
    let phase: ParserPhase = .postprocess
    let priority = 80

    func apply(context: inout ParserContext) -> Bool {
        guard context.result["didParse"] != nil else { return false }
        var changed = false
        let text = context.originalFilename

        if context.result["source"] == nil {
            if text.containsRegex(#"\b(hdtv)\b"#) {
                context.result["source"] = "HDTV"
                changed = true
            } else if text.containsRegex(#"\b(bluray|blu-ray|bdrip|brrip)\b"#) {
                context.result["source"] = "Blu-ray"
                changed = true
            } else if text.containsRegex(#"\b(web[-_. ]?dl|webrip|web)\b"#) {
                context.result["source"] = "Web"
                changed = true
            } else if text.containsRegex(#"\b(dvdrip|dvd)\b"#) {
                context.result["source"] = "DVD"
                changed = true
            }
        }

        if context.result["screen_size"] == nil,
           let screenSize = text.firstCapture(#"\b(480p|576p|720p|1080p|2160p)\b"#, index: 1)
        {
            context.result["screen_size"] = screenSize.lowercased()
            changed = true
        }

        if context.result["video_codec"] == nil {
            if text.containsRegex(#"\b(x265|h[._-]?265|hevc)\b"#) {
                context.result["video_codec"] = "H.265"
                changed = true
            } else if text.containsRegex(#"\b(x264|h[._-]?264)\b"#) {
                context.result["video_codec"] = "H.264"
                changed = true
            } else if text.containsRegex(#"\b(xvid)\b"#) {
                context.result["video_codec"] = "Xvid"
                changed = true
            } else if text.containsRegex(#"\b(divx)\b"#) {
                context.result["video_codec"] = "DivX"
                changed = true
            }
        }

        if context.result["audio_codec"] == nil {
            if text.containsRegex(#"\b(dts-hd|dtshd)\b"#) {
                context.result["audio_codec"] = "DTS-HD"
                changed = true
            } else if text.containsRegex(#"\b(dts)\b"#) {
                context.result["audio_codec"] = "DTS"
                changed = true
            } else if text.containsRegex(#"\b(aac)\b"#) {
                context.result["audio_codec"] = "AAC"
                changed = true
            } else if text.containsRegex(#"\b(ac3|dd5[._-]?1|dolby)\b"#) {
                context.result["audio_codec"] = "Dolby Digital"
                changed = true
            }
        }

        if context.result["release_group"] == nil,
           let group = text.firstCapture(
            #"(?:^|[._\s-])(x264|x265|h[._-]?264|h[._-]?265|hevc|xvid|divx|hdtv|webrip|web[-_. ]?dl|bluray|blu-ray|bdrip|brrip|dts-hd|dtshd|dts|ac3|aac)[._\s-]+(?<group>[A-Za-z0-9][A-Za-z0-9._-]{1,})$"#,
            name: "group"
           ) {
            let releaseGroup = group.split(whereSeparator: { $0 == "." || $0 == "_" || $0 == "-" }).last.map(String.init) ?? group
            context.result["release_group"] = releaseGroup
            changed = true
        }

        if context.result["language"] == nil || context.result["subtitle_language"] == nil {
            let languages = detectLanguages(in: text)
            if !languages.audio.isEmpty {
                context.result["language"] = mergeCsvValues(existing: context.result["language"], incoming: languages.audio)
                changed = true
            }
            if !languages.subtitle.isEmpty {
                context.result["subtitle_language"] = mergeCsvValues(
                    existing: context.result["subtitle_language"],
                    incoming: languages.subtitle
                )
                changed = true
            }
        }

        if context.result["country"] == nil, let country = detectCountry(in: text) {
            context.result["country"] = country
            changed = true
        }

        return changed
    }

    private func detectLanguages(in text: String) -> (audio: [String], subtitle: [String]) {
        let languageMap = [
            ("eng", "English"),
            ("english", "English"),
            ("fr", "French"),
            ("french", "French"),
            ("spa", "Spanish"),
            ("spanish", "Spanish"),
            ("ita", "Italian"),
            ("italian", "Italian"),
            ("ger", "German"),
            ("german", "German")
        ]

        var audio = [String]()
        var subtitle = [String]()

        for (token, normalized) in languageMap {
            if text.containsRegex(#"(?i)\bsub(?:title)?s?[\s._-]*\#(token)\b"#) {
                if !subtitle.contains(normalized) {
                    subtitle.append(normalized)
                }
                continue
            }
            if text.containsRegex(#"(?i)\b\#(token)\b"#) {
                if !audio.contains(normalized) {
                    audio.append(normalized)
                }
            }
        }
        return (audio, subtitle)
    }

    private func detectCountry(in text: String) -> String? {
        let codes: [(String, String)] = [
            ("US", "United States"),
            ("UK", "United Kingdom"),
            ("CA", "Canada"),
            ("AU", "Australia"),
            ("FR", "France"),
            ("DE", "Germany"),
            ("IT", "Italy"),
            ("ES", "Spain"),
            ("JP", "Japan")
        ]
        for (code, normalized) in codes {
            if text.containsRegex(#"(?i)(?:\(|\[|[._\s-])\#(code)(?:\)|\]|[._\s-])"#) {
                return normalized
            }
        }

        let names: [(String, String)] = [
            ("usa", "United States"),
            ("united states", "United States"),
            ("united kingdom", "United Kingdom"),
            ("canada", "Canada"),
            ("australia", "Australia"),
            ("france", "France"),
            ("germany", "Germany"),
            ("italy", "Italy"),
            ("spain", "Spain"),
            ("japan", "Japan")
        ]
        for (name, normalized) in names {
            if text.containsRegex(#"(?i)\b\#(name)\b"#) {
                return normalized
            }
        }
        return nil
    }

    private func mergeCsvValues(existing: String?, incoming: [String]) -> String {
        var merged = [String]()
        if let existing, !existing.isEmpty {
            for value in existing.split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces) }) where !value.isEmpty {
                if !merged.contains(value) {
                    merged.append(value)
                }
            }
        }
        for value in incoming where !merged.contains(value) {
            merged.append(value)
        }
        return merged.joined(separator: ", ")
    }
}

struct ParserEngine {
    let rules: [any ParserRule]

    func parse(originalFilename: String, normalizedFilename: String, addTo result: inout [String: String]) -> Bool {
        var context = ParserContext(
            originalFilename: originalFilename,
            normalizedFilename: normalizedFilename,
            result: result,
            markerValues: [:]
        )
        let ordered = rules.sorted { left, right in
            if left.phase.rawValue == right.phase.rawValue {
                return left.priority > right.priority
            }
            return left.phase.rawValue < right.phase.rawValue
        }

        var propertyRules = [(rule: any ParserRule, priority: Int)]()
        for rule in ordered where rule.phase == .marker {
            _ = rule.apply(context: &context)
        }

        for rule in ordered where rule.phase == .property {
            propertyRules.append((rule, rule.priority))
        }

        var bestResult = context.result
        var bestScore = Int.min
        var parsed = false
        for item in propertyRules {
            var candidateContext = context
            let matched = item.rule.apply(context: &candidateContext)
            if !matched {
                continue
            }
            parsed = true
            let score = scoreCandidate(candidateContext.result, base: context.result, priority: item.priority)
            if score > bestScore {
                bestScore = score
                bestResult = candidateContext.result
            }
        }

        if parsed {
            context.result = bestResult
        }

        for rule in ordered where rule.phase == .postprocess {
            _ = rule.apply(context: &context)
        }

        result = context.result
        return parsed
    }

    private func scoreCandidate(_ candidate: [String: String], base: [String: String], priority: Int) -> Int {
        let newKeys = candidate.keys.filter { base[$0] == nil }
        var score = newKeys.count * 10 + priority

        if candidate["season"] != nil && candidate["episode"] != nil {
            score += 40
        } else if candidate["episode"] != nil {
            score += 20
        }

        if candidate["year"] != nil && candidate["movie"] != nil {
            score += 25
        }

        if candidate["endepisode"] != nil {
            score += 10
        }

        return score
    }
}

private extension String {
    func containsRegex(_ pattern: String) -> Bool {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return false
        }
        let range = NSRange(startIndex..., in: self)
        return regex.firstMatch(in: self, options: [], range: range) != nil
    }

    func firstCapture(_ pattern: String, name: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let range = NSRange(startIndex..., in: self)
        guard let match = regex.firstMatch(in: self, options: [], range: range) else {
            return nil
        }
        let nsrange = match.range(withName: name)
        guard nsrange.location != NSNotFound, let swiftRange = Range(nsrange, in: self) else {
            return nil
        }
        return String(self[swiftRange])
    }

    func firstCapture(_ pattern: String, index: Int) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let range = NSRange(startIndex..., in: self)
        guard let match = regex.firstMatch(in: self, options: [], range: range),
              index < match.numberOfRanges
        else {
            return nil
        }
        let nsrange = match.range(at: index)
        guard nsrange.location != NSNotFound, let swiftRange = Range(nsrange, in: self) else {
            return nil
        }
        return String(self[swiftRange])
    }

    func normalizedTitleCandidate() -> String {
        self
            .replacingOccurrences(of: ".", with: " ")
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func pathLeaf() -> String {
        let trimmed = self.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.contains("/") else { return trimmed }
        return (trimmed as NSString).lastPathComponent
    }
}


// MARK: - Parser API and filename rules

/**
 * @file ParseVideoFilename.swift
 * @author Maury Markowitz
 * @date 5 February 2023
 *
 * @title ParseVideoFilename
 * @brief Parses filenames of video files to extract season and episode data
 */

import Foundation

struct RulesBasedFilenameParser {
    /// VERSION string
    static let version = "1.0"

    private struct PreparedParseInput {
        var result: [String: String]
        let normalized: String
        let unstripped: String
    }

    /**
     * Returns a dictionary of [String: String] containing any matches against the list of patterns.
     * This is the only public method.
     *
     * @param list a node in the list to traverse.
     * @return the previous node.
    */
    static func parse(_ filename: String, originalFilename: String? = nil) -> [ParsedMediaMetadata] {
        parseNew(filename, originalFilename: originalFilename)
    }

    static func parseNew(_ filename: String, originalFilename: String? = nil) -> [ParsedMediaMetadata] {
        let fields = parseNewFields(filename)
        return MetadataParser.candidates(
            from: fields,
            originalFilename: originalFilename ?? URL(fileURLWithPath: filename).lastPathComponent,
            source: .rulesBasedFilename
        )
    }

    private static func parseNewFields(_ filename: String, defaults: [String: String] = [:]) -> [String: String] {
        guard var prepared = prepareInput(filename) else { return [:] }

        let engine = ParserEngine(rules: setupRules())
        _ = engine.parse(
            originalFilename: prepared.unstripped,
            normalizedFilename: prepared.normalized,
            addTo: &prepared.result
        )

        if prepared.result["didParse"] != nil {
            reinterpretCompactYearAsYear(in: &prepared.result, filename: prepared.normalized)
            for (key, value) in defaults where prepared.result[key] == nil {
                prepared.result[key] = value
            }
        }
        return prepared.result
    }

    /// The compact SEE pattern can split a bare year such as 1981 into season 19
    /// and episode 81. Correct that parse here, before it enters the shared model.
    private static func reinterpretCompactYearAsYear(in fields: inout [String: String], filename: String) {
        guard let season = fields["season"].flatMap(Int.init) else { return }

        let yearTokenPattern = try? NSRegularExpression(pattern: #"(?<!\d)((?:19|20)\d{2})(?!\d)"#)
        let fullRange = NSRange(filename.startIndex..., in: filename)
        guard let match = yearTokenPattern?.firstMatch(in: filename, range: fullRange),
              let yearRange = Range(match.range(at: 1), in: filename),
              let year = Int(filename[yearRange]) else { return }

        let episodeMatchesYear = fields["episode"].flatMap(Int.init).map {
            Int(String(format: "%02d%02d", season, $0)) == year
        } ?? false
        let seasonMatchesYearPrefix = fields["episode"] == nil && year / 100 == season
        guard episodeMatchesYear || seasonMatchesYearPrefix else { return }

        let explicitSeasonPattern = "(?i)\\b(?:s|se|season|series)\\s*0?\(season)\\b"
        let explicitEpisodePattern = "(?i)\\b(?:s|se|season)\\s*0?\(season)\\s*(?:e|ep|episode)\\s*\\d{1,3}\\b|\\b\(season)x\\d{1,3}\\b"
        if episodeMatchesYear,
           filename.range(of: explicitEpisodePattern, options: .regularExpression) != nil { return }
        if seasonMatchesYearPrefix,
           filename.range(of: explicitSeasonPattern, options: .regularExpression) != nil { return }

        fields["year"] = fields["year"] ?? String(year)
        fields.removeValue(forKey: "season")
        fields.removeValue(forKey: "episode")
    }

    private static func prepareInput(_ filename: String) -> PreparedParseInput? {
        var result = [String: String]()
        if filename.count == 0 {
            return nil
        }

        var file = filename
        let ext = (filename as NSString).pathExtension
        if ext.count > 0 {
            result["extension"] = ext
        }
        let dir = (filename as NSString).deletingLastPathComponent
        if dir.count > 0 {
            result["dir"] = dir
        }
        file = (filename as NSString).deletingPathExtension
        let unstrippedFile = file

        // Pattern rules operate on the file name. PathMarkerRule still receives
        // the full path through unstrippedFile for directory context.
        file = (file as NSString).lastPathComponent
        file = file.replacingOccurrences(of: "480p", with: "")
        file = file.replacingOccurrences(of: "720p", with: "")
        file = file.replacingOccurrences(of: "1080p", with: "")
        file = file.replacingOccurrences(of: "2160p", with: "")
        file = file.replacingOccurrences(of: "x263", with: "")
        file = file.replacingOccurrences(of: "x264", with: "")
        file = file.replacingOccurrences(of: "x265", with: "")

        return PreparedParseInput(result: result, normalized: file, unstripped: unstrippedFile)
    }

    /**
     * Sets up an array of regex patterns to parse the filenames. The
     * patterns are applied against the filename in order. New patterns
     * should be added here, in the proper sequence, likely at the bottom.
     */
    static func setupRules() -> [any ParserRule]
    {
        var rules = [any ParserRule]()

        rules.append(PathMarkerRule())

        // look for TV episodes from a DVD collection, DddEee format. Example:
        // Series Name.D01E02..avi
        rules.append(
            RegexParserRule(
                name: "dvd-episode",
                pattern: #"^(?:(?<name>.*?)[\/\s._-]+)?(?:d|dvd|disc|disk)[\s._]?(?<dvd>\d{1,2})[x\/\s._-]*(?:e|ep|episode)[\s._]?(?<episode>\d{1,2}(?:\.\d{1,2})?)(?:-?(?:(?:e|ep)[\s._]*)?(?<endepisode>\d{1,2}))?(?:[\s._]?(?:p|part)[\s._]?(?<part>\d+))?(?<subepisode>[a-z])?(?:[\/\s._-]*(?<episodename>[^\/]+?))?$"#,
                priority: 100
            )
        )

        // look for TV episodes in the common season/episode format, SssEee. Example:
        // Series Name.S01E02..avi
        rules.append(
            RegexParserRule(
                name: "season-episode-sxee",
                pattern: #"^(?:(?<name>.*?)[\/\s._-]+)?(?:s|se|season)[\s._]?(?<season>\d{1,2})[x\/\s._-]*(?:e|ep|episode)[\s._]?(?<episode>\d{1,2}(?:\.\d{1,2})?)(?:-?(?:(?:e|ep)[\s._]*)?(?<endepisode>\d{1,2}))?(?:[\s._]?(?:p|part)[\s._]?(?<part>\d+))?(?<subepisode>[a-z])?(?:[\/\s._-]*(?<episodename>[^\/]+?))?$"#,
                priority: 99
            )
        )

        // match against IMDB movie codes in the name. Example:
        // Movie Name [1996] [imdb 1234567].mkv
        rules.append(
            RegexParserRule(
                name: "movie-imdb",
                pattern: #"^(?<movie>.*?)?(?:[\/\s._-]*(?<openb>\[)?(?<year>(?:19|20)\d{2})(?(<openb>)\]))?(?:[\/\s._-]*(?<openc>\[)?(?:(?:imdb|tt)[\s._-]*)*(?<imdb>\d{7})(?(<openc>)\]))(?:[\s._-]*(?<title>[^\/]+?))?$"#,
                priority: 90
            )
        )

        // look for movies with a year in the title. Example:
        // Movie Name [1988].avi
        rules.append(
            RegexParserRule(
                name: "movie-year",
                pattern: #"^(?:(?<movie>.*?)[\/\s._-]*)?(?<openb>\[\(?)?(?<year>(?:19|20)\d{2})(?(<openb>)\)?\])(?:[\s._-]*(?<title>[^\/]+?))?$"#,
                priority: 80
            )
        )

        // look for television shows with season and episode in 'see' format. Example:
        // Series Name.102.Episode name.mkv
        rules.append(
            RegexParserRule(
                name: "episode-see",
                pattern: #"^(?!.*(?:19|20)\d{2})(?:(?<name>.*?)[\/\s._-]*)?(?<season>\d{1,2}?)(?<episode>\d{2})(?:[^0-9][\s._-]*(?<episodename>.+?))?$"#,
                priority: 70
            )
        )

        // look for television shows with a season and episode using "sxee" format. Example:
        // Series Name.1x02.Episode name.avi
        rules.append(
            RegexParserRule(
                name: "episode-sxee",
                pattern: #"^(?:(?<name>.*?)[\/\s._-]*)?(?<openb>\[)?(?<season>\d{1,2})[x\/](?<episode>\d{1,2})(?:-(?:\k<season>x)?(?<endepisode>\d{1,2}))?(?(<openb>)\])(?:[\s._-]*(?<episodename>[^\/]+?))?$"#,
                priority: 60
            )
        )

        // look for television shows with a season only. Example:
        // Series Name.s1.Episode name.m4v
        rules.append(
            RegexParserRule(
                name: "episode-season-only",
                pattern: #"^(?:(?<name>.*?)[\/\s._-]+)?(?:s|se|season|series)[\s._]?(?<season>\d{1,2})(?:[\/\s._-]*(?<episodename>[^\/]+?))?$"#,
                priority: 50
            )
        )

        // look for television shows with an episode only. Example:
        // Series Name.Episode 02.Episode name.mov
        rules.append(
            RegexParserRule(
                name: "episode-only",
                pattern: #"^(?!.*(?:19|20)\d{2})(?:(?<name>.*?)[\/\s._-]*)?(?:(?:e|ep|episode)[\s._]?)?(?<episode>\d{1,2})(?:-(?:e|ep)?(?<endepisode>\d{1,2}))?(?:(?:p|part)(?<part>\d+))?(?<subepisode>[a-z])?(?:[\/\s._-]*(?<episodename>[^\/]+?))?$"#,
                priority: 40
            )
        )

        // and if nothing else matches, assume its a movie and the name is the entire match
        rules.append(
            RegexParserRule(
                name: "movie-fallback",
                pattern: #"^(?<movie>.*)$"#,
                priority: 0
            )
        )

        rules.append(InferTypeRule())
        rules.append(MarkerFallbackRule())
        rules.append(NormalizeTitleRule())
        rules.append(MediaTagRule())

        // that's it!
        return rules
    }

    /**
     * Looks for any matching groups in the filename and adds them to the passed-in dictionary.
     *
     * @param withPattern A string containing the pattern to match on.
     * @param inFilename A string containing the filename to scan.
     * @param addTo A [String:String] dictionary of results.
     * @return true if the match was successful.
    */
    static func findMatches(withPattern pattern: String, inFilename string: String, addTo result: inout [String:String]) -> Bool
    {
        // make a mutatable version of the results
        var gotIt = false

        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return gotIt }
        let values = namedCaptureGroupMatches(forPattern: regex, inString: string)
        if values.count > 0 {
            // copy over everything we got
            result = result.merging(values) { (_, new) in new }

            // and mark this as a success
            result["didParse"] = "1"
            gotIt = true
        }
        return gotIt
    }

    /**
    * Converts a roman numeral string to an Int. Returns nil if it can't be converted.
    *
    * This does not support "large numbers" as these will not appear in the filenames,
    * where the largest numbers we expect are year numbers less than 3999
    */
    func romanNumeralValue(_ romanNumber: String) -> Int?  {
        guard romanNumber.range(of: "^(?=[MDCLXVI])M*(C[MD]|D?C{0,3})(X[CL]|L?X{0,3})(I[XV]|V?I{0,3})$", options: .regularExpression) != nil else {
            return nil
        }
        var result = 0
        var maxValue = 0
        romanNumber.uppercased().reversed().forEach {
            let value: Int
            switch $0 {
            case "M":
                value = 1000
            case "D":
                value = 500
            case "C":
                value = 100
            case "L":
                value = 50
            case "X":
                value = 10
            case "V":
                value = 5
            case "I":
                value = 1
            default:
                value = 0
            }
            maxValue = max(value, maxValue)
            result += value == maxValue ? value : -value
        }
        return result
    }
}
