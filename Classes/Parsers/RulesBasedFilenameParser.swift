// This is a native Swift version of the ReBulk rule engine and rulesets from
// the GuessIt project. No code is shared beyond the regex patterns.
// The original project is licensed under LGPL-3.0-or-later.

import Foundation

// Shared only with the legacy regex parser, which keeps its rules separate.
struct ParserContext {
    let originalFilename: String
    let normalizedFilename: String
    var result: [String: String]
    var markerValues: [String: String]
}

struct RegexParserRule {
    let name: String
    let pattern: String
    let priority: Int

    func apply(context: inout ParserContext) -> Bool {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(
                in: context.normalizedFilename,
                range: NSRange(context.normalizedFilename.startIndex..., in: context.normalizedFilename)
              ) else { return false }

        let patternText = pattern
        let groupNameRegex = try? NSRegularExpression(pattern: #"\(\?<([A-Za-z][A-Za-z0-9_]*)>"#)
        let groupNames = groupNameRegex?.matches(
            in: patternText,
            range: NSRange(patternText.startIndex..., in: patternText)
        ).compactMap { result -> String? in
            guard let range = Range(result.range(at: 1), in: patternText) else { return nil }
            return String(patternText[range])
        } ?? []

        var values = [String: String]()
        for groupName in groupNames {
            let range = match.range(withName: groupName)
            guard range.location != NSNotFound,
                  let swiftRange = Range(range, in: context.normalizedFilename) else { continue }
            values[groupName] = String(context.normalizedFilename[swiftRange])
        }
        guard !values.isEmpty else { return false }
        context.result.merge(values) { _, new in new }
        context.result["didParse"] = "1"
        return true
    }
}

struct RulesBasedFilenameParser {
    static let version = "2.0"

    private struct Match {
        let range: Range<String.Index>
        let season: Int?
        let episode: Int?
        let year: Int?
    }

    static func parse(_ filename: String, originalFilename: String? = nil) -> [ParsedMediaMetadata] {
        parseNew(filename, originalFilename: originalFilename)
    }

    static func parseNew(_ filename: String, originalFilename: String? = nil) -> [ParsedMediaMetadata] {
        guard let fields = parseFields(filename),
              let originalFilename = originalFilename ?? Optional(URL(fileURLWithPath: filename).lastPathComponent)
        else { return [] }

        return MetadataParser.candidates(
            from: fields,
            originalFilename: originalFilename,
            source: .rulesBasedFilename
        )
    }

    private static func parseFields(_ path: String) -> [String: String]? {
        let url = URL(fileURLWithPath: path)
        let fileName = url.lastPathComponent
        guard !fileName.isEmpty else { return nil }

        let stem = url.deletingPathExtension().lastPathComponent
        guard !stem.isEmpty else { return nil }

        let hasDirectoryContext = path.contains("/") || path.contains("\\")
        let pathTitle = hasDirectoryContext ? seriesTitleFromPath(url.deletingLastPathComponent()) : nil
        let pathSeason = hasDirectoryContext ? seasonFromPath(url.deletingLastPathComponent()) : nil
        let yearMatch = findMovieYear(in: stem)
        let episodeMatch = findEpisode(in: stem, movieYearRange: yearMatch?.range)
        let episodeDetailRange = findEpisodeDetail(in: stem)
        // GuessIt's EpisodeDetailValidator removes a detail such as "Special"
        // unless it is adjacent to a season or episode. A detached word must
        // not by itself force an episode classification ("Special Edition").
        let hasEpisodeContext = episodeMatch != nil || pathSeason != nil
        let validatedEpisodeDetailRange = hasEpisodeContext ? episodeDetailRange : nil
        // A year can appear before an episode marker in the same file part
        // (for example, `Series.2020.S02E01`). GuessIt's title-hole logic
        // treats the year as metadata, so keep it out of the title prefix too.

        var title: String
        var fields = [String: String](minimumCapacity: 7)
        fields["didParse"] = "1"
        if !url.pathExtension.isEmpty {
            fields["container"] = url.pathExtension.lowercased()
        }
        collectReleaseProperties(from: stem, into: &fields)

        if let episodeMatch {
            let yearIsLeading = yearMatch?.range.lowerBound == stem.startIndex
            let titleEnd = yearIsLeading ? episodeMatch.range.lowerBound : (yearMatch?.range.lowerBound ?? episodeMatch.range.lowerBound)
            let prefixEnd = min(titleEnd, episodeMatch.range.lowerBound)
            let prefix = String(stem[..<prefixEnd])
            title = cleanedTitle(
                removingLeadingDuplicateEpisodeNumber(
                    from: prefix,
                    episode: episodeMatch.episode,
                    episodeRange: episodeMatch.range,
                    in: stem
                )
            )
            if let split = splitEpisodeSeriesTitle(title) {
                title = split.primary
                fields["alternative_title"] = split.alternative
            }
            if title.isEmpty { title = pathTitle ?? "" }
            if title.isEmpty,
               let suffixRange = Range(
                   NSRange(
                       location: NSMaxRange(NSRange(episodeMatch.range, in: stem)),
                       length: stem.utf16.count - NSMaxRange(NSRange(episodeMatch.range, in: stem))
                   ),
                   in: stem
               ) {
                // GuessIt's title-from-position rules can use the first title
                // hole after a leading season/episode marker when no title
                // exists before it, as in "S01E05 - Series Name".
                var suffix = String(stem[suffixRange])
                if let suffixYear = findMovieYear(in: suffix) {
                    suffix = String(suffix[..<suffixYear.range.lowerBound])
                }
                title = cleanedTitle(suffix)
            }
            fields["isTV"] = "1"
            fields["type"] = "episode"
            if let yearMatch {
                fields["year"] = String(yearMatch.year ?? 0)
            }
            if let season = episodeMatch.season ?? pathSeason { fields["season"] = String(season) }
            if let episode = episodeMatch.episode {
                fields["episode"] = String(episode)
                if episodeMatch.season == nil, episode >= 100 {
                    fields["absolute_episode"] = String(episode)
                }
            }
        } else if let yearMatch {
            let yearNSRange = NSRange(yearMatch.range, in: stem)
            if yearNSRange.location == 0,
               let afterYear = Range(NSRange(location: NSMaxRange(yearNSRange), length: stem.utf16.count - NSMaxRange(yearNSRange)), in: stem) {
                let suffix = String(stem[afterYear]).trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
                title = cleanedTitle(suffix)
            } else {
                let prefix = String(stem[..<yearMatch.range.lowerBound])
                title = cleanedTitle(prefix)
            }
            fields["isMovie"] = "1"
            fields["type"] = "movie"
            fields["year"] = String(yearMatch.year ?? 0)
        } else {
            title = cleanedTitle(stem)
            if title.isEmpty, let pathTitle {
                title = cleanedTitle(pathTitle)
            }
            fields["isMovie"] = "1"
            fields["type"] = "movie"
        }

        // GuessIt's TitleFromPosition also takes title candidates from every
        // path component containing a year (for example, a movie folder). The
        // folder often has cleaner spelling than a release filename.
        if fields["type"] == "movie", yearMatch == nil,
           let pathMovieTitle = movieTitleFromPath(url.deletingLastPathComponent()) {
            title = pathMovieTitle
        }

        // GuessIt's title rule examines each path component. When a folder
        // contains release metadata and the file component yields only a
        // lowercase release-like token, use the title hole from that folder.
        let parentComponent = url.deletingLastPathComponent().lastPathComponent
        let hasParentReleaseMarkers = parentComponent.containsRegex(
            #"(?i)\b(?:dvdrip|bdrip|brrip|webrip|web[ ._-]?dl|hdtv|xvid|divx|x26[45]|h[ ._-]?26[45]|repack|proper|limited|remux)\b"#
        )
        if fields["type"] == "movie", yearMatch == nil,
           hasParentReleaseMarkers,
           title == title.lowercased(),
           !title.contains(where: { $0.isWhitespace }),
           let pathTitle,
           !["movie", "movies", "series", "tv"].contains(pathTitle.lowercased()),
           pathTitle != title {
            title = pathTitle
        }

        if let releaseGroup = fields["release_group"] {
            title = removingTrailingReleaseGroup(releaseGroup, from: title)
        }
        title = reorderTitle(title)
        guard !title.isEmpty else { return nil }
        if fields["type"] == "episode" {
            fields["name"] = title
            fields["title"] = title
            if let episodeMatch {
                let suffix = String(stem[episodeMatch.range.upperBound...])
                let episodeTitle = cleanedTitle(suffix)
                if !episodeTitle.isEmpty { fields["episode_title"] = episodeTitle }
            } else if let validatedEpisodeDetailRange {
                let suffix = String(stem[validatedEpisodeDetailRange.upperBound...])
                let episodeTitle = cleanedTitle(suffix)
                if !episodeTitle.isEmpty { fields["episode_title"] = episodeTitle }
            }
        } else {
            fields["movie"] = title
            fields["title"] = title
        }
        return fields
    }

    private static func collectReleaseProperties(from filename: String, into fields: inout [String: String]) {
        func firstCapture(_ pattern: String, group: Int = 1) -> String? {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: filename, range: NSRange(filename.startIndex..., in: filename)),
                  group < match.numberOfRanges,
                  let range = Range(match.range(at: group), in: filename) else { return nil }
            return String(filename[range])
        }

        func append(_ key: String, _ value: String?) {
            guard let value, !value.isEmpty else { return }
            var values = fields[key, default: ""].split(separator: ",").map(String.init)
            if !values.contains(value) { values.append(value) }
            fields[key] = values.joined(separator: ", ")
        }

        fields["screen_size"] = firstCapture(#"(?i)\b(\d{3,4}(?:x|\*|×)\d{3,4}|(?:4320|2160|1440|1080|900|720|576|540|480|360)[pi])\b"#)
        fields["scan_type"] = firstCapture(#"(?i)\b\d{3,4}([pi])\b"#)?.lowercased()
        fields["aspect_ratio"] = firstCapture(#"(?i)\b(\d{1,2}(?:\.\d{1,2})?)\s*(?:ar|aspect)\b"#)
        let channelPatterns: [(String, String)] = [
            (#"(?i)\b(?:mono|1[._-]0(?:ch)?|1ch)\b"#, "1.0"),
            (#"(?i)\b(?:stereo|2[._-]0(?:ch)?|2ch)\b"#, "2.0"),
            (#"(?i)\b(?:5[._-][01]|6[._-]0|5ch|6ch)\b"#, "5.1"),
            (#"(?i)\b(?:7[._-][01]|7ch|8ch)\b"#, "7.1")
        ]
        for (pattern, channels) in channelPatterns where filename.containsRegex(pattern) {
            fields["audio_channels"] = channels
            break
        }
        if let frameRate = firstCapture(#"(?i)\b(\d{2,3}(?:\.\d{1,3})?)\s*fps\b"#) {
            fields["frame_rate"] = "\(frameRate) fps"
        } else if let frameRate = firstCapture(#"(?i)\b(?:\d{3,4}[pi])\s+(\d{2,3}(?:\.\d{1,3})?)\b"#) {
            fields["frame_rate"] = "\(frameRate) fps"
        }
        if let depth = firstCapture(#"(?i)\b(8|10|12)[ ._-]?bits?\b"#) {
            fields["color_depth"] = "\(depth)-bit"
        } else if filename.containsRegex(#"(?i)\byuv420p10\b|\bhi10p?\b|\bhevc10\b"#) {
            fields["color_depth"] = "10-bit"
        }
        if let width = firstCapture(#"(?i)\b(\d{3,4})(?:x|\*|×)\d{3,4}\b"#),
           let height = firstCapture(#"(?i)\b\d{3,4}(?:x|\*|×)(\d{3,4})\b"#),
           let widthValue = Double(width), let heightValue = Double(height), heightValue > 0 {
            fields["width"] = width
            fields["height"] = height
            let ratio = widthValue / heightValue
            fields["aspect_ratio"] = String(format: "%.3f", ratio)
            let standardHeights: Set<String> = ["360", "480", "540", "576", "720", "900", "1080", "1440", "2160", "4320"]
            if standardHeights.contains(height), (1.2..<2.8).contains(ratio) {
                fields["screen_size"] = "\(height)p"
                fields["scan_type"] = "p"
            } else {
                fields["screen_size"] = "\(width)x\(height)"
            }
        }
        if filename.containsRegex(#"(?i)\b4k\b"#), fields["screen_size"] == nil {
            fields["screen_size"] = "2160p"
            fields["scan_type"] = "p"
        }
        if let ratio = firstCapture(#"\b(\d{1,2}):(\d{1,2})\b"#),
           let numerator = Double(ratio),
           let denominator = Double(firstCapture(#"\b\d{1,2}:(\d{1,2})\b"#) ?? ""),
           denominator != 0 {
            fields["aspect_ratio"] = String(format: "%.2f", numerator / denominator)
        }

        if filename.containsRegex(#"(?i)\b(?:x265|h[ ._-]?265|hevc10?)\b"#) {
            fields["video_codec"] = "H.265"
        } else if filename.containsRegex(#"(?i)\b(?:x264|h[ ._-]?264|avc|mpeg[ ._-]?4[ ._-]?avc|avchd)\b"#) {
            fields["video_codec"] = "H.264"
        } else if filename.containsRegex(#"(?i)\b(?:mpeg[ ._-]?2|mp2v|[hx][ ._-]?262)\b"#) {
            fields["video_codec"] = "MPEG-2"
        } else if filename.containsRegex(#"(?i)\b(?:h[ ._-]?263|x263)\b"#) {
            fields["video_codec"] = "H.263"
        } else if filename.containsRegex(#"(?i)\bvc[ ._-]?1\b"#) {
            fields["video_codec"] = "VC-1"
        } else if filename.containsRegex(#"(?i)\brv\d{2}\b"#) {
            fields["video_codec"] = "RealVideo"
        } else if filename.containsRegex(#"(?i)\bvp9\b"#) {
            fields["video_codec"] = "VP9"
        } else if filename.containsRegex(#"(?i)\bvp80?\b"#) {
            fields["video_codec"] = "VP8"
        } else if filename.containsRegex(#"(?i)\bvp7\b"#) {
            fields["video_codec"] = "VP7"
        } else if filename.containsRegex(#"(?i)\b(?:xvid|divx)\b"#) {
            fields["video_codec"] = filename.containsRegex(#"(?i)\bdivx\b"#) ? "DivX" : "Xvid"
        } else if filename.containsRegex(#"(?i)\bdvdivx\b"#) {
            fields["video_codec"] = "DivX"
        }

        let videoProfiles: [(String, String)] = [
            (#"(?i)\b(?:high[ ._-]?10|hi10p?)\b"#, "High 10"),
            (#"(?i)\bhigh[ ._-]?4[.:_-]?2[.:_-]?2\b"#, "High 4:2:2"),
            (#"(?i)\bhigh[ ._-]?4[.:_-]?4[.:_-]?4\b"#, "High 4:4:4 Predictive"),
            (#"(?i)\bhi422p\b"#, "High 4:2:2"),
            (#"(?i)\bhi444pp\b"#, "High 4:4:4 Predictive"),
            (#"(?i)\bavchd\b"#, "Advanced Video Codec High Definition"),
            (#"(?i)\bhevc\b"#, "High Efficiency Video Coding"),
            (#"(?i)\b(?:svc|scalable[ ._-]+video[ ._-]+coding)\b"#, "Scalable Video Coding"),
            (#"(?i)\bbp\b"#, "Baseline"),
            (#"(?i)\b(?:xp|ep)\b"#, "Extended"),
            (#"(?i)\bmp\b"#, "Main"),
            (#"(?i)\b(?:hp|hip)\b"#, "High"),
            (#"(?i)\bbaseline\b"#, "Baseline"),
            (#"(?i)\bhigh\b"#, "High"),
            (#"(?i)\bmain\b"#, "Main"),
            (#"(?i)\bextended\b"#, "Extended")
        ]
        if fields["video_profile"] == nil,
           (fields["video_codec"] != nil || filename.containsRegex(#"(?i)\b(?:avc|h[ ._-]?26[45]|hevc)\b"#)),
           let profile = videoProfiles.first(where: { filename.containsRegex($0.0) })?.1 {
            fields["video_profile"] = profile
        }

        let audioCodecs: [(String, String)] = [
            (#"(?i)\b(?:dolby[ ._-]+)?(?:atmos)\b"#, "Dolby Atmos"),
            (#"(?i)\b(?:true[ ._-]?hd|truhd)\b"#, "Dolby TrueHD"),
            (#"(?i)\b(?:e[ ._-]?ac[ ._-]?3|eac3|ddp|dd\+|ddplus)\b"#, "Dolby Digital Plus"),
            (#"(?i)\b(?:ac[ ._-]?3|dd5[ ._-]?1)\b"#, "Dolby Digital"),
            (#"(?i)\b(?:dts[ ._-]?hd(?:[ ._-]?ma)?|dtshd)\b"#, "DTS-HD"),
            (#"(?i)\b(?:dts[ ._-]?x|dtsx)\b"#, "DTS:X"),
            (#"(?i)\b(?:linear[ ._-]?pcm|lpcm)\b"#, "LPCM"),
            (#"(?i)\bpcm\b"#, "PCM"),
            (#"(?i)\bflac\b"#, "FLAC"),
            (#"(?i)\baac\b"#, "AAC"),
            (#"(?i)\bdts\b"#, "DTS"),
            (#"(?i)\bmp2\b"#, "MP2"),
            (#"(?i)\bmp3\b"#, "MP3"),
            (#"(?i)\bopus\b"#, "Opus"),
            (#"(?i)\bvorbis\b"#, "Vorbis")
        ]
        let expandedAudioCodecs: [(String, String)] = [
            (#"(?i)\b(?:lame(?:\d+)-?\d*|lame)\b"#, "MP3"),
            (#"(?i)\bac[ ._-]?3d\b"#, "Dolby Digital"),
            (#"(?i)\b(?:dts[ ._-]?hd|dts[ ._-]?ma|dtshdma)\b"#, "DTS-HD")
        ]
        for (pattern, value) in audioCodecs where filename.containsRegex(pattern) {
            if value == "DTS",
               filename.containsRegex(#"(?i)\bdts[ ._-]?(?:hd|x)\b"#) {
                continue
            }
            append("audio_codec", value)
        }
        for (pattern, value) in expandedAudioCodecs where filename.containsRegex(pattern) {
            append("audio_codec", value)
        }
        let audioProfiles: [(String, String)] = [
            (#"(?i)\b(?:dts[ ._-]?hd[ ._-]?ma|dtshdma)\b"#, "Master Audio"),
            (#"(?i)\bdts[ ._-]?hd[ ._-]?(?:hr|hra)\b"#, "High Resolution Audio"),
            (#"(?i)\bdts[ ._-]?es\b"#, "Extended Surround"),
            (#"(?i)\bhe[ ._-]?aac\b"#, "High Efficiency"),
            (#"(?i)\blc[ ._-]?aac\b"#, "Low Complexity"),
            (#"(?i)\b(?:dd|ac[ ._-]?3)[ ._-]?hq\b"#, "High Quality"),
            (#"(?i)\b(?:dd|ac[ ._-]?3)[ ._-]?ex\b"#, "EX")
        ]
        for (pattern, value) in audioProfiles where filename.containsRegex(pattern) {
            append("audio_profile", value)
        }
        if filename.containsRegex(#"(?i)\b(?:dxva|d3d11va|cuda|vulkan)\b"#) {
            fields["video_api"] = firstCapture(#"(?i)\b(dxva|d3d11va|cuda|vulkan)\b"#)?.uppercased()
        }

        let sources: [(String, String)] = [
            (#"(?i)\b(?:uhd[ ._-]?blu[ ._-]?ray|ultra[ ._-]?hd[ ._-]?blu[ ._-]?ray)\b"#, "Ultra HD Blu-ray"),
            (#"(?i)\b(?:hd[ ._-]?dvd|hddvd)\b"#, "HD-DVD"),
            (#"(?i)\b(?:blu[ ._-]?ray|bluray|bd(?:25|50|5|9)?)\b"#, "Blu-ray"),
            (#"(?i)\b(?:web[ ._-]?dl|web[ ._-]?rip|webrip|dl[ ._-]?web)\b"#, "Web"),
            (#"(?i)\bhdtv\b"#, "HDTV"),
            (#"(?i)\b(?:pdtv|digital[ ._-]?tv|dvb)\b"#, "Digital TV"),
            (#"(?i)\b(?:uhdtv|ultra[ ._-]?hdtv|uhd[ ._-]?tv)\b"#, "Ultra HDTV"),
            (#"(?i)\banalog[ ._-]?hdtv\b"#, "Analog HDTV"),
            (#"(?i)\b(?:dvd|dvdrip)\b"#, "DVD"),
            (#"(?i)\b(?:hdtc|hdtelecine)\b"#, "HD Telecine"),
            (#"(?i)\b(?:hdtelesync|hdts)\b"#, "HD Telesync"),
            (#"(?i)\bhdcam\b"#, "HD Camera"),
            (#"(?i)\bcam\b"#, "Camera"),
            (#"(?i)\b(?:telecine|tcrip)\b"#, "Telecine"),
            (#"(?i)\b(?:telesync|tsrip)\b"#, "Telesync"),
            (#"(?i)\b(?:laser[ ._-]?disc|ldrip)\b"#, "Laserdisc"),
            (#"(?i)\b(?:satellite|sat|dsr|dth)\b"#, "Satellite"),
            (#"(?i)\b(?:vod|video[ ._-]?on[ ._-]?demand)\b"#, "Video on Demand"),
            (#"(?i)\bppv\b"#, "Pay-per-view"),
            (#"(?i)\bdm\b"#, "Digital Master"),
            (#"(?i)\b(?:sdtv|tvrip)\b"#, "TV"),
            (#"(?i)\bworkprint\b"#, "Workprint"),
            (#"(?i)\b(?:vhs)\b"#, "VHS")
        ]
        for (pattern, value) in sources where filename.containsRegex(pattern) {
            append("source", value)
        }
        let compactSources: [(String, String)] = [
            (#"(?i)\b(?:web[ ._-]?cap)(?:[ ._-]?rip)?\b"#, "Web"),
            (#"(?i)\b(?:br[ ._-]?rip|br(?=[ ._-]?(?:scr(?:eener)?|mux)))\b"#, "Blu-ray"),
            (#"(?i)\b(?:dvd[ ._-]?r|video[ ._-]?ts)\b"#, "DVD"),
            (#"(?i)\b(?:hd[ ._-]?tc|hd[ ._-]?telecine)\b"#, "HD Telecine"),
            (#"(?i)\b(?:tc)(?=[ ._-]?rip)\b"#, "Telecine"),
            (#"(?i)\b(?:ts)(?=[ ._-]?rip)\b"#, "Telesync"),
            (#"(?i)\b(?:tv[ ._-]?dub)\b"#, "TV"),
            (#"(?i)\bpd[ ._-]?tv\b"#, "Digital TV"),
            (#"(?i)\bsd[ ._-]?tv\b"#, "TV")
        ]
        for (pattern, value) in compactSources where filename.containsRegex(pattern) {
            append("source", value)
        }
        if filename.containsRegex(#"(?i)\b(?:br[ ._-]?rip|br(?=[ ._-]?(?:scr(?:eener)?|mux)))\b"#) {
            fields["another"] = "Reencoded"
        }
        if filename.containsRegex(#"(?i)\bweb[ ._-]?cap\b"#) {
            fields["another"] = "Rip"
        }
        if filename.containsRegex(#"(?i)\b(?:rip|camrip|dvdrip|bdrip|brrip|webrip|webcap|hdtvrip|tvrip|hdtc|hdts|telesync|telecine|ppvrip|satellite.?rip)\b"#) {
            append("other", "Rip")
        }
        if filename.containsRegex(#"(?i)\bbrrip\b"#) {
            fields["another"] = "Reencoded"
        } else if filename.containsRegex(#"(?i)\bwebcap\b"#) {
            fields["another"] = "Rip"
        }

        let editions: [(String, String)] = [
            (#"(?i)\b(?:director'?s?|dir)[ ._-]+definitive[ ._-]+cut\b"#, "Director's Definitive Cut"),
            (#"(?i)\bdirectors?[ ._-]*cut\b"#, "Director's Cut"),
            (#"(?i)\balternative[ ._-]+cut\b"#, "Alternative Cut"),
            (#"(?i)\bcollector'?s?\b"#, "Collector"),
            (#"(?i)\bdeluxe\b"#, "Deluxe"),
            (#"(?i)\bfan[ ._-]+edit(?:ion)?\b"#, "Fan"),
            (#"(?i)\bfestival\b"#, "Festival"),
            (#"(?i)\bextended\b"#, "Extended"),
            (#"(?i)\btheatrical\b"#, "Theatrical"),
            (#"(?i)\buncut\b"#, "Uncut"),
            (#"(?i)\buncensored\b"#, "Uncensored"),
            (#"(?i)\bunrated\b"#, "Unrated"),
            (#"(?i)\brestored\b"#, "Restored"),
            (#"(?i)\bremastered\b"#, "Remastered"),
            (#"(?i)\bspecial\b"#, "Special"),
            (#"(?i)\bultimate\b"#, "Ultimate"),
            (#"(?i)\blimited\b"#, "Limited"),
            (#"(?i)\bcriterion\b"#, "Criterion"),
            (#"(?i)\bimax\b"#, "IMAX")
        ]
        for (pattern, value) in editions where filename.containsRegex(pattern) {
            append("edition", value)
        }

        if filename.containsRegex(#"(?i)\b(?:hdr10\+|hdr10plus)\b"#) {
            append("other", "HDR10+")
        } else if filename.containsRegex(#"(?i)\bhdr10\b"#) {
            append("other", "HDR10")
        }
        if filename.containsRegex(#"(?i)\bdolby[ ._-]?vision\b"#) {
            append("other", "Dolby Vision")
        }
        if filename.containsRegex(#"(?i)\b(?:proper|repack)\b"#) {
            append("other", filename.containsRegex(#"(?i)\bproper\b"#) ? "Proper" : "Repack")
            if let count = firstCapture(#"(?i)\bproper[ ._-]*0?(\d+)\b"#) {
                fields["proper_count"] = count
            } else if filename.containsRegex(#"(?i)\bproper\b"#) {
                fields["proper_count"] = "1"
            }
        }
        if filename.containsRegex(#"(?i)\b3d\b"#) {
            append("other", "3D")
        }
        let has3DContext = filename.containsRegex(#"(?i)\b3d\b|\bvirtual[ ._-]?reality\b"#)
        if has3DContext || filename.containsRegex(#"(?i)\b(?:half[ ._-]?sbs|hsbs|side[ ._-]?by[ ._-]?side|half[ ._-]?(?:ou|over[ ._-]?under)|hou|over[ ._-]?under)\b"#) {
            for (pattern, value) in [
                (#"(?i)\b(?:half[ ._-]?sbs|hsbs)\b"#, "Half Side By Side"),
                (#"(?i)\b(?:half[ ._-]?(?:ou|over[ ._-]?under)|hou)\b"#, "Half Over Under"),
                (#"(?i)\b(?:sbs|side[ ._-]?by[ ._-]?side)\b"#, "Side By Side"),
                (#"(?i)\b(?:ou|over[ ._-]?under)\b"#, "Over Under")
            ] where filename.containsRegex(pattern) {
                append("other", value)
            }
        }
        let otherTags: [(String, String)] = [
            (#"(?i)\bdual[ ._-]?audio\b"#, "Dual Audio"),
            (#"(?i)\bremux\b"#, "Remux"),
            (#"(?i)\bscreener\b|\bdvdscr\b"#, "Screener"),
            (#"(?i)\bsample\b"#, "Sample"),
            (#"(?i)\breencoded\b"#, "Reencoded"),
            (#"(?i)\blimited\b"#, "Limited"),
            (#"(?i)\bcomplete\b"#, "Complete"),
            (#"(?i)\bdocumentary\b"#, "Documentary"),
            (#"(?i)\btrailer\b"#, "Trailer"),
            (#"(?i)\bhardcoded[ ._-]?subs?\b"#, "Hardcoded Subtitles"),
            (#"(?i)\bopen[ ._-]?matte\b"#, "Open Matte"),
            (#"(?i)\bcolorized\b"#, "Colorized"),
            (#"(?i)\bwidescreen\b"#, "Widescreen"),
            (#"(?i)\binternal\b"#, "Internal"),
            (#"(?i)\brepost\b"#, "Repost"),
            (#"(?i)\bretail\b"#, "Retail"),
            (#"(?i)\bpreair\b"#, "Preair"),
            (#"(?i)\bhybrid\b"#, "Hybrid"),
            (#"(?i)\bupscaled\b"#, "Upscaled"),
            (#"(?i)\b(?:ultra[ ._-]?hd|uhd)\b"#, "Ultra HD"),
            (#"(?i)\b(?:full[ ._-]?hd|fhd)\b"#, "Full HD"),
            (#"(?i)\b(?:high[ ._-]?frame[ ._-]?rate|hfr)\b"#, "High Frame Rate"),
            (#"(?i)\b(?:variable[ ._-]?frame[ ._-]?rate|vfr)\b"#, "Variable Frame Rate"),
            (#"(?i)\bvirtual[ ._-]?reality\b"#, "Virtual Reality")
        ]
        for (pattern, value) in otherTags where filename.containsRegex(pattern) {
            append("other", value)
        }

        if let identifier = firstCapture(#"(?i)\b(tt\d{7,8})\b"#) {
            fields["imdb_id"] = identifier.lowercased()
        }
        fields["tmdb_id"] = firstCapture(#"(?i)\btmdb(?:id)?[ ._:#-]*(\d{1,9})\b"#)
        fields["tvdb_id"] = firstCapture(#"(?i)\btvdb(?:id)?[ ._:#-]*(\d{1,9})\b"#)
        fields["uuid"] = firstCapture(#"(?i)\b([0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12})\b"#)
            ?? guessedIdentifier(in: filename)
        fields["crc32"] = firstCapture(#"(?i)(?:^|[ ._-])([0-9a-f]{8})(?:$|[ ._-])"#)?.uppercased()
        if let date = firstCapture(#"\b((?:19|20|21)\d{2}[-.]\d{2}[-.]\d{2})\b"#) {
            fields["date"] = normalizedDate(date)
        } else if let date = firstCapture(#"\b((?:19|20|21)\d{6})\b"#), date.count == 8 {
            let normalized = "\(date.prefix(4))-\(date.dropFirst(4).prefix(2))-\(date.suffix(2))"
            fields["date"] = normalizedDate(normalized)
        }
        let bitratePattern = #"(?i)(?<![A-Za-z0-9])(\d+(?:\.\d+)?-?[kmg]b(?:ps|its?))(?![A-Za-z0-9])"#
        if let bitrateMatch = firstMatch(bitratePattern, in: filename) {
            let bitrate = bitrateMatch.capture
            let normalizedRate = bitrate.lowercased().replacingOccurrences(of: "-", with: "")
            let rateValue = Double(normalizedRate.prefix { $0.isNumber || $0 == "." }) ?? 0
            let isLowRate = normalizedRate.contains("kb") || (normalizedRate.contains("mb") && rateValue < 10)
            let audioCodecPattern = #"(?i)\b(?:aac|dts|ac[ ._-]?3|eac3|ddp|true[ ._-]?hd|flac|mp[23]|opus|vorbis|l?pcm|dolby[ ._-]?atmos)\b"#
            let hasFollowingAudioCodec = allMatchRanges(audioCodecPattern, in: filename).contains { audioRange in
                audioRange.lowerBound >= bitrateMatch.range.upperBound
                    && String(filename[bitrateMatch.range.upperBound..<audioRange.lowerBound]).allSatisfy { $0.isWhitespace || "._-".contains($0) }
            }
            let videoCuePattern = #"(?i)\b(?:web[ ._-]?dl|webrip|bluray|hdtv|dvd|\d{3,4}[pi]|x26[45]|h[ ._-]?26[45]|hevc|avc|vp9|xvid)\b"#
            let precedingVideoCue = allMatchRanges(videoCuePattern, in: filename).last(where: { $0.upperBound <= bitrateMatch.range.lowerBound })
            let hasAdjacentVideoCue = precedingVideoCue.map {
                String(filename[$0.upperBound..<bitrateMatch.range.lowerBound]).allSatisfy { $0.isWhitespace || "._-".contains($0) }
            } ?? false

            if hasAdjacentVideoCue && !(hasFollowingAudioCodec && isLowRate) {
                fields["video_bit_rate"] = bitrate
            } else {
                fields["audio_bit_rate"] = bitrate
            }
        }

        let languageTags: [(String, String)] = [
            ("eng|english", "English"),
            ("fre|fra|french", "French"),
            ("spa|spanish", "Spanish"),
            ("ita|italian", "Italian"),
            ("ger|deu|german", "German"),
            ("jpn|japanese", "Japanese"),
            ("kor|korean", "Korean"),
            ("por|portuguese", "Portuguese"),
            ("rus|russian", "Russian"),
            ("ara|arabic", "Arabic"), ("chi|zho|chinese|mandarin", "Chinese"),
            ("dut|nld|dutch", "Dutch"), ("fin|finnish", "Finnish"),
            ("gre|ell|greek", "Greek"), ("heb|hebrew", "Hebrew"),
            ("hin|hindi", "Hindi"), ("hun|hungarian", "Hungarian"),
            ("ice|isl|icelandic", "Icelandic"), ("ind|indonesian", "Indonesian"),
            ("nor|norwegian", "Norwegian"), ("pol|polish", "Polish"),
            ("swe|swedish", "Swedish"), ("tha|thai", "Thai"),
            ("tur|turkish", "Turkish"), ("ukr|ukrainian", "Ukrainian"),
            ("vie|vietnamese", "Vietnamese"), ("ces|cze|czech", "Czech"),
            ("dan|danish", "Danish"), ("rum|ron|romanian", "Romanian"),
            ("bul|bulgarian", "Bulgarian"), ("hrv|cro|croatian", "Croatian"),
            ("srp|serbian", "Serbian"), ("slv|slovenian", "Slovenian"),
            ("msa|may|malay", "Malay"), ("tam|tamil", "Tamil"),
            ("tel|telugu", "Telugu"), ("ben|bengali", "Bengali"),
            ("urd|urdu", "Urdu")
        ]
        for (tokens, value) in languageTags where filename.containsRegex(#"(?i)\b(?:\#(tokens))\b"#) {
            if filename.containsRegex(#"(?i)\bsubs?(?:title)?[ ._-]*(?:\#(tokens))\b|\b(?:\#(tokens))[ ._-]*subs?(?:title)?\b|\bsubbed[ ._-]*(?:\#(tokens))\b|\b(?:\#(tokens))[ ._-]*subbed\b"#) {
                append("subtitle_language", value)
            } else {
                append("language", value)
            }
        }

        let streamingServices: [(String, String)] = [
            (#"(?i)\bnetflix\b"#, "Netflix"), (#"(?i)\b(?:amazon|amzn)\b"#, "Amazon Prime"),
            (#"(?i)\b(?:dsnp|disney\+?)\b"#, "Disney+"), (#"(?i)\b(?:atvp|appletv\+?)\b"#, "AppleTV"),
            (#"(?i)\b(?:hmax|hbomax)\b"#, "HBO Max"), (#"(?i)\b(?:hulu)\b"#, "Hulu"),
            (#"(?i)\b(?:pmtp|paramount\+?)\b"#, "Paramount+"),
            (#"(?i)\b(?:hbo|hbogo)\b"#, "HBO Go"),
            (#"(?i)\b(?:discovery\+|dplus)\b"#, "Discovery Plus"),
            (#"(?i)\bpeacock\b"#, "Peacock"),
            (#"(?i)\bcrunchyroll\b"#, "Crunchy Roll"),
            (#"(?i)\b(?:bbc[ ._-]?iplayer|iplayer)\b"#, "BBC iPlayer"),
            (#"(?i)\bitunes\b"#, "iTunes"),
            (#"(?i)\b(?:youtube|youtube[ ._-]?red)\b"#, "YouTube Red"),
            (#"(?i)\b(?:nowtv|now[ ._-]?tv)\b"#, "NowTV"),
            (#"(?i)\bstan\b"#, "Stan"),
            (#"(?i)\bcrave\b"#, "Crave"),
            (#"(?i)\btubi\b"#, "TubiTV"),
            (#"(?i)\b(?:roku|roku[ ._-]?channel)\b"#, "The Roku Channel"),
            (#"(?i)\bviki\b"#, "Viki"),
            (#"(?i)\b(?:crackle)\b"#, "Crackle"),
            (#"(?i)\b(?:curiosity[ ._-]?stream)\b"#, "CuriosityStream"),
            (#"(?i)\b(?:discovery[ ._-]?plus)\b"#, "Discovery Plus"),
            (#"(?i)\bhoichoi\b"#, "hoichoi"), (#"(?i)\biflix\b"#, "iflix"),
            (#"(?i)\biqiyi\b"#, "iQIYI"), (#"(?i)\bmubi\b"#, "MUBI"),
            (#"(?i)\brakuten[ ._-]?tv\b"#, "Rakuten TV"), (#"(?i)\bshowtime\b"#, "Showtime"),
            (#"(?i)\bstarz\b"#, "Starz"), (#"(?i)\bsyfy\b"#, "Syfy"),
            (#"(?i)\bvimeo\b"#, "Vimeo"), (#"(?i)\bvrv\b"#, "VRV"),
            (#"(?i)\b(?:paramount[ ._-]?plus)\b"#, "Paramount+")
        ]
        for (pattern, value) in streamingServices where filename.containsRegex(pattern) {
            fields["streaming_service"] = value
        }
        let streamingAbbreviations: [(String, String)] = [
            ("9NOW", "9Now"), ("AMZN", "Amazon Prime"), ("APTV", "AppleTV"), ("CBC", "CBC"),
            ("CBS", "CBS"), ("CNBC", "CNBC"), ("CRAV", "Crave"), ("CRKL", "Crackle"),
            ("CUR", "CuriosityStream"), ("DISC", "Discovery"), ("DSCP", "Discovery Plus"),
            ("EPIX", "ePix"), ("ESPN", "ESPN"), ("FXTL", "Foxtel"), ("GLBL", "Global"),
            ("HGTV", "HGTV"), ("HIST", "History"), ("ITV", "ITV"), ("MAX", "Max"),
            ("MUBI", "MUBI"), ("NATG", "National Geographic"), ("NBA", "NBA TV"),
            ("NBC", "NBC"), ("NFB", "National Film Board"), ("NFL", "NFL"), ("NRK", "Norsk Rikskringkasting"),
            ("ODK", "OnDemandKorea"), ("OPTO", "Opto"), ("PBS", "PBS"), ("PCOK", "Peacock"),
            ("PSN", "Playstation Network"), ("RKTN", "Rakuten TV"), ("ROKU", "The Roku Channel"),
            ("SBS", "SBS"), ("SHO", "Showtime"), ("STZ", "Starz"), ("SYFY", "Syfy"),
            ("TBS", "TBS"), ("TLC", "TLC"), ("TVING", "TVING"), ("TVNZ", "TVNZ"),
            ("UFC", "UFC"), ("UKTV", "UKTV"), ("USAN", "USA Network"), ("VICE", "Viceland"),
            ("VIKI", "Viki"), ("VMEO", "Vimeo"), ("VRV", "VRV"), ("ZDF", "ZDF")
        ]
        for (token, service) in streamingAbbreviations
            where filename.containsRegex(#"(?:^|[ ._-])\#(token)(?:$|[ ._-])"#) {
            fields["streaming_service"] = service
        }

        if let website = firstCapture(#"(?i)(?:^|[^a-z0-9])(?:www\.)?((?:[a-z0-9-]+\.)+(?:co\.uk|org\.uk|com\.au|co\.jp|com\.br|com|net|org|tv|co|io|uk|de|fr|ru|jp|au|ca|us|info|biz|me|app|dev|xyz|online|site|tech|cc|to|ws|eu|nl|es|it|pl|in|cn|kr|br|se|no|fi|ch|be|at|dk|nz|mx|ar|za|gr|pt|cz|hu|ro|tr|ua|id|sg|hk|tw|il|ie|is|sk|si|hr|bg|lt|lv|ee|by|md|ge|am|kz|th|my|ph|vn|pk|bd|ng|ke|eg|sa|ae|qa|cl))(?=$|[^a-z0-9.])"#) {
            fields["website"] = website.lowercased()
        }
        if let size = firstCapture(#"(?i)\b(\d+(?:\.\d+)?-?[mgt]b)\b"#) {
            fields["size"] = size.replacingOccurrences(of: "-", with: "").uppercased()
        }
        if let cd = firstCapture(#"(?i)(?<!\d)\bcd-?0?(\d{1,2})(?:-?of-?0?(\d{1,2}))?\b"#),
           let number = Int(cd), (1..<100).contains(number) {
            fields["cd"] = cd
            if let count = firstCapture(#"(?i)(?<!\d)\bcd-?0?\d{1,2}-?of-?0?(\d{1,2})\b"#),
               let countValue = Int(count), (1..<100).contains(countValue) {
                fields["cd_count"] = count
            }
        } else if let count = firstCapture(#"(?i)(?<!\d)\b(\d{1,2})-?cds?\b"#),
                  let countValue = Int(count), (1..<100).contains(countValue) {
            fields["cd_count"] = count
        }
        if let disc = firstCapture(#"(?i)\b(?:disc|disk)-?0?(\d{1,2})\b"#),
           let discNumber = Int(disc), (1..<100).contains(discNumber) {
            fields["disc"] = disc
        }
        if let part = findPart(in: filename) {
            fields["part"] = String(part.value)
        }
        if let filmMatch = firstMatch(#"(?i)(?:^|[ ._-])f(\d{1,2})(?=$|[ ._-])"#, in: filename),
           let filmNumber = Int(filmMatch.capture),
           filmMatch.range.lowerBound > filename.startIndex {
            let franchiseTitle = cleanedTitle(String(filename[..<filmMatch.range.lowerBound]))
            // GuessIt's film property represents a numbered entry in a named
            // franchise (for example, "James Bond f17"). A leading F1 is part
            // of a title such as "F1 The Movie", so it is not treated as a film
            // number without a title before it.
            if !franchiseTitle.isEmpty {
                fields["film"] = String(filmNumber)
                fields["film_title"] = franchiseTitle
            }
        }
        let volumePattern = #"(?i)\bvol(?:([0-9]{1,3})|(?:ume)?[ ._-]+([0-9]{1,3}))\b"#
        fields["volume"] = firstCapture(volumePattern, group: 1) ?? firstCapture(volumePattern, group: 2)
        fields["week"] = firstCapture(#"(?i)\bweek[ ._-]*0?([1-9]|[1-4]\d|5[0-2])\b"#)
        fields["version"] = firstCapture(#"(?i)\bv(\d{1,3})\b"#)
        fields["episode_count"] = firstCapture(#"(?i)\b(?:episode|ep|episodio|folge)[ ._-]*\d{1,3}[ ._-]*(?:of|de|von|/)[ ._-]*(\d{1,3})\b"#)
            ?? firstCapture(#"(?i)\b(\d{1,3})[ ._-]*(?:episodes?|eps?)\b"#)
            ?? firstCapture(#"(?i)(?<!\d)\d{1,3}[._ -]*(?:of|sur|de|di|von|van|din|из)[._ -]*(\d{1,3})(?!\d)"#)
        fields["season_count"] = firstCapture(#"(?i)\b(?:season|staffel|temporada|saison|stagione)[ ._-]*\d{1,2}[ ._-]*(?:of|de|von|/)[ ._-]*(\d{1,2})\b"#)
            ?? firstCapture(#"(?i)\b(\d{1,2})[ ._-]*seasons?\b"#)
        fields["credits_number"] = firstCapture(#"(?i)\b(?:op|ed|opening|ending)[ ._-]*0?(\d{1,2}[a-z]?)\b"#)
        if let creditNumber = fields["credits_number"] {
            let credits = filename.containsRegex(#"(?i)\b(?:ed|ending)\b"#) ? "Ending Credits" : "Opening Credits"
            fields["episode_details"] = credits
            append("other", credits)
            fields["credits_number"] = creditNumber
        }
        if filename.containsRegex(#"(?i)\b(?:mini[ ._-]?sode|minisode)\b"#) {
            fields["episode_format"] = "Minisode"
        }
        if filename.containsRegex(#"(?i)\b(?:bonus|extras?|featurette)\b"#) {
            fields["bonus"] = firstCapture(#"(?i)\b(?:bonus|extras?|featurette)\b[^\[\]()]*?\bx(\d+)\b"#) ?? "1"
            if let title = firstCapture(#"(?i)\b(?:bonus|extras?|featurette)[ ._-]*(.*?)(?:[ ._-]+x\d+)?$"#) {
                let cleaned = cleanedTitle(title)
                if !cleaned.isEmpty { fields["bonus_title"] = cleaned }
            }
        } else if let bonusCount = firstCapture(#"(?i)\bbonus[ ._-]*x(\d+)\b"#) {
            fields["bonus"] = bonusCount
        }
        if filename.containsRegex(#"(?i)\b(?:mkv|mp4|m4v|mov|avi|webm|mpeg|mpg|ts|m2ts|mts|flv|wmv|asf|ogv|vob|3gp)\b"#) {
            fields["mimetype"] = mimeType(for: fields["container"] ?? "")
        }
        if let alternativeTitle = firstCapture(#"(?i)\b(?:aka|also[ ._-]+known[ ._-]+as)\b[ .:_-]*([^\[\]()]+)"#) {
            let title = cleanedTitle(alternativeTitle)
            if !title.isEmpty { fields["alternative_title"] = title }
        }
        if let episodeDetails = firstCapture(
            #"(?i)\b(final|pilot|specials?|unaired|opening[ ._-]+credits|ending[ ._-]+credits)\b"#
        ) {
            fields["episode_details"] = episodeDetails.capitalized
        }

        let countryTags: [(String, String)] = [
            (#"(?:\[|\(|[ ._-])US(?:\]|\)|[ ._-])"#, "United States"),
            (#"(?:\[|\(|[ ._-])UK(?:\]|\)|[ ._-])"#, "United Kingdom"),
            (#"(?:\[|\(|[ ._-])CA(?:\]|\)|[ ._-])"#, "Canada"),
            (#"(?:\[|\(|[ ._-])AU(?:\]|\)|[ ._-])"#, "Australia"),
            (#"(?:\[|\(|[ ._-])JP(?:\]|\)|[ ._-])"#, "Japan"),
            (#"(?:\[|\(|[ ._-])FR(?:\]|\)|[ ._-])"#, "France"),
            (#"(?:\[|\(|[ ._-])DE(?:\]|\)|[ ._-])"#, "Germany"),
            (#"(?:\[|\(|[ ._-])NZ(?:\]|\)|[ ._-])"#, "New Zealand"),
            (#"(?:\[|\(|[ ._-])IE(?:\]|\)|[ ._-])"#, "Ireland"),
            (#"(?:\[|\(|[ ._-])ES(?:\]|\)|[ ._-])"#, "Spain"),
            (#"(?:\[|\(|[ ._-])IT(?:\]|\)|[ ._-])"#, "Italy"),
            (#"(?:\[|\(|[ ._-])RU(?:\]|\)|[ ._-])"#, "Russia"),
            (#"(?:\[|\(|[ ._-])BR(?:\]|\)|[ ._-])"#, "Brazil"),
            (#"(?:\[|\(|[ ._-])CN(?:\]|\)|[ ._-])"#, "China"),
            (#"(?:\[|\(|[ ._-])KR(?:\]|\)|[ ._-])"#, "South Korea"),
            (#"(?:\[|\(|[ ._-])IN(?:\]|\)|[ ._-])"#, "India"),
            (#"(?:\[|\(|[ ._-])MX(?:\]|\)|[ ._-])"#, "Mexico"),
            (#"(?:\[|\(|[ ._-])NL(?:\]|\)|[ ._-])"#, "Netherlands"),
            (#"(?:\[|\(|[ ._-])SE(?:\]|\)|[ ._-])"#, "Sweden"),
            (#"(?:\[|\(|[ ._-])NO(?:\]|\)|[ ._-])"#, "Norway"),
            (#"(?:\[|\(|[ ._-])FI(?:\]|\)|[ ._-])"#, "Finland"),
            (#"(?:\[|\(|[ ._-])DK(?:\]|\)|[ ._-])"#, "Denmark"),
            (#"(?:\[|\(|[ ._-])CH(?:\]|\)|[ ._-])"#, "Switzerland"),
            (#"(?:\[|\(|[ ._-])BE(?:\]|\)|[ ._-])"#, "Belgium"),
            (#"(?:\[|\(|[ ._-])AT(?:\]|\)|[ ._-])"#, "Austria"),
            (#"(?:\[|\(|[ ._-])PL(?:\]|\)|[ ._-])"#, "Poland"),
            (#"(?:\[|\(|[ ._-])PT(?:\]|\)|[ ._-])"#, "Portugal"),
            (#"(?:\[|\(|[ ._-])TR(?:\]|\)|[ ._-])"#, "Turkey"),
            (#"(?:\[|\(|[ ._-])GR(?:\]|\)|[ ._-])"#, "Greece"),
            (#"(?:\[|\(|[ ._-])CZ(?:\]|\)|[ ._-])"#, "Czech Republic"),
            (#"(?:\[|\(|[ ._-])HU(?:\]|\)|[ ._-])"#, "Hungary"),
            (#"(?:\[|\(|[ ._-])RO(?:\]|\)|[ ._-])"#, "Romania"),
            (#"(?:\[|\(|[ ._-])UA(?:\]|\)|[ ._-])"#, "Ukraine"),
            (#"(?:\[|\(|[ ._-])ZA(?:\]|\)|[ ._-])"#, "South Africa"),
            (#"(?:\[|\(|[ ._-])AR(?:\]|\)|[ ._-])"#, "Argentina"),
            (#"(?:\[|\(|[ ._-])TH(?:\]|\)|[ ._-])"#, "Thailand"),
            (#"(?:\[|\(|[ ._-])SG(?:\]|\)|[ ._-])"#, "Singapore"),
            (#"(?:\[|\(|[ ._-])HK(?:\]|\)|[ ._-])"#, "Hong Kong"),
            (#"(?:\[|\(|[ ._-])TW(?:\]|\)|[ ._-])"#, "Taiwan"),
            (#"(?:\[|\(|[ ._-])IL(?:\]|\)|[ ._-])"#, "Israel")
        ]
        for (pattern, country) in countryTags where filename.containsRegex(pattern) {
            append("country", country)
        }

        // GuessIt recognizes release groups from the trailing filename component.
        if let group = firstCapture(#"[- ]([A-Za-z0-9][A-Za-z0-9._-]{1,})$"#) {
            let cleaned = group.trimmingCharacters(in: CharacterSet(charactersIn: ".-_ "))
            let hasReleaseMarkers = filename.containsRegex(
                #"(?i)\b(?:480|576|720|1080|1440|2160)p\b|\b(?:x26[45]|h[._-]?26[45]|hevc|av1|web[._-]?dl|webrip|bluray|hdtv|dvdrip)\b"#
            )
            let isUppercaseGroup = cleaned.rangeOfCharacter(from: .letters) != nil
                && cleaned == cleaned.uppercased()
            if !cleaned.isEmpty,
               (hasReleaseMarkers || isUppercaseGroup),
               !cleaned.containsRegex(#"(?i)^(?:480|576|720|1080|1440|2160)p?$|^(?:x26[45]|h[._-]?26[45]|hevc|av1|web[._-]?dl|webrip|bluray|hdtv|dvdrip)$"#) {
                fields["release_group"] = cleaned
            }
        }
    }

    private static func findEpisode(in filename: String, movieYearRange: Range<String.Index>?) -> Match? {
        let patterns: [(String, Int?, Int?)] = [
            // CJK conventions from GuessIt's episode rules: 第三季, 第十二話,
            // Japanese シーズン3, and the Chinese 3期 form.
            (#"第([0-9]{1,4}|[一二两三四五六七八九]?十[一二三四五六七八九]?|[零一二两三四五六七八九])季"#, 1, nil),
            (#"第([0-9]{1,4}|[一二两三四五六七八九]?十[一二三四五六七八九]?|[零一二两三四五六七八九])[話话集]"#, nil, 1),
            (#"(?i)(?:シーズン|シリーズ)[ ._-]*(\d{1,2})(?!\d)"#, 1, nil),
            (#"(?<!\d)(\d{1,2})期"#, 1, nil),
            // Common translated labels. GuessIt uses language-specific configured
            // vocabularies; these explicit labels cover the common word-first forms.
            (#"(?i)(?:season|series|staffel|temporada|saison|stagione|сезон)[ ._-]*0?(\d{1,2})[ ._-]*(?:episode|ep|folge|episodio|cap[ií]tulo|[еэ]пизод)[ ._-]*0?(\d{1,3})(?!\d)"#, 1, 2),
            (#"(?i)(?:season|series|staffel|temporada|saison|stagione|сезон)[ ._-]*0?(\d{1,2})(?!\d)"#, 1, nil),
            (#"(?i)(?:episode|folge|episodio|cap[ií]tulo|[еэ]пизод)[ ._-]*0?(\d{1,3})(?!\d)"#, nil, 1),
            // GuessIt's configured number-first episode words (for example,
            // "24 серия", "08 seriya", and "7.Bölüm"). These are strong
            // markers and must be recognized before weak standalone numbers.
            (#"(?i)(?:^|[\s._-])0?(\d{1,3})(?:ª|º|°|a|o|-?(?:й|я|е|го|ая|ый|ое))?[ ._-]*(?:серия|серии|эпизод|seria|serii|serija|episodio|cap[ií]tulo|bölüm|bolum|rész)(?![\p{L}\p{N}_])"#, nil, 1),
            // GuessIt's season-marker chain accepts the compound episode
            // marker "xE" (for example, S06xE01) as well as the more common
            // S06E01 form.
            (#"(?i)(?:^|[\s._-])(?:season|s)[ ._-]*(\d{1,2})[ ._-]*(?:xe|ex|e|x)[ ._-]*(\d{1,3})(?!\d)"#, 1, 2),
            // Number-first conventions such as "2 Staffel 5 Folge" and
            // "1 temporada 3 episodio".
            (#"(?i)(?:^|[ ._-])(\d{1,2})[ ._-]*(?:staffel|temporada|saison|stagione|сезон|sezon|évad)[ ._-]*(\d{1,3})[ ._-]*(?:folge|episodio|episodios|cap[ií]tulo|episode|episodes|серия|серии|эпизод|seria|serii|serija|bölüm|bolum|rész)(?![\p{L}\p{N}_])"#, 1, 2),
            (#"(?i)(?:^|[\s._-])(?:d|dvd|disc|disk)[\s._-]*\d{1,2}[\s._-]*(?:e|ep|episode)[\s._-]*0?(\d{1,3})(?!\d)"#, nil, 1),
            (#"(?i)(?:^|[\s._-])(?:s|season|series)[\s._-]*0?(\d{1,2})[\s._-]*(?:e|ep|episode)[\s._-]*0?(\d{1,3})(?!\d)"#, 1, 2),
            // GuessIt's weak zero-prefixed episode match can follow a separate
            // season marker without an E (for example, S1.03). Keep the season
            // and episode together so the episode is not lost to the season-only
            // marker's earlier match.
            (#"(?i)(?:^|[\s._-])(?:s|season|series)[\s._-]*0?(\d{1,2})[._ -]+0(\d{1,2})(?!\d)"#, 1, 2),
            (#"(?i)(?:^|[\s._-])(\d{1,2})\s*x\s*0?(\d{1,3})(?!\d)"#, 1, 2),
            (#"(?i)(?:^|[\s._-])(?:s|se|season|series)[\s._-]*0?(\d{1,2})\b"#, 1, nil),
            (#"(?i)(?:^|[\s._-])(?:e|ep|episode)[\s._-]*0?(\d{1,3})(?!\d)"#, nil, 1),
            // GuessIt's detached "episode of count" rule. The count is a
            // separate internal property upstream; the episode number remains
            // the episode value (for example, 015_of_203 -> episode 15).
            // Keep it after explicit markers so a part count cannot replace
            // an SxxEyy reading, but before weak standalone numbers.
            (#"(?i)(\d+)[._ -]*(?:of|sur|de|di|von|van|din|из)[._ -]*(\d+)(?:[._ -]*(?:episodes?|épisodes?|eps?|ep|episodios?|cap[ií]tulos?|aflevering|afl|folge|odcinek|episodul|avsnitt))?"#, nil, 1),
            // GuessIt's weak two-digit episode candidate; WeakConflictSolver decides if it survives.
            (#"(?<!\d)(\d{2})(?!\d)"#, nil, 1),
            // GuessIt's zero-prefixed weak episode candidate (012, 03).
            (#"(?<!\d)0(\d{1,2})(?!\d)"#, nil, 1),
            // GuessIt's weak_duplicate convention: 213 can mean S02E13.
            (#"(?<!\d)(\d{1,2})(\d{2})(?!\d)"#, 1, 2),
            // GuessIt's weak_episode convention: 112 is an absolute episode candidate.
            (#"(?<!\d)(\d{3,4})(?!\d)"#, nil, 1)
        ]

        let matcher = GuessItMatcher()
        matcher.registerPathMarkers(nameOnly: true)
        try? matcher.registerGroupMarkers()
        registerScreenConflictEvidence(on: matcher)
        matcher.register(GuessItRule(
            name: "validate video profile evidence",
            stage: .preProcess,
            priority: GuessItRuleStage.preProcess.rawValue + 2
        ) { collection in
            validateVideoProfileEvidence(in: collection)
        })
        matcher.register(GuessItRule(
            name: "screen size episode conflict",
            stage: .preProcess,
            priority: GuessItRuleStage.preProcess.rawValue + 1
        ) { collection in
            resolveScreenSizeEpisodeConflicts(in: collection, filename: filename)
        })
        matcher.register(GuessItRule(
            name: "remove detached episode before credits",
            stage: .preProcess,
            priority: GuessItRuleStage.preProcess.rawValue - 1
        ) { collection in
            removeDetachedEpisodeNumbersBeforeCredits(in: collection, filename: filename)
        })
        for (index, (pattern, seasonGroup, episodeGroup)) in patterns.enumerated() {
            var captures = [GuessItCapture]()
            if let seasonGroup {
                captures.append(numberCapture(group: seasonGroup, property: "season"))
            }
            if let episodeGroup {
                captures.append(numberCapture(group: episodeGroup, property: "episode"))
            }
            var tags = Set<String>()
            if index == patterns.count - 2 {
                tags.formUnion(["weak-episode", "weak-duplicate"])
            } else if index >= patterns.count - 4 {
                tags.insert("weak-episode")
            }
            guard let rulePattern = try? GuessItPattern(
                name: "episode-pattern-\(index)",
                regex: pattern,
                options: [.caseInsensitive],
                captures: captures,
                tags: tags,
                priority: patterns.count - index,
                captureOutput: .flat
            ) else { continue }
            matcher.register(rulePattern)
        }

        let matched = matcher.matches(in: filename)
        let orderedRuleNames = patterns.indices.map { "episode-pattern-\($0)" }
        let weakTwoDigitPatternIndex = patterns.count - 4
        let weakZeroPatternIndex = patterns.count - 3
        let weakDuplicatePatternIndex = patterns.count - 2
        let weakEpisodePatternIndex = patterns.count - 1
        let hasWeakDuplicateCandidate = matched.all.contains {
            $0.initiator.name == "episode-pattern-\(weakDuplicatePatternIndex)"
        }
        let hasExplicitEpisodeCandidate = patterns.indices
            .filter {
                $0 < weakTwoDigitPatternIndex
                    && patterns[$0].1 != nil
                    && patterns[$0].2 != nil
            }
            .contains { index in
                matched.all.contains { $0.initiator.name == "episode-pattern-\(index)" }
            }
        for ruleName in orderedRuleNames {
            let properties = matched.all.filter { $0.initiator.name == ruleName }
            // RemoveWeakDuplicate scans weak_duplicate matches from right to
            // left and keeps the last match for a repeated pattern in a
            // filepart. Preserve that winner when this pattern repeats.
            let candidateProperty = ruleName == "episode-pattern-\(weakDuplicatePatternIndex)"
                ? properties.last
                : properties.first
            guard let firstProperty = candidateProperty,
                  let matchRange = Range(firstProperty.initiator.range, in: filename) else { continue }
            let candidateRange = firstProperty.initiator.range
            if matched.named("cd").contains(where: {
                $0.range.location < NSMaxRange(candidateRange)
                    && candidateRange.location < NSMaxRange($0.range)
            }) {
                continue
            }
            if matched.named("color_depth").contains(where: {
                $0.range.location < NSMaxRange(candidateRange)
                    && candidateRange.location < NSMaxRange($0.range)
            }) {
                continue
            }

            let samePattern = properties.filter { $0.initiator.id == firstProperty.initiator.id }
            let season = samePattern.first(where: { $0.name == "season" })?.value as? Int
            let episode = samePattern.first(where: { $0.name == "episode" })?.value as? Int
            guard season != nil || episode != nil else { continue }

            if ruleName == "episode-pattern-\(weakTwoDigitPatternIndex)"
                || ruleName == "episode-pattern-\(weakZeroPatternIndex)"
                || ruleName == "episode-pattern-\(weakDuplicatePatternIndex)"
                || ruleName == "episode-pattern-\(weakEpisodePatternIndex)" {
                let weakEpisodeRuleNames: Set<String> = [
                    "episode-pattern-\(weakTwoDigitPatternIndex)",
                    "episode-pattern-\(weakZeroPatternIndex)",
                    "episode-pattern-\(weakEpisodePatternIndex)"
                ]
                let weakCandidateRuleNames = weakEpisodeRuleNames.union([
                    "episode-pattern-\(weakDuplicatePatternIndex)"
                ])
                if weakCandidateRuleNames.contains(ruleName),
                   isCompact4KEpisodeNumber(at: matchRange.lowerBound, in: filename) {
                    continue
                }
                let screenSizes = matched.named("screen_size").map(\.range)
                let overlapsScreenSize = screenSizes.contains {
                    candidateRange.location < NSMaxRange($0) && $0.location < NSMaxRange(candidateRange)
                }
                guard !overlapsScreenSize,
                      !isImmediatelyAfterReleaseMetadata(
                        weakRuleNames: weakCandidateRuleNames,
                        candidateRange: candidateRange,
                        in: matched,
                        filename: filename
                      ) else { continue }

                let hasAnimeEvidence = hasWeakEpisodeAnimeEvidence(in: filename, screenSizes: screenSizes)
                if ruleName != "episode-pattern-\(weakDuplicatePatternIndex)",
                   hasWeakDuplicateCandidate,
                   !hasExplicitEpisodeCandidate,
                   !hasAnimeEvidence {
                    // GuessIt's WeakConflictSolver removes weak_episode candidates
                    // when a weak_duplicate exists without an episode separator
                    // or an explicit SxxExx-style marker.
                    continue
                }
                let overlappingWeakDuplicate = matched.all.contains { match in
                    match.initiator.name == "episode-pattern-\(weakDuplicatePatternIndex)"
                        && match.range.location < NSMaxRange(candidateRange)
                        && candidateRange.location < match.end
                }
                let overlappingWeakEpisode = matched.all.contains { match in
                    weakEpisodeRuleNames.contains(match.initiator.name)
                        && match.range.location < NSMaxRange(candidateRange)
                        && candidateRange.location < match.end
                }
                if ruleName == "episode-pattern-\(weakDuplicatePatternIndex)" {
                    // GuessIt's WeakConflictSolver removes a duplicate for anime
                    // only when an overlapping absolute weak episode wins.
                    if hasAnimeEvidence && overlappingWeakEpisode { continue }
                } else if !hasAnimeEvidence && overlappingWeakDuplicate {
                    // Without anime evidence, an overlapping weak duplicate owns
                    // the number and suppresses the parallel weak episode.
                    continue
                }

                // GuessIt's RemoveWeakIfMovie drops weak episode readings when
                // this file part contains a valid year, except candidates
                // tagged as anime. The anime tag is approximated here from
                // the same evidence used by WeakConflictSolver.
                let overlapsMovieYear = movieYearRange?.overlaps(matchRange) ?? false
                // When the exact same token was independently identified as a
                // movie year, do not let broad anime evidence from release tags
                // turn it back into an episode candidate.
                guard !overlapsMovieYear else { continue }

                let hasYearEvidence = hasUnconflictedYearEvidence(
                    in: matched,
                    weakRuleNames: weakCandidateRuleNames,
                    candidateRange: candidateRange,
                    filename: filename
                )
                guard !hasYearEvidence || hasAnimeEvidence else { continue }

                if ruleName == "episode-pattern-\(weakDuplicatePatternIndex)" {
                    guard season != nil, episode != nil else { continue }
                } else if ruleName == "episode-pattern-\(weakTwoDigitPatternIndex)" {
                    guard episode != nil else { continue }
                } else {
                    guard episode != nil else { continue }
                }
            }

            if ruleName == "episode-pattern-\(patterns.count - 1)" {
                let prefix = filename[..<matchRange.lowerBound]
                guard !prefix.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            }

            return Match(range: matchRange, season: season, episode: episode, year: nil)
        }
        return nil
    }

    private static func isCompact4KEpisodeNumber(at index: String.Index, in filename: String) -> Bool {
        let prefix = filename[..<index]
        guard prefix.lowercased().hasSuffix("4k") else { return false }
        let beforeMarker = prefix.dropLast(2)
        guard let boundary = beforeMarker.last else { return true }
        return boundary.isWhitespace || boundary == "." || boundary == "_" || boundary == "-"
    }

    /// Removes a short episode number from the title prefix only when the same
    /// value was independently matched later in the filename as the episode.
    /// This handles names such as `01 Show Name - Episode 01` without treating
    /// unrelated numeric titles (for example, `2001: A Space Odyssey`) as an
    /// episode prefix.
    private static func removingLeadingDuplicateEpisodeNumber(
        from prefix: String,
        episode: Int?,
        episodeRange: Range<String.Index>,
        in filename: String
    ) -> String {
        guard let episode,
              let regex = try? NSRegularExpression(pattern: #"^\s*(\d{1,3})(?=[\s._-]+)"#),
              let match = regex.firstMatch(in: prefix, range: NSRange(prefix.startIndex..., in: prefix)),
              let numberRange = Range(match.range(at: 1), in: prefix),
              Int(prefix[numberRange]) == episode,
              episodeRange.lowerBound > filename.startIndex,
              let prefixEnd = Range(match.range, in: prefix)?.upperBound else {
            return prefix
        }

        let remainder = String(prefix[prefixEnd...])
        return remainder.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
    }

    private static func numberCapture(group: Int, property: String) -> GuessItCapture {
        GuessItCapture(groupIndex: group, propertyName: property) { rawValue in
            guard let number = Int(rawValue) ?? parseCJKNumber(rawValue) else { return nil }
            return AnyHashable(number)
        }
    }

    private static func registerScreenConflictEvidence(on matcher: GuessItMatcher) {
        let progressiveHeights = #"(?:360|480|540|576|900|1080|368|720|1440|2160|4320)"#
        let interlacedHeights = #"(?:360|480|540|576|900|1080)"#
        let resolutionSeparator = #"(?:x|\*|×)"#
        let optionalWidth = #"(?:(?:\d{3,4})"# + resolutionSeparator + #")?"#
        let frameRate = #"(?:23\.976|24(?:\.0{1,3})?|25(?:\.0{1,3})?|29\.970|30(?:\.0{1,3})?|48(?:\.0{1,3})?|50(?:\.0{1,3})?|60(?:\.0{1,3})?|120(?:\.0{1,3})?)"#
        let screenPatterns = [
            #"(?i)(?<![A-Za-z0-9])"# + optionalWidth + interlacedHeights + #"i"# + frameRate + #"?(?![A-Za-z0-9])"#,
            #"(?i)(?<![A-Za-z0-9])"# + optionalWidth + progressiveHeights + #"p"# + frameRate + #"?(?![A-Za-z0-9])"#,
            #"(?i)(?<![A-Za-z0-9])"# + optionalWidth + progressiveHeights + #"p?(?:hd)(?![A-Za-z0-9])"#,
            #"(?i)(?<![A-Za-z0-9])"# + optionalWidth + progressiveHeights + #"p?x?(?![A-Za-z0-9])"#,
            #"(?i)(?<![A-Za-z0-9])4k(?![A-Za-z0-9])"#,
            #"(?i)(?<![A-Za-z0-9])\d{3,4}(?:x|\*|×|-x-)\d{3,4}(?:up)?(?![A-Za-z0-9])"#
        ]

        // These matches stay in the local rule collection so later rules can use
        // the same named evidence. collectReleaseProperties remains responsible
        // for Moover's flattened output dictionary.
        let evidencePatterns: [(String, String)] = screenPatterns.map { ("screen_size", $0) } + [
            // GuessIt's configured cd-of-count expression takes precedence over
            // the episode parser's detached "1 of 2" count pattern.
            ("cd", #"(?i)(?<!\d)(?<![^\W\d_])cd-?(\d+)(?:-?of-?(\d+))?"#),
            // GuessIt's weak-episode cleanup inspects audio properties as neighboring
            // release metadata. Keep this private evidence aligned with the audio
            // codec spellings already collected above.
            ("audio_codec", #"(?i)(?<![A-Za-z0-9])(?:dolby[ ._-]+atmos|true[ ._-]?hd|truhd|e[ ._-]?ac[ ._-]?3|eac3|ddp|dd\+|ddplus|ac[ ._-]?3|dd5[ ._-]?1|dts[ ._-]?hd(?:[ ._-]?ma)?|dtshd|dts[ ._-]?x|dtsx|linear[ ._-]?pcm|lpcm|pcm|flac|aac|dts|mp2|mp3|opus|vorbis|lame(?:\d+)-?\d*|ac[ ._-]?3d)(?![A-Za-z0-9])"#),
            // GuessIt's color_depth rules recognize these tokens before weak
            // episode cleanup; preserve their spans so e.g. the 10 in 10bit
            // cannot be selected as an episode number.
            ("color_depth", #"(?i)(?<![A-Za-z0-9])(?:12.?bits?|10.?bits?|8.?bits?|yuv420p10|hi10p?)(?![A-Za-z0-9])"#),
            // GuessIt's date rules recognize configured years as spans; the
            // weak-episode cleanup uses those spans to reject unmarked numbers.
            ("year", #"(?<![\p{L}\p{N}])(?:19\d{2}|20(?:[0-2]\d|3[0-5]))(?![\p{L}\p{N}])"#),
            ("video_codec", #"(?i)(?<![A-Za-z0-9])(?:rv\d{2}|mpeg-?2|[hx]-?262|dvd.?divx|divx|xvid|vc-?1|vp7|vp8|vp80|vp9|[hx]-?263|[hx]-?264|(?:mpeg-?4)?avc(?:hd)?|[hx]-?265|hevc)(?![A-Za-z0-9])"#),
            ("video_profile", #"(?i)(?<![A-Za-z0-9])(?:baseline|extended|main|high|scalable[ ._-]+video[ ._-]+coding|avc(?:hd)?|hevc|high[ ._-]+(?:4:2:2|4:4:4[ ._-]+predictive|10)|bp|xp|ep|mp|hp|hip|sc|svc|hi422p|hi444pp|hi10p?)(?![A-Za-z0-9])"#),
            ("source", #"(?i)(?<![A-Za-z0-9])(?:blu[ ._-]?ray|bd(?:rip)?|brrip|hddvd|web[ ._-]?(?:dl|rip)|hdtv|pdtv|dsr|dvdrip|dvd|vhs|(?:hd[ ._-]?)?(?:cam|ts|tc)|telesync|telecine|workprint|ppv|digital[ ._-]+tv|laserdisc)(?![A-Za-z0-9])"#),
            ("other", #"(?i)(?<![A-Za-z0-9])(?:special[ ._-]+edition|proper|repack|limited|remux|internal|readnfo|retail|unrated|directors[ ._-]+cut)(?![A-Za-z0-9])"#),
            ("other", #"(?i)(?<![A-Za-z0-9])(?:nc-?op|creditless-?op(?:ening)?)(?:\d+[a-z]?)?(?![A-Za-z0-9])"#),
            ("other", #"(?i)(?<![A-Za-z0-9])(?:nc-?ed|creditless-(?:ed|ending))(?:\d+[a-z]?)?(?![A-Za-z0-9])"#),
            ("streaming_service", #"(?i)(?<![A-Za-z0-9])(?:netflix|amazon(?:[ ._-]+prime)?|hulu|disney\+?|hbo(?:[ ._-]+max)?|apple[ ._-]+tv\+?|paramount\+?|peacock|crunchyroll)(?![A-Za-z0-9])"#),
            ("date", #"(?i)(?<![A-Za-z0-9])(?:\d{4}[-./]\d{1,2}[-./]\d{1,2}|\d{1,2}[-./]\d{1,2}[-./]\d{4})(?![A-Za-z0-9])"#)
        ]

        for (_, (name, expression)) in evidencePatterns.enumerated() {
            guard let pattern = try? GuessItPattern(
                name: name,
                regex: expression,
                options: [],
                captureOutput: .every
            ) else { continue }
            matcher.register(pattern)
        }
    }

    private static func removeDetachedEpisodeNumbersBeforeCredits(
        in collection: GuessItMatchCollection,
        filename: String
    ) {
        let creditMarkers = collection.named("other").filter(isCreditSequenceMarker)
        guard !creditMarkers.isEmpty else { return }

        let candidates = collection.named("episode").filter { match in
            match.tags.contains("weak-episode")
        }
        var removeInitiators = Set<UUID>()

        for episode in candidates {
            guard let credits = creditMarkers.first(where: { $0.range.location >= episode.end }) else {
                if creditMarkers.contains(where: { episode.overlaps($0) }) {
                    removeInitiators.insert(episode.initiator.id)
                }
                continue
            }

            guard let episodeEnd = Range(NSRange(location: episode.end, length: 0), in: filename),
                  let creditsStart = Range(credits.range, in: filename),
                  let episodeStart = Range(episode.range, in: filename) else { continue }
            let gap = filename[episodeEnd.lowerBound..<creditsStart.lowerBound]
            let separators = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "._-[](){}"))
            guard gap.contains("-"), gap.trimmingCharacters(in: separators).isEmpty else { continue }

            let before = filename[..<episodeStart.lowerBound]
            let separatorsExceptDash = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "._[](){}"))
            if !before.trimmingCharacters(in: separatorsExceptDash).hasSuffix("-") {
                removeInitiators.insert(episode.initiator.id)
            }
        }

        let ids = Set(collection.all.filter { match in
            removeInitiators.contains(match.initiator.id)
        }.map(\.id))
        if !ids.isEmpty { collection.remove(ids: ids) }
    }

    private static func isCreditSequenceMarker(_ match: GuessItMatch) -> Bool {
        let token = match.raw.lowercased()
        return token.hasPrefix("ncop") || token.hasPrefix("nc-op")
            || token.hasPrefix("nced") || token.hasPrefix("nc-ed")
            || token.hasPrefix("creditless-op") || token.hasPrefix("creditless-ed")
            || token.hasPrefix("creditless-opening") || token.hasPrefix("creditless-ending")
    }

    private static func validateVideoProfileEvidence(in collection: GuessItMatchCollection) {
        let codecs = collection.named("video_codec")
        let invalidProfiles = collection.named("video_profile").filter { profile in
            !codecs.contains { codec in
                codec.range == profile.range || codec.end <= profile.range.location || profile.end <= codec.range.location
            }
        }
        collection.remove(ids: Set(invalidProfiles.map(\.id)))
    }

    private static func resolveScreenSizeEpisodeConflicts(
        in collection: GuessItMatchCollection,
        filename: String
    ) {
        let codecs = collection.named("video_codec")
        // GuessIt's season/episode conflict solver lets a recognized codec
        // claim a numeric substring inside its token (for example, 264 in
        // x264), so the shorter compact episode candidate loses that overlap.
        let codecConflicts = Set(collection.all.compactMap { match -> UUID? in
            guard match.name == "season" || match.name == "episode",
                  codecs.contains(where: { $0.range.location <= match.range.location && $0.end >= match.end }) else {
                return nil
            }
            return match.id
        })
        collection.remove(ids: codecConflicts)

        let screenSizeMatches = collection.named("screen_size")
        let screenSizes = screenSizeMatches.sorted { $0.range.location < $1.range.location }
            .reduce(into: [GuessItMatch]()) { unique, match in
                guard var previous = unique.last,
                      match.range.location < previous.end,
                      previous.range.location < match.end else {
                    unique.append(match)
                    return
                }

                let start = min(previous.range.location, match.range.location)
                let end = max(previous.end, match.end)
                previous.range = NSRange(location: start, length: end - start)
                if let mergedRange = Range(previous.range, in: filename) {
                    previous.raw = String(filename[mergedRange])
                }
                unique[unique.count - 1] = previous
            }
        guard let screenSize = screenSizes.first else { return }

        let groupRanges = collection.markers(named: "group").map(\.range)

        func group(containing match: GuessItMatch) -> NSRange? {
            groupRanges.first {
                $0.location <= match.range.location && NSMaxRange($0) >= match.end
            }
        }

        let evidenceNames: Set<String> = [
            "video_codec", "video_profile", "source", "other", "streaming_service", "date"
        ]
        let recognizedRanges = collection.all
            .filter { evidenceNames.contains($0.name) }
            .map(\.range)

        func gapHasNoHoles(from start: Int, to end: Int) -> Bool {
            guard start <= end else { return false }
            var cursor = start
            for range in recognizedRanges
                .filter({ $0.location < end && NSMaxRange($0) > start })
                .sorted(by: { $0.location < $1.location }) {
                let recognizedStart = max(start, range.location)
                let recognizedEnd = min(end, NSMaxRange(range))
                if recognizedStart > cursor {
                    guard let uncovered = Range(
                        NSRange(location: cursor, length: recognizedStart - cursor),
                        in: filename
                    ), filename[uncovered].allSatisfy(isGuessItSeparator) else { return false }
                }
                cursor = max(cursor, recognizedEnd)
            }
            if cursor < end {
                guard let uncovered = Range(NSRange(location: cursor, length: end - cursor), in: filename),
                      filename[uncovered].allSatisfy(isGuessItSeparator) else { return false }
            }
            return true
        }

        let screenRange = screenSize.range
        let conflicts = collection.all.filter { match in
            (match.name == "season" || match.name == "episode")
                && match.range.location < NSMaxRange(screenRange)
                && screenRange.location < match.end
        }
        guard !conflicts.isEmpty else { return }

        let following = collection.all
            .filter { ["video_codec", "video_profile"].contains($0.name) && $0.range.location >= screenSize.end }
            .min { $0.range.location < $1.range.location }
        var hasNeighbor = false
        if let following,
           gapHasNoHoles(
               from: screenSize.end,
               to: following.range.location
           ) {
            let sameGroup = group(containing: screenSize) == group(containing: following)
            if following.name == "video_profile"
                || (screenSizes.count == 1 && sameGroup) {
                hasNeighbor = true
            }
        }

        let precedingNames: Set<String> = ["date", "source", "other", "streaming_service"]
        let preceding = collection.all
            .filter { precedingNames.contains($0.name) && $0.end <= screenSize.range.location }
            .max { $0.end < $1.end }
        if let preceding,
           gapHasNoHoles(
               from: preceding.end,
               to: screenSize.range.location
           ) {
            hasNeighbor = true
        }

        if hasNeighbor {
            collection.remove(ids: Set(conflicts.map(\.id)))
        } else {
            collection.remove(ids: [screenSize.id])
        }
    }

    private static func isGuessItSeparator(_ character: Character) -> Bool {
        character.isWhitespace || "[](){}+*|=-_~#/\\.,;:".contains(character)
    }

    private static func isImmediatelyAfterReleaseMetadata(
        weakRuleNames: Set<String>,
        candidateRange: NSRange,
        in collection: GuessItMatchCollection,
        filename: String
    ) -> Bool {
        let weakMatches = collection.all
            .filter {
                weakRuleNames.contains($0.initiator.name)
                    && $0.initiator.range.location < NSMaxRange(candidateRange)
                    && candidateRange.location < NSMaxRange($0.initiator.range)
            }
            .sorted { $0.range.location < $1.range.location }
        guard let firstWeak = weakMatches.first else { return false }

        let precedingNames: Set<String> = [
            "audio_codec", "screen_size", "streaming_service", "source",
            "video_profile", "audio_channels", "audio_profile"
        ]
        let previous = collection.all
            .filter { precedingNames.contains($0.name) && $0.end <= firstWeak.range.location }
            .max { $0.end < $1.end }
        guard let previous else { return false }
        guard let gap = Range(
            NSRange(
                location: previous.end,
                length: firstWeak.range.location - previous.end
            ),
            in: filename
        ) else { return false }
        return filename[gap].allSatisfy(isGuessItSeparator)
    }

    private static func hasUnconflictedYearEvidence(
        in collection: GuessItMatchCollection,
        weakRuleNames: Set<String>,
        candidateRange: NSRange,
        filename: String
    ) -> Bool {
        let screenSizes = collection.named("screen_size").map(\.range)
        let dates = collection.named("date").map(\.range)
        let years = collection.named("year").filter { year in
            let overlaps: (NSRange) -> Bool = { range in
                year.range.location < NSMaxRange(range) && range.location < NSMaxRange(year.range)
            }
            return !screenSizes.contains(where: overlaps) && !dates.contains(where: overlaps)
        }
        guard let year = years.first else { return false }

        let overlapsCandidate = year.range.location < NSMaxRange(candidateRange)
            && candidateRange.location < NSMaxRange(year.range)
        if overlapsCandidate { return true }
        guard candidateRange.location >= NSMaxRange(year.range) else { return true }

        let firstFollowingWeakCandidate = collection.all
            .filter {
                weakRuleNames.contains($0.initiator.name)
                    && $0.initiator.range.location >= NSMaxRange(year.range)
            }
            .map { $0.initiator.range }
            .min { $0.location < $1.location }
        guard let firstFollowingWeakCandidate,
              firstFollowingWeakCandidate.location == candidateRange.location,
              let gap = Range(
                  NSRange(
                      location: NSMaxRange(year.range),
                      length: candidateRange.location - NSMaxRange(year.range)
                  ),
                  in: filename
              ),
              let followingText = Range(
                  NSRange(
                      location: NSMaxRange(candidateRange),
                      length: filename.utf16.count - NSMaxRange(candidateRange)
                  ),
                  in: filename
              ) else { return true }

        // GuessIt's RemoveWeakIfMovie preserves the private match immediately
        // after a year when only filename separators sit between them. A
        // number attached to a suffix such as `536p` is release metadata,
        // rather than that standalone adjacent match.
        let adjacentYearCandidate = filename[gap].allSatisfy(isGuessItSeparator)
            && (followingText.isEmpty || isGuessItSeparator(filename[followingText.lowerBound]))
        return !adjacentYearCandidate
    }

    private static func hasWeakEpisodeAnimeEvidence(in filename: String, screenSizes: [NSRange]) -> Bool {
        if filename.containsRegex(#"(?i)\b(?:ncop|nced|creditless[ ._-]?(?:op|ed))\b|\bv\d+\b"#)
            || hasLikelyCRC32Evidence(in: filename) {
            return true
        }

        // GuessIt's WeakConflictSolver recognizes a release group at the start
        // of a file part and a screen size contained in a bracketed group.
        if filename.range(of: #"^\s*\[[^\]]+\]"#, options: .regularExpression) != nil {
            return true
        }

        for screenSize in screenSizes {
            guard let before = Range(NSRange(location: 0, length: screenSize.location), in: filename),
                  let after = Range(NSRange(location: NSMaxRange(screenSize), length: filename.utf16.count - NSMaxRange(screenSize)), in: filename),
                  filename[after].firstIndex(where: { "])}".contains($0) }) != nil else { continue }
            let prefix = filename[before]
            guard let opening = prefix.lastIndex(where: { "[({".contains($0) }) else { continue }
            if let closing = prefix.lastIndex(where: { "])}".contains($0) }), closing > opening {
                continue
            }
            return true
        }
        return false
    }

    private static func hasLikelyCRC32Evidence(in filename: String) -> Bool {
        let pattern = #"(?i)(?<![A-F0-9])[A-F0-9]{8}(?![A-F0-9])"#
        return allMatchRanges(pattern, in: filename).contains { range in
            let value = String(filename[range])
            guard value.allSatisfy(\.isNumber), value.count == 8 else { return true }
            let digits = Array(value.compactMap(\.wholeNumberValue))
            let year = digits[0] * 1000 + digits[1] * 100 + digits[2] * 10 + digits[3]
            let month = digits[4] * 10 + digits[5]
            let day = digits[6] * 10 + digits[7]
            if !(1900...2199).contains(year) { return true }
            guard let utc = TimeZone(secondsFromGMT: 0) else { return false }
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = utc
            var components = DateComponents()
            components.calendar = calendar
            components.timeZone = calendar.timeZone
            components.year = year
            components.month = month
            components.day = day
            guard let date = calendar.date(from: components) else { return true }
            let normalized = calendar.dateComponents([.year, .month, .day], from: date)
            return normalized.year != year || normalized.month != month || normalized.day != day
        }
    }

    private static func findEpisodeDetail(in filename: String) -> Range<String.Index>? {
        let pattern = #"(?i)\b(?:final|pilot|specials?|unaired|opening[ ._-]+credits|ending[ ._-]+credits)\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: filename, range: NSRange(filename.startIndex..., in: filename)) else {
            return nil
        }
        return Range(match.range, in: filename)
    }

    private static func parseCJKNumber(_ value: String) -> Int? {
        let digits: [Character: Int] = ["零": 0, "一": 1, "二": 2, "两": 2, "三": 3, "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9]
        if value == "十" { return 10 }
        guard value.contains("十") else { return value.count == 1 ? value.first.flatMap { digits[$0] } : nil }
        let components = value.split(separator: "十", omittingEmptySubsequences: false)
        guard components.count == 2 else { return nil }
        let tens = components[0].isEmpty ? 1 : components[0].first.flatMap { digits[$0] }
        let ones = components[1].isEmpty ? 0 : components[1].first.flatMap { digits[$0] }
        guard let tens, let ones else { return nil }
        return tens * 10 + ones
    }

    private static func normalizedDate(_ rawValue: String) -> String? {
        let normalized = rawValue.replacingOccurrences(of: ".", with: "-")
        let components = normalized.split(separator: "-").compactMap { Int($0) }
        guard components.count == 3 else { return nil }
        var dateComponents = DateComponents()
        dateComponents.calendar = Calendar(identifier: .gregorian)
        dateComponents.timeZone = TimeZone(secondsFromGMT: 0)
        dateComponents.year = components[0]
        dateComponents.month = components[1]
        dateComponents.day = components[2]
        guard let date = dateComponents.calendar?.date(from: dateComponents) else { return nil }
        let verified = dateComponents.calendar?.dateComponents([.year, .month, .day], from: date)
        guard verified?.year == components[0], verified?.month == components[1], verified?.day == components[2] else {
            return nil
        }
        return String(format: "%04d-%02d-%02d", components[0], components[1], components[2])
    }

    // Mirrors GuessIt's CRC rule for identifier-like strings: require enough
    // alternation between digits and letters, plus varied letters, to avoid
    // classifying ordinary title words or long numeric values as UUIDs.
    private static func guessedIdentifier(in filename: String) -> String? {
        let pattern = #"(?<![A-Za-z0-9])[A-Za-z0-9-]{20,}(?![A-Za-z0-9])"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(filename.startIndex..., in: filename)
        for match in regex.matches(in: filename, range: range) {
            guard let swiftRange = Range(match.range, in: filename) else { continue }
            let candidate = String(filename[swiftRange])
            let letters = candidate.filter(\.isLetter)
            guard !letters.isEmpty else { continue }

            var transitions = 0
            var letterChanges = 0
            var previousKind: Int?
            var previousLetter: Character?
            for character in candidate {
                let kind: Int
                if character.isNumber {
                    kind = 0
                } else if character.isLetter {
                    kind = 1
                    if character != previousLetter { letterChanges += 1 }
                    previousLetter = character
                } else {
                    kind = 2
                }
                if let previousKind, kind != previousKind { transitions += 1 }
                previousKind = kind
            }

            let transitionRatio = Double(transitions) / Double(candidate.count)
            let letterChangeRatio = Double(letterChanges) / Double(letters.count)
            if transitionRatio > 0.4, letterChangeRatio > 0.4 { return candidate }
        }
        return nil
    }

    private static func findMovieYear(in filename: String) -> Match? {
        // Keep the bounds aligned with GuessIt's configured year range
        // (1900...2035); later values such as a series title's `2050` are text.
        let pattern = #"(?<![\p{L}\p{N}])(19\d{2}|20(?:[0-2]\d|3[0-5]))(?![\p{L}\p{N}])"#
        let screenSizePattern = #"(?i)(?<![A-Za-z0-9])(?:(?:\d{3,4})(?:x|\*|×))?(?:360|480|540|576|900|1080|368|720|1440|2160|4320)(?:i|p)?(?:hd)?x?(?![A-Za-z0-9])"#
        let screenSizes = allMatchRanges(screenSizePattern, in: filename).map { NSRange($0, in: filename) }
        let datePattern = #"(?<!\d)(?:\d{4}[-./]\d{1,2}[-./]\d{1,2}|\d{1,2}[-./]\d{1,2}[-./]\d{4})(?!\d)"#
        let dates = allMatchRanges(datePattern, in: filename).map { NSRange($0, in: filename) }
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let matches = regex.matches(in: filename, range: NSRange(filename.startIndex..., in: filename))
                .last(where: { year in
                    let overlaps: (NSRange) -> Bool = { range in
                        year.range.location < NSMaxRange(range) && range.location < NSMaxRange(year.range)
                    }
                    return !screenSizes.contains(where: overlaps) && !dates.contains(where: overlaps)
                }),
              let range = Range(matches.range, in: filename),
              let yearRange = Range(matches.range(at: 1), in: filename),
              let year = Int(filename[yearRange])
        else { return nil }

        // GuessIt's date rules recognize valid release years at the start of
        // a filename too; movie title extraction then takes the following hole.
        return Match(range: range, season: nil, episode: nil, year: year)
    }

    private static func seriesTitleFromPath(_ directory: URL) -> String? {
        for component in directory.pathComponents.reversed() where component != "/" {
            if component.range(of: #"(?i)^(?:season|series|s)[ ._-]*\d{1,2}$"#, options: .regularExpression) != nil {
                continue
            }
            let title = cleanedTitle(component)
            if !title.isEmpty { return title }
        }
        return nil
    }

    private static func movieTitleFromPath(_ directory: URL) -> String? {
        let yearPattern = #"(?<!\d)(?:18\d{2}|19\d{2}|20\d{2}|21\d{2})(?!\d)"#
        for component in directory.pathComponents.reversed() where component != "/" {
            guard let regex = try? NSRegularExpression(pattern: yearPattern),
                  let match = regex.firstMatch(in: component, range: NSRange(component.startIndex..., in: component)),
                  let yearRange = Range(match.range, in: component) else { continue }
            let candidate = cleanedTitle(String(component[..<yearRange.lowerBound]))
            if !candidate.isEmpty { return candidate }
        }
        return nil
    }

    private static func seasonFromPath(_ directory: URL) -> Int? {
        for component in directory.pathComponents.reversed() {
            guard let capture = firstCapture(
                #"(?i)^(?:season|series|s)[ ._-]*0?(\d{1,2})$"#,
                in: component
            ), let season = Int(capture) else { continue }
            return season
        }
        return nil
    }

    private static func firstCapture(_ pattern: String, in value: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)),
              match.numberOfRanges > 1,
              let range = Range(match.range(at: 1), in: value) else { return nil }
        return String(value[range])
    }

    private static func firstMatch(_ pattern: String, in value: String) -> (range: Range<String.Index>, capture: String)? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)),
              let range = Range(match.range, in: value),
              let captureRange = Range(match.range(at: 1), in: value) else { return nil }
        return (range, String(value[captureRange]))
    }

    private static func allMatchRanges(_ pattern: String, in value: String) -> [Range<String.Index>] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        return regex.matches(in: value, range: NSRange(value.startIndex..., in: value)).compactMap {
            Range($0.range, in: value)
        }
    }

    private static func parseNumeral(_ rawValue: String) -> Int? {
        if let integer = Int(rawValue) { return integer }
        let wordValues: [String: Int] = [
            "zero": 0, "zéro": 0,
            "one": 1, "un": 1, "une": 1,
            "two": 2, "deux": 2,
            "three": 3, "trois": 3,
            "four": 4, "quatre": 4,
            "five": 5, "cinq": 5,
            "six": 6,
            "seven": 7, "sept": 7,
            "eight": 8, "huit": 8,
            "nine": 9, "neuf": 9,
            "ten": 10, "dix": 10,
            "eleven": 11, "onze": 11,
            "twelve": 12, "douze": 12,
            "thirteen": 13, "treize": 13,
            "fourteen": 14, "quatorze": 14,
            "fifteen": 15, "quinze": 15,
            "sixteen": 16, "seize": 16,
            "seventeen": 17, "dix-sept": 17, "dixsept": 17,
            "eighteen": 18, "dix-huit": 18, "dixhuit": 18,
            "nineteen": 19, "dix-neuf": 19, "dixneuf": 19,
            "twenty": 20, "vingt": 20
        ]
        if let value = wordValues[rawValue.lowercased()] { return value }
        let romanPattern = #"(?i)^(?=[mdclxvi]+)m{0,4}(?:cm|cd|d?c{0,3})(?:xc|xl|l?x{0,3})(?:ix|iv|v?i{0,3})$"#
        guard rawValue.containsRegex(romanPattern) else { return nil }
        let values: [Character: Int] = ["i": 1, "v": 5, "x": 10, "l": 50, "c": 100, "d": 500, "m": 1000]
        let numerals = Array(rawValue.lowercased())
        guard !numerals.isEmpty, numerals.allSatisfy({ values[$0] != nil }) else { return nil }
        var total = 0
        for index in numerals.indices {
            let current = values[numerals[index], default: 0]
            let next = numerals.index(after: index)
            if next < numerals.endIndex, current < values[numerals[next], default: 0] {
                total -= current
            } else {
                total += current
            }
        }
        return total
    }

    private static func findPart(in filename: String) -> (range: Range<String.Index>, value: Int)? {
        let romanNumeral = #"(?=[mdclxvi]+)m{0,4}(?:cm|cd|d?c{0,3})(?:xc|xl|l?x{0,3})(?:ix|iv|v?i{0,3})"#
        let wordNumeral = #"zero|zéro|one|un|une|two|deux|three|trois|four|quatre|five|cinq|six|seven|sept|eight|huit|nine|neuf|ten|dix|eleven|onze|twelve|douze|thirteen|treize|fourteen|quatorze|fifteen|quinze|sixteen|seize|seventeen|dix-sept|dixsept|eighteen|dix-huit|dixhuit|nineteen|dix-neuf|dixneuf|twenty|vingt"#
        let numeral = #"(?:\d{1,4}|"# + romanNumeral + "|" + wordNumeral + ")"
        let pattern = #"(?i)(?:^|[\s._-])(?:part|pt)\.?[ ._-]*("# + numeral + #")(?=$|[^A-Za-z0-9])"#
        guard let match = firstMatch(pattern, in: filename),
              let value = parseNumeral(match.capture),
              (1..<100).contains(value) else { return nil }
        return (match.range, value)
    }

    private static func mimeType(for container: String) -> String {
        switch container.lowercased() {
        case "mkv", "mk3d", "mka": return "video/x-matroska"
        case "mp4", "m4v", "mp4v": return "video/mp4"
        case "mov", "qt": return "video/quicktime"
        case "avi": return "video/x-msvideo"
        case "webm": return "video/webm"
        case "mpeg", "mpg": return "video/mpeg"
        case "m2ts", "mts", "ts": return "video/mp2t"
        case "flv": return "video/x-flv"
        case "wmv": return "video/x-ms-wmv"
        case "asf": return "video/x-ms-asf"
        case "ogv", "ogg": return "video/ogg"
        case "vob": return "video/dvd"
        case "3gp", "3g2": return "video/3gpp"
        default: return "application/octet-stream"
        }
    }

    private static func removingTrailingReleaseGroup(_ group: String, from title: String) -> String {
        let escapedGroup = NSRegularExpression.escapedPattern(for: group)
        let pattern = #"(?i)[ ._-]+"# + escapedGroup + #"$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: title, range: NSRange(title.startIndex..., in: title)),
              let range = Range(match.range, in: title) else { return title }
        return String(title[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func reorderTitle(_ title: String) -> String {
        // GuessIt's default article list contains "the" and reorders only the
        // configured comma suffix forms: "Simpsons, The" -> "The Simpsons".
        for suffix in [", the", ",the"] where title.lowercased().hasSuffix(suffix) {
            let titlePart = String(title.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !titlePart.isEmpty else { continue }
            return "The \(titlePart)"
        }
        return title
    }

    private static func splitEpisodeSeriesTitle(_ title: String) -> (primary: String, alternative: String)? {
        // GuessIt's title-hole rule separates a spaced dash subtitle into the
        // main series title and alternative title ("Kaamelott - Livre V").
        guard let separator = title.range(of: " - ") else { return nil }
        let primary = String(title[..<separator.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        let alternative = String(title[separator.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !primary.isEmpty, !alternative.isEmpty else { return nil }
        return (primary, alternative)
    }

    private static func cleanedTitle(_ value: String) -> String {
        var title = value
        // GuessIt's part property participates in title-hole detection. Once a
        // valid part span is recognized, it is metadata and starts a new hole
        // instead of contributing to the movie title (e.g. "Leonard Part 6").
        if let part = findPart(in: title) {
            title = String(title[..<part.range.lowerBound])
        }
        // GuessIt identifies these as release properties and excludes them from
        // the title span. Stop at the earliest known technical marker.
        let releaseMarker = #"(?i)(?:^|[\s._\-\[({])(?:\d{3,4}(?:x|\*|×)\d{3,4}|480|576|720|1080|1440|2160)[pi]?\b|(?:^|[\s._\-\[({])(?:ncop|nced|creditless[ ._-]?(?:op|ed)|x26[45]|h[ ._-]?26[45]|hevc|av1|xvid|divx|hdtv|web[ ._-]?(?:dl|rip)|bluray|blu[ ._-]?ray|b[dr]rip|dvdrip|aac|ac3|dts(?:[ ._-]?hd)?|hdr10?|proper|repack|limited|remux|yts|rarbg)\b"#
        if let regex = try? NSRegularExpression(pattern: releaseMarker),
           let match = regex.firstMatch(in: title, range: NSRange(title.startIndex..., in: title)),
           let range = Range(match.range, in: title) {
            let prefix = String(title[..<range.lowerBound])
            title = String(title[..<(unmatchedGroupStart(in: prefix) ?? range.lowerBound)])
        }

        // Remove edition forms that GuessIt config recognizes as compound
        // markers. Standalone words such as "ultimate" are not enough: they
        // can be ordinary title text (for example, "Ultimate Beastmaster").
        let editionMarker = #"(?i)(?:edition[ ._-]+collector'?s?|criterion(?:[ ._-]+edition)?|collector'?s?|deluxe|festival|extended|theatrical|uncut|uncensored|unrated|restored|remastered|special|limited|imax|director'?s?[ ._-]+cut|alternative[ ._-]+cut|fan[ ._-]+edit(?:ion)?|ultimate[ ._-]+(?:edition|collector'?s?[ ._-]+edition|fan[ ._-]+(?:edit|collection)))(?=$|[^A-Za-z0-9])"#
        if let regex = try? NSRegularExpression(pattern: editionMarker),
           let match = regex.firstMatch(in: title, range: NSRange(title.startIndex..., in: title)),
           let range = Range(match.range, in: title) {
            title = String(title[..<range.lowerBound])
        }

        title = title
            .replacingOccurrences(of: #"[\[({][^\])}]*[\])}]"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"[._]+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
        return title
    }

    private static func unmatchedGroupStart(in value: String) -> String.Index? {
        var openings: [(Character, String.Index)] = []
        for index in value.indices {
            switch value[index] {
            case "[", "(", "{": openings.append((value[index], index))
            case "]": if openings.last?.0 == "[" { openings.removeLast() }
            case ")": if openings.last?.0 == "(" { openings.removeLast() }
            case "}": if openings.last?.0 == "{" { openings.removeLast() }
            default: break
            }
        }
        return openings.last?.1
    }
}

private extension String {
    func containsRegex(_ pattern: String) -> Bool {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              regex.firstMatch(in: self, range: NSRange(startIndex..., in: self)) != nil else { return false }
        return true
    }
}
