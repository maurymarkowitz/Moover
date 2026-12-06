import Foundation
import Testing
import MP42Foundation
@testable import Moover

@Suite("Local filename parser regressions", .serialized)
struct FilenameParserTests {
    private func candidates(path: String, parser: ParserFixture.Parser) -> [ParsedMediaMetadata] {
        let url = URL(fileURLWithPath: path)
        switch parser {
        case .rules:
            return RulesBasedFilenameParser.parseNew(path, originalFilename: url.lastPathComponent)
        case .regex:
            return SublerRegexParser.parse(from: url)
        case .ranked:
            let local = RulesBasedFilenameParser.parseNew(path, originalFilename: url.lastPathComponent)
                + SublerRegexParser.parse(from: url)
            return MetadataParser.rankCandidates(local, filename: url.deletingPathExtension().lastPathComponent)
        }
    }

    @Test("Identity and confidence", arguments: ParserFixture.cases)
    func identity(_ fixture: ParserFixture) throws {
        func verify() throws {
            let actual = try #require(candidates(path: fixture.path, parser: fixture.parser).first)
            let expected = fixture.expected
            #expect(actual.title == expected.title)
            #expect(actual.mediaType == expected.type)
            #expect(actual.year == expected.year)
            #expect(actual.season == expected.season)
            #expect(actual.episode == expected.episode)
            if let confidence = expected.confidence { #expect(actual.confidence == confidence) }
            #expect(actual.originalFilename == URL(fileURLWithPath: fixture.path).lastPathComponent)
        }
        if let reason = fixture.knownIssue {
            withKnownIssue(Comment(rawValue: reason)) { try verify() }
        } else {
            try verify()
        }
    }

    @Test("4K77 must remain uncertain", arguments: ParserFixture.ambiguousPaths)
    func ambiguousRestoration(_ path: String) {
        let results = candidates(path: path, parser: .ranked)
        withKnownIssue("Local parsers currently interpret 4K77 as a high-confidence TV episode; do not freeze that as an expected identification.") {
            #expect(!results.contains { $0.confidence == .high })
        }
    }

    @Test("Equal-confidence rules result precedes regex result")
    func rulesPrecedence() throws {
        let results = candidates(path: "/TV/Show.Name.1x03.mkv", parser: .ranked)
        let first = try #require(results.first)
        #expect(first.collector == .rulesBasedFilename)
        #expect(first.mediaType == .tv)
        #expect(results.contains { $0.collector == .sublerRegexParser })
    }
}

@Suite("Queue candidate display titles")
struct QueueCandidateDisplayTests {
    private func candidate(_ title: String, type: ParsedMediaMetadata.MediaType = .tv) -> ParsedMediaMetadata {
        ParsedMediaMetadata(originalFilename: "fixture.mkv", title: title, mediaType: type,
            year: nil, season: type == .tv ? 1 : nil, episode: type == .tv ? 10 : nil,
            confidence: .high, collector: .rulesBasedFilename)
    }

    @Test("Episode labels do not change lookup inputs or selected identity")
    func episodeTitlePresentation() throws {
        let item = QueueItem(fileURL: URL(fileURLWithPath: "/TV/fixture.mkv"),
                             destination: URL(fileURLWithPath: "/TV/fixture.mp4"))
        let original = candidate("Example Series")
        item.setParsedMetadataResults([original])
        #expect(item.metadataCandidateDisplayTitle(at: 0) == "Example Series")
        item.setFetchedEpisodeTitle("  Eleven.Thirteen  ", for: original)
        #expect(item.metadataCandidateDisplayTitle(at: 0) == "Example Series — Eleven.Thirteen")
        #expect(item.mediaName == "Example Series")
        #expect(item.selectedParsedMetadataResult == original)
        switch MetadataParser.bestSearchTerms(from: [original]) {
        case .tvShow(let series, let season, let episode, _):
            #expect(series == "Example Series")
            #expect(season == 1)
            #expect(episode == 10)
        default: Issue.record("A display-only episode title changed TV search terms")
        }
        item.updateSelectedMetadataIdentifiers(imdbID: "tt1234567", tmdbID: nil, tvdbID: nil)
        #expect(item.metadataCandidateDisplayTitle(at: 0) == "Example Series — Eleven.Thirteen")
        let selected = try #require(item.selectedParsedMetadataResult)
        item.clearFetchedEpisodeTitles(for: [selected])
        #expect(item.metadataCandidateDisplayTitle(at: 0) == "Example Series")
        item.setFetchedEpisodeTitle("Episode Ten", for: selected)
        item.beginMediaNameEditing()
        #expect(item.mediaName == "Example Series")
        item.finishMediaNameEditing(with: "Corrected Series")
        #expect(item.metadataCandidateDisplayTitle(at: 0) == "Corrected Series")
    }

    @Test("Labels remain candidate-specific and never decorate movies")
    func candidateSpecificLabels() {
        let item = QueueItem(fileURL: URL(fileURLWithPath: "/TV/fixture.mkv"),
                             destination: URL(fileURLWithPath: "/TV/fixture.mp4"))
        let first = candidate("First Series")
        let second = candidate("Second Series")
        let movie = candidate("A Movie", type: .movie)
        item.setParsedMetadataResults([first, second, movie])
        item.setFetchedEpisodeTitle("First Episode", for: first)
        item.setFetchedEpisodeTitle("Second Episode", for: second)
        item.setFetchedEpisodeTitle("Not an episode", for: movie)
        #expect(item.metadataCandidateDisplayTitle(at: 0) == "First Series — First Episode")
        #expect(item.metadataCandidateDisplayTitle(at: 1) == "Second Series — Second Episode")
        #expect(item.metadataCandidateDisplayTitle(at: 2) == "A Movie")
        item.selectParsedMetadataResult(at: 1)
        #expect(item.mediaName == "Second Series")
        #expect(item.selectedParsedMetadataResult?.title == "Second Series")
    }
}

@Suite("Queue episode enrichment")
struct QueueEpisodeEnrichmentTests {
    @Test("Missing coordinates are filled without replacing existing values",
          arguments: [nil, 0, 3] as [Int?])
    func fillMissingSeason(existingSeason: Int?) throws {
        let item = QueueItem(fileURL: URL(fileURLWithPath: "/TV/part2.mkv"),
                             destination: URL(fileURLWithPath: "/TV/part2.mp4"))
        let candidate = ParsedMediaMetadata(originalFilename: "part2.mkv", title: "Example Series",
            mediaType: .tv, year: 1981, season: existingSeason, episode: 2,
            confidence: .high, collector: .rulesBasedFilename)
        item.setParsedMetadataResults([candidate])
        item.fillMissingEpisodeCoordinates(season: 1, episode: 9, for: candidate)
        #expect(item.seasonNumber == (existingSeason ?? 1))
        #expect(item.episodeNumber == 2)
        let selected = try #require(item.selectedParsedMetadataResult)
        #expect(selected.season == item.seasonNumber)
        #expect(selected.episode == 2)
        switch MetadataParser.bestSearchTerms(from: [selected]) {
        case .tvShow(_, let season, let episode, _):
            #expect(season == item.seasonNumber)
            #expect(episode == 2)
        default: Issue.record("Enriched TV candidate lost its lookup identity")
        }
    }

    @Test("Missing source coordinates stay missing and stale candidates are ignored")
    func noInventedOrStaleCoordinates() {
        let item = QueueItem(fileURL: URL(fileURLWithPath: "/TV/fixture.mkv"),
                             destination: URL(fileURLWithPath: "/TV/fixture.mp4"))
        let first = ParsedMediaMetadata(originalFilename: "fixture.mkv", title: "First Series",
            mediaType: .tv, year: nil, season: nil, episode: nil,
            confidence: .high, collector: .rulesBasedFilename)
        var second = first
        second.season = 4
        item.setParsedMetadataResults([first, second])
        item.fillMissingEpisodeCoordinates(season: nil, episode: nil, for: first)
        #expect(item.seasonNumber == nil)
        #expect(item.episodeNumber == nil)
        item.selectParsedMetadataResult(at: 1)
        item.fillMissingEpisodeCoordinates(season: 1, episode: 2, for: first)
        #expect(item.seasonNumber == 4)
        #expect(item.episodeNumber == nil)
        item.fillMissingEpisodeCoordinates(season: 1, episode: 2, for: second)
        #expect(item.seasonNumber == 4)
        #expect(item.episodeNumber == 2)
    }
}

@Suite("Local subtitle discovery")
struct LocalSubtitleDiscoveryTests {
    @Test("Recursive discovery filters formats and VobSub pairs and ignores symlinks")
    func recursiveDiscovery() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let nested = root.appendingPathComponent("Subtitles/VobSub")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        let files = ["Episode2.en.srt", "Subtitles/Episode2.fr.ass",
                     "Subtitles/VobSub/Episode2.idx", "Subtitles/VobSub/Episode2.sub",
                     "Subtitles/Episode2.xml", "Subtitles/Episode1.en.srt",
                     "Subtitles/Episode2.orphan.idx", ".Episode2.srt"]
        for name in files { try Data().write(to: root.appendingPathComponent(name)) }
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("Episode2.link.srt"),
                                                  withDestinationURL: root.appendingPathComponent("Episode2.en.srt"))
        let matches = QueueSubtitlesAction.externalSubtitleURLs(for: root.appendingPathComponent("Episode2.mp4"))
        #expect(Set(matches.map(\.lastPathComponent)) == ["Episode2.en.srt", "Episode2.fr.ass", "Episode2.idx", "Episode1.en.srt"])
    }
}

@Suite("Subtitle coverage and presentation")
struct SubtitleCoverageTests {
    private func track(_ format: UInt32, _ language: String) -> MP42SubtitleTrack {
        let track = MP42SubtitleTrack()
        // MP42 exposes format as read-only publicly; its importers set this internal field.
        track.setValue(NSNumber(value: format), forKey: "format")
        track.language = language
        return track
    }

    private func item(_ languages: [String], tracks: [MP42SubtitleTrack]) -> QueueItem {
        let item = QueueItem(fileURL: URL(fileURLWithPath: "/TV/test.mkv"),
                             destination: URL(fileURLWithPath: "/TV/test.mp4"))
        item.configureSubtitleSavePolicy(SubtitleSavePolicy(mainLanguage: languages.first ?? "en",
            languages: languages, removeAll: false, removeUnselected: false))
        item.recordSubtitleSources(tracks)
        item.finishFileReadinessIndicatorCheck()
        return item
    }

    @Test("Text conversion is blue and describes the language and target format")
    func textConversion() {
        let item = item(["en"], tracks: [track(kMP42SubtitleCodecType_SSA, "en")])
        #expect(item.subtitleFormatReadiness == .unchanged)
        #expect(item.missingSubtitleLanguages.isEmpty)
        #expect(item.subtitleFormatTooltip.contains("ASS/SSA subtitles already exist in English and will be converted to tx3g."))
    }

    @Test("Bitmap-only coverage is green and retains VobSub alongside OCR")
    func bitmapConversion() {
        let source = track(kMP42SubtitleCodecType_VobSub, "en")
        let item = item(["en"], tracks: [source])
        #expect(item.subtitleFormatReadiness == .ready)
        #expect(item.missingSubtitleLanguages.isEmpty)
        #expect(item.subtitleTooltip.contains("will be copied as-is"))
        let file = MP42File()
        SubtitleFormatPolicy.addSourceTracks([source], to: file)
        #expect(file.tracks.count == 2)
        #expect(source.conversionSettings == nil)
        #expect(file.tracks.filter { $0.conversionSettings != nil }.count == 1)
    }

    @Test("VobSub already in an MP4 gains an OCR copy without duplicating its original")
    func existingBitmap() {
        let source = track(kMP42SubtitleCodecType_VobSub, "en")
        let file = MP42File()
        file.addTrack(source)
        SubtitleFormatPolicy.addSourceTracks([source], to: file, sourcesAlreadyAdded: true)
        #expect(file.tracks.count == 2)
        #expect(file.tracks.filter { $0 === source }.count == 1)
        #expect(source.conversionSettings == nil)
    }

    @Test("Existing text prevents unnecessary VobSub OCR")
    func textAndBitmap() {
        let text = track(kMP42SubtitleCodecType_3GText, "en")
        let bitmap = track(kMP42SubtitleCodecType_VobSub, "en")
        let item = item(["en"], tracks: [text, bitmap])
        #expect(item.subtitleFormatReadiness == .unchanged)
        #expect(!item.subtitleFormatTooltip.contains("used to create"))
        let file = MP42File()
        SubtitleFormatPolicy.addSourceTracks([bitmap, text], to: file)
        #expect(file.tracks.count == 2)
        #expect(bitmap.conversionSettings == nil)
    }

    @Test("Missing languages and online additions are reported individually")
    func partialCoverage() {
        let item = item(["en", "fr"], tracks: [track(kMP42SubtitleCodecType_SSA, "en")])
        #expect(item.missingSubtitleLanguages == ["fr"])
        item.addPendingSubtitle(PendingQueueSubtitle(id: UUID(), data: Data(), format: "srt", language: "fr", title: "French"))
        #expect(item.missingSubtitleLanguages.isEmpty)
        #expect(item.subtitleFormatTooltip.contains("French subtitles were missing but were found online and will be added."))
    }

    @Test("Removal policies exclude embedded coverage but retain newly imported local tracks")
    func removalCoverage() {
        let sources = [SubtitleSourceSummary(format: kMP42SubtitleCodecType_3GText, language: "en")]
        let policy = SubtitleSavePolicy(mainLanguage: "en", languages: ["en"], removeAll: true, removeUnselected: false)
        #expect(SubtitleSourceSummary.missingLanguages(selected: ["en"], sources: sources, policy: policy, added: []) == ["en"])
        let local = SubtitleSourceSummary(format: kMP42SubtitleCodecType_3GText, language: "en", isLocal: true)
        #expect(SubtitleSourceSummary.missingLanguages(selected: ["en"], sources: [local], policy: policy, added: []).isEmpty)
    }

    @Test("Regional coverage accepts a generic selection without conflating specific variants")
    func regionalCoverage() {
        #expect(SubtitleSourceSummary.matches("eng", "en"))
        #expect(SubtitleSourceSummary.matches("pt-BR", "pt"))
        #expect(!SubtitleSourceSummary.matches("pt-PT", "pt-BR"))
    }

    @Test("PGS help does not promise unsupported MP4 preservation")
    func pgsLimitation() {
        let item = item(["en"], tracks: [track(kMP42SubtitleCodecType_PGS, "en")])
        #expect(item.subtitleFormatReadiness == .ready)
        #expect(item.subtitleTooltip.contains("Original PGS tracks cannot be copied as-is into MP4."))
    }
}

@Suite("Local subtitle working-file retention")
struct LocalSubtitleRetentionTests {
    @Test("Remove all clears embedded tracks without removing new local subtitles or importing them twice")
    func localRetention() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let srt = root.appendingPathComponent("Example.Series.Episode2.fr.srt")
        try Data("1\n00:00:01,000 --> 00:00:02,000\nBonjour\n\n".utf8).write(to: srt)
        let item = QueueItem(fileURL: root.appendingPathComponent("Example.Series.Episode2.mkv"),
                             destination: root.appendingPathComponent("Example.Series.Episode2.mp4"))
        let file = MP42File()
        let original = MP42SubtitleTrack()
        original.language = "fr"
        file.addTrack(original)
        item.mp4File = file
        item.recordSubtitleSources([original])
        let policy = SubtitleSavePolicy(mainLanguage: "fr", languages: ["fr"], removeAll: true, removeUnselected: false)
        item.configureSubtitleSavePolicy(policy)
        try file.applyQueueSubtitles([], policy: policy)
        let action = QueueSubtitlesAction()
        #expect(action.runAction(item))
        try file.applyQueueSubtitles([], policy: policy)
        #expect(file.tracks.count == 1)
        #expect(file.tracks.first !== original)
        #expect(item.missingSubtitleLanguages.isEmpty)
        #expect(action.runAction(item))
        #expect(file.tracks.count == 1)
        let archive = try NSKeyedArchiver.archivedData(withRootObject: item, requiringSecureCoding: true)
        let decoded = try NSKeyedUnarchiver.unarchivedObject(ofClass: QueueItem.self, from: archive)
        let restored = try #require(decoded)
        #expect(action.runAction(restored))
        #expect(restored.mp4File?.tracks.count == 1)
    }
}

@Suite("Local subtitle identity matching")
struct LocalSubtitleMatchingTests {
    struct MatchCase: Sendable {
        let video: String
        let subtitle: String
        let matches: Bool
    }

    static let cases: [MatchCase] = [
        .init(video: "01 The Hitchhikers Guide To The Galaxy - Part 1 Of 6 Mini-Series 1981 1080p [H264-mp4].mp4",
              subtitle: "The Hitchhikers Guide To The Galaxy - Mini-Series 1981 Episode 1 English.srt", matches: true),
        .init(video: "01 The Hitchhikers Guide To The Galaxy - Part 1 Of 6 Mini-Series 1981 1080p [H264-mp4].mp4",
              subtitle: "The Hitchhikers Guide To The Galaxy - Mini-Series 1981 Episode 2 English.srt", matches: false),
        .init(video: "White Christmas.mp4", subtitle: "White.Christmas.BluRay.1080p.x264.5.1.Judas.srt", matches: true),
        .init(video: "White Christmas.mp4", subtitle: "Black.Christmas.BluRay.1080p.srt", matches: false),
        .init(video: "White Christmas.mp4", subtitle: "White.Christmas.S01E01.en.srt", matches: false),
        .init(video: "Show.Name.S01E02.mkv", subtitle: "Show.Name.S02E02.en.srt", matches: false),
        .init(video: "Show.Name.S01E02.mkv", subtitle: "Show.Name.S01E20.en.srt", matches: false),
        .init(video: "Show.Name.S01E02.mkv", subtitle: "Show.Name.en.srt", matches: false),
        .init(video: "Show.Name.S01E02.mkv", subtitle: "Show.Name.1x02.en.ass", matches: true),
        .init(video: "Show_Name_S01E02.mkv", subtitle: "Show.Name.1x02.en.ass", matches: true),
        .init(video: "White Christmas.mp4", subtitle: "White.Christmas.Dutch.srt", matches: true),
        .init(video: "Dune.2021.mp4", subtitle: "Dune.1984.en.srt", matches: false),
        .init(video: "Amélie.2001.mp4", subtitle: "Amelie.2001.fr.srt", matches: true),
        .init(video: "Leonard.Part.6.1987.mp4", subtitle: "Leonard.Part.6.1987.en.srt", matches: true),
        .init(video: "Leonard.Part.6.1987.mp4", subtitle: "Leonard.1987.en.srt", matches: false)
    ]

    @Test("Title, release, year, and episode identity", arguments: cases)
    func identity(_ fixture: MatchCase) {
        let video = URL(fileURLWithPath: "/Media/" + fixture.video)
        let subtitle = URL(fileURLWithPath: "/Media/Unrelated Folder/Another Folder/" + fixture.subtitle)
        #expect((LocalSubtitleMatching.score(video: video, subtitle: subtitle) != nil) == fixture.matches)
    }

    @Test("Embedded episode metadata can identify an episode with a misspelled filename")
    func embeddedIdentity() {
        let video = URL(fileURLWithPath: "/Media/01 The Hitchhikers Guide To The Galaxy - Eposode 1.1 1981.mp4")
        let subtitle = URL(fileURLWithPath: "/Media/Unknown/Subs/The Hitchhikers Guide To The Galaxy - Mini-Series 1981 Episode 1 English.srt")
        #expect(LocalSubtitleMatching.score(video: video, subtitle: subtitle,
            title: "The Hitchhiker's Guide to the Galaxy", season: 1, episode: 1) != nil)
    }

    @Test("Competing remakes remain unselected when the video year is unknown")
    func ambiguousRemakes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let cues = Data("1\n00:00:01,000 --> 00:00:02,000\nHello\n\n".utf8)
        let subtitles = [root.appendingPathComponent("Dune.1984.en.srt"), root.appendingPathComponent("Dune.2021.en.srt")]
        for url in subtitles { try cues.write(to: url) }
        let video = root.appendingPathComponent("Dune.mp4")
        #expect(LocalSubtitleMatching.isAmbiguous(video: video, subtitles: subtitles))
        #expect(!LocalSubtitleMatching.isAmbiguous(video: video, subtitles: subtitles, year: 2021))
        let item = QueueItem(fileURL: video, destination: root.appendingPathComponent("out.mp4"))
        let file = MP42File()
        item.mp4File = file
        item.configureSubtitleSavePolicy(.init(mainLanguage: "en", languages: ["en"], removeAll: false, removeUnselected: false))
        #expect(!QueueSubtitlesAction().runAction(item))
        #expect(file.tracks.isEmpty)
        #expect(item.missingSubtitleLanguages == ["en"])
    }

    @Test("Select one best text track per language")
    func localFormatSelection() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let nested = root.appendingPathComponent("Unrelated Folder/Nested")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        let cues = Data("1\n00:00:01,000 --> 00:00:02,000\nHello\n\n".utf8)
        try cues.write(to: nested.appendingPathComponent("White.Christmas.BluRay.1080p.x264.5.1.Judas.en.srt"))
        try cues.write(to: nested.appendingPathComponent("White.Christmas.1080p.en.srt"))
        try cues.write(to: nested.appendingPathComponent("Black.Christmas.en.srt"))
        let ass = """
        [Script Info]
        ScriptType: v4.00+
        [V4+ Styles]
        Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
        Style: Default,Arial,20,&H00FFFFFF,&H000000FF,&H00000000,&H00000000,0,0,0,0,100,100,0,0,1,2,0,2,10,10,10,1
        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        Dialogue: 0,0:00:01.00,0:00:02.00,Default,,0,0,0,,Hello
        """
        let assURL = nested.appendingPathComponent("White.Christmas.1080p.en.ass")
        try Data(ass.utf8).write(to: assURL)
        _ = try MP42FileImporter(url: assURL)
        let item = QueueItem(fileURL: root.appendingPathComponent("White Christmas.mp4"),
                             destination: root.appendingPathComponent("out.mp4"))
        let file = MP42File()
        item.mp4File = file
        item.configureSubtitleSavePolicy(.init(mainLanguage: "en", languages: ["en"], removeAll: false, removeUnselected: false))
        #expect(QueueSubtitlesAction().runAction(item))
        #expect(file.tracks.count == 1)
        #expect(file.tracks.first?.name == "English subtitles")
        #expect(file.tracks.first?.url?.lastPathComponent.hasPrefix("White.") == true)
        #expect(file.tracks.first?.url?.pathExtension == "srt")
    }
}

@Suite("Restored subtitle additions")
struct RestoredSubtitleAdditionTests {
    @Test("Queued downloads keep the plus state after provider results are reset")
    func restoredDownload() throws {
        let item = QueueItem(fileURL: URL(fileURLWithPath: "/TV/fixture.mkv"),
                             destination: URL(fileURLWithPath: "/TV/fixture.mp4"))
        item.configureSubtitleSavePolicy(.init(mainLanguage: "en", languages: ["en"], removeAll: false, removeUnselected: false))
        item.addPendingSubtitle(PendingQueueSubtitle(id: UUID(), data: Data(), format: "srt", language: "en", title: "English"))
        let data = try NSKeyedArchiver.archivedData(withRootObject: item, requiringSecureCoding: true)
        let decoded = try NSKeyedUnarchiver.unarchivedObject(ofClass: QueueItem.self, from: data)
        let restored = try #require(decoded)
        restored.finishFileReadinessIndicatorCheck()
        restored.subtitleLookup.reset()
        restored.subtitleLookup.skip(.disabled, message: "Downloaded subtitles cover the selected languages.")
        #expect(restored.subtitleLookup.hasCurrentSelection(restored.pendingSubtitles))
        #expect(restored.subtitleFormatTooltip.contains("English subtitles were missing but were found online and will be added."))
        #expect(!restored.subtitleFormatTooltip.contains("No retained"))
        #expect(restored.subtitleLookupStatusTooltip.isEmpty)
        restored.setPendingSubtitle(nil)
        #expect(!restored.subtitleLookup.hasCurrentSelection(restored.pendingSubtitles))
    }

    @Test("No-lookup message applies to retained coverage without downloads")
    func retainedCoverage() {
        let item = QueueItem(fileURL: URL(fileURLWithPath: "/TV/fixture.mkv"),
                             destination: URL(fileURLWithPath: "/TV/fixture.mp4"))
        let track = MP42SubtitleTrack()
        track.language = "en"
        item.recordSubtitleSources([track])
        item.configureSubtitleSavePolicy(.init(mainLanguage: "en", languages: ["en"], removeAll: false, removeUnselected: false))
        item.subtitleLookup.skip(.disabled, message: "Already covered")
        #expect(item.subtitleLookupStatusTooltip == "All selected subtitle languages are available; no online lookup is needed.")
        #expect(!item.subtitleLookup.hasCurrentSelection(item.pendingSubtitles))
    }
}

@Suite("Mixed subtitle status wording")
struct MixedSubtitleStatusTests {
    @Test("Text plus online additions uses blue and puts bitmap notes immediately before edit help",
          arguments: ["en", "fr"])
    func mixedCoverage(_ addedLanguage: String) {
        let item = QueueItem(fileURL: URL(fileURLWithPath: "/TV/fixture.mkv"),
                             destination: URL(fileURLWithPath: "/TV/fixture.mp4"))
        let text = MP42SubtitleTrack()
        text.setValue(NSNumber(value: kMP42SubtitleCodecType_3GText), forKey: "format")
        text.language = "en"
        let bitmap = MP42SubtitleTrack()
        bitmap.setValue(NSNumber(value: kMP42SubtitleCodecType_VobSub), forKey: "format")
        bitmap.language = "en"
        item.recordSubtitleSources([bitmap, text])
        item.finishFileReadinessIndicatorCheck()
        item.configureSubtitleSavePolicy(.init(mainLanguage: "en", languages: Array(Set(["en", addedLanguage])), removeAll: false, removeUnselected: false))
        item.addPendingSubtitle(.init(id: UUID(), data: Data(), format: "srt", language: addedLanguage, title: "Downloaded"))
        #expect(item.hasRetainedTextSubtitles)
        #expect(item.subtitleLookup.hasCurrentSelection(item.pendingSubtitles) == (addedLanguage != "en"))
        let tooltip = item.subtitleTooltip
        #expect(tooltip.hasPrefix("tx3g subtitles already exist in English."))
        #expect(!tooltip.contains("English subtitles were missing"))
        if addedLanguage == "en" {
            #expect(item.pendingSubtitles.isEmpty)
            #expect(!tooltip.contains("found online"))
            #expect(!tooltip.contains("Additional English"))
        } else {
            #expect(tooltip.contains("French subtitles were missing but were found online and will be added."))
        }
        #expect(tooltip.hasSuffix("Existing VobSub tracks in English will be copied as-is. Double click to edit."))
    }

    @Test("Text scheduled for removal does not give online additions the blue state")
    func removedText() {
        let item = QueueItem(fileURL: URL(fileURLWithPath: "/TV/fixture.mkv"),
                             destination: URL(fileURLWithPath: "/TV/fixture.mp4"))
        let text = MP42SubtitleTrack()
        text.setValue(NSNumber(value: kMP42SubtitleCodecType_3GText), forKey: "format")
        text.language = "en"
        item.recordSubtitleSources([text])
        item.finishFileReadinessIndicatorCheck()
        item.configureSubtitleSavePolicy(.init(mainLanguage: "en", languages: ["en"], removeAll: true, removeUnselected: false))
        item.addPendingSubtitle(.init(id: UUID(), data: Data(), format: "srt", language: "en", title: "Downloaded"))
        #expect(!item.hasRetainedTextSubtitles)
        #expect(item.subtitleFormatTooltip.contains("English subtitles were missing but were found online and will be added."))
        #expect(!item.subtitleFormatTooltip.contains("Additional English"))
    }
}

@Suite("Retained subtitles take precedence over downloads")
struct RedundantSubtitleDownloadTests {
    @Test("An earlier queued English download is removed from both selections and working tracks")
    func discardEarlierDownload() throws {
        let item = QueueItem(fileURL: URL(fileURLWithPath: "/TV/fixture.mkv"),
                             destination: URL(fileURLWithPath: "/TV/fixture.mp4"))
        let policy = SubtitleSavePolicy(mainLanguage: "en", languages: ["en", "fr"], removeAll: false, removeUnselected: false)
        item.configureSubtitleSavePolicy(policy)
        let cues = Data("1\n00:00:01,000 --> 00:00:02,000\nHello\n\n".utf8)
        // Simulate old/restored selections made before embedded coverage was discovered.
        item.addPendingSubtitle(.init(id: UUID(), data: cues, format: "srt", language: "en", title: "English download"))
        item.addPendingSubtitle(.init(id: UUID(), data: cues, format: "srt", language: "fr", title: "French download"))
        let file = MP42File()
        let original = MP42SubtitleTrack()
        original.setValue(NSNumber(value: kMP42SubtitleCodecType_3GText), forKey: "format")
        original.language = "en"
        file.addTrack(original)
        item.mp4File = file
        try file.applyQueueSubtitles(item.pendingSubtitles, policy: policy)
        #expect(file.tracks.count == 3)
        item.recordSubtitleSources([original])
        item.finishFileReadinessIndicatorCheck()
        try item.prepareLocalSubtitles()
        #expect(item.pendingSubtitles.map(\.language) == ["fr"])
        #expect(file.tracks.count == 2)
        #expect(file.tracks.contains { $0 === original })
        #expect(file.tracks.filter { $0.language == "en" }.count == 1)
        #expect(item.hasRetainedTextSubtitles)
        #expect(item.subtitleLookup.hasCurrentSelection(item.pendingSubtitles))
        #expect(!item.subtitleTooltip.contains("English subtitles were missing"))
        #expect(!item.subtitleTooltip.contains("Additional English"))
        #expect(item.subtitleTooltip.contains("French subtitles were missing but were found online and will be added."))
    }
}

@Suite("Subtitle editor restored selections")
struct SubtitleEditorRestorationTests {
    private func settings(_ extra: [String] = []) -> QueueSubtitleSettings {
        QueueSubtitleSettings(enabled: true, provider: .openSubtitles, language: "en",
            openSubtitlesKey: "", wyzieKey: "", additionalLanguages: extra)
    }

    @Test("Downloaded English remains checked and available without provider results",
          arguments: [nil, "OpenSubtitles:opensubtitles:123"] as [String?])
    func restoredEnglish(_ selectionID: String?) throws {
        let pending = PendingQueueSubtitle(id: UUID(), data: Data(), format: "srt", language: "en",
            title: "Example.Release", selectionID: selectionID)
        let settings = settings()
        var model = SubtitleEditorModel(results: [], fileName: "Example.mkv", settings: settings,
            existingLanguages: [], pending: [pending], policy: settings.savePolicy)
        let rowIndex = try #require(model.rows.firstIndex { $0.code == "en" })
        let row = model.rows[rowIndex]
        #expect(row.checked)
        #expect(row.downloaded)
        #expect(row.result != nil)
        #expect(!row.exists)
        #expect(model.releases.count == 1)
        let selected = try #require(model.selectedResults.first)
        #expect(SubtitleEditorModel.matches(pending, result: selected))
        #expect(selected.downloadURL == nil)
        model.setChecked(false, row: rowIndex)
        #expect(model.selectedResults.isEmpty)
    }

    @Test("Downloads from different releases are all retained by the popup")
    func multipleReleases() {
        let english = PendingQueueSubtitle(id: UUID(), data: Data(), format: "srt", language: "en", title: "Release A", selectionID: "Wyzie:en-id")
        let french = PendingQueueSubtitle(id: UUID(), data: Data(), format: "srt", language: "fr", title: "Release B", selectionID: "Wyzie:fr-id")
        let settings = settings(["fr"])
        let model = SubtitleEditorModel(results: [], fileName: "Example.mkv", settings: settings,
            existingLanguages: [], pending: [english, french], policy: settings.savePolicy)
        #expect(model.rows.filter(\.checked).count == 2)
        #expect(model.rows.filter(\.downloaded).count == 2)
        #expect(model.selectedResults.contains { SubtitleEditorModel.matches(english, result: $0) })
        #expect(model.selectedResults.contains { SubtitleEditorModel.matches(french, result: $0) })
    }

    @Test("Available live results are reused instead of duplicated")
    func liveResult() {
        let result = SubtitlesResult(id: "123", downloadURL: nil, language: "en", format: "srt", source: "OpenSubtitles", release: "Release A")
        let pending = PendingQueueSubtitle(id: UUID(), data: Data(), format: "srt", language: "en", title: "Release A", selectionID: "OpenSubtitles:123")
        let settings = settings(["fr"])
        let model = SubtitleEditorModel(results: [result], fileName: "Example.mkv", settings: settings,
            existingLanguages: [], pending: [pending], policy: settings.savePolicy)
        #expect(model.releases.count == 1)
        #expect(model.rows.first { $0.code == "en" }?.downloaded == true)
        #expect(model.rows.first { $0.code == "fr" }?.result == nil)
        #expect(model.rows.first { $0.code == "fr" }?.checked == false)
    }
}

@Suite("Subtitle cancellation and refresh")
struct SubtitleCancellationRefreshTests {
    private let cues = Data("1\n00:00:01,000 --> 00:00:02,000\nHello\n\n".utf8)

    @Test("Reset and Stop reject late provider results and cancel the old work ticket")
    func staleProviderResults() {
        let lookup = QueueSubtitleLookup()
        let oldCancellation = lookup.cancellation
        let oldGeneration = lookup.begin()
        lookup.reset()
        #expect(oldCancellation.isCancelled)
        let result = SubtitlesResult(id: "old", downloadURL: nil, language: "en", format: "srt")
        lookup.finish([("Old provider", .results([result]))], generation: oldGeneration)
        #expect(lookup.results.isEmpty)
        #expect(lookup.status == .waiting)
        let current = lookup.begin()
        let currentCancellation = lookup.cancellation
        lookup.cancel()
        lookup.finish([("Old provider", .results([result]))], generation: current)
        #expect(lookup.status == .cancelled)
        #expect(currentCancellation.isCancelled)
        #expect(lookup.results.isEmpty)
        lookup.reset()
        #expect(!lookup.cancellation.isCancelled)
    }

    @Test("A cancelled download exits before resolving a provider URL")
    func cancelledDownload() async {
        let result = SubtitlesResult(id: "test", downloadURL: nil, language: "en", format: "srt")
        let cancelled = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            do {
                _ = try await PendingQueueSubtitle.downloadCandidates(result: result, openSubtitlesKey: "")
                return false
            } catch is CancellationError {
                return true
            } catch {
                return false
            }
        }.value
        #expect(cancelled)
    }

    @Test("Local refresh adds newly selected languages without duplicating retained tracks")
    func localLanguageRefresh() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let movie = root.appendingPathComponent("Example.S01E02.mkv")
        try Data().write(to: movie)
        for language in ["en", "fr"] {
            try cues.write(to: root.appendingPathComponent("Example.S01E02.\(language).srt"))
        }
        let item = QueueItem(fileURL: movie, destination: root.appendingPathComponent("out.mp4"))
        let file = MP42File()
        item.mp4File = file
        item.addAction(QueueSubtitlesAction())
        let english = SubtitleSavePolicy(mainLanguage: "en", languages: ["en"], removeAll: false, removeUnselected: false)
        item.configureSubtitleSavePolicy(english)
        try item.prepareLocalSubtitles()
        let originalEnglish = try #require(file.tracks.first)
        #expect(file.tracks.count == 1)
        let bilingual = SubtitleSavePolicy(mainLanguage: "en", languages: ["en", "fr"], removeAll: false, removeUnselected: false)
        try item.refreshSubtitleSettings(bilingual, cancellation: SubtitleWorkCancellation())
        #expect(file.tracks.count == 2)
        #expect(Set(file.tracks.map(\.language)) == ["en", "fr"])
        #expect(file.tracks.contains { $0 === originalEnglish })
        try item.refreshSubtitleSettings(bilingual, cancellation: SubtitleWorkCancellation())
        #expect(file.tracks.count == 2)
        try item.refreshSubtitleSettings(english, cancellation: SubtitleWorkCancellation())
        #expect(file.tracks.count == 1)
        #expect(file.tracks.first === originalEnglish)
        #expect(item.sourceSubtitles.filter(\.isLocal).map(\.language) == ["en"])
        let cancelled = SubtitleWorkCancellation()
        cancelled.cancel()
        #expect(!QueueSubtitlesAction().runAction(item, cancellation: cancelled))
        #expect(throws: CancellationError.self) {
            try item.refreshSubtitleSettings(bilingual, cancellation: cancelled)
        }
        #expect(file.tracks.count == 1)
        #expect(item.subtitleSavePolicy == english)
    }

    @Test("Refresh preserves valid downloads and removes only deselected languages")
    func downloadedLanguageRefresh() throws {
        let item = QueueItem(fileURL: URL(fileURLWithPath: "/TV/fixture.mkv"), destination: URL(fileURLWithPath: "/TV/out.mp4"))
        let file = MP42File()
        item.mp4File = file
        let bilingual = SubtitleSavePolicy(mainLanguage: "en", languages: ["en", "fr"], removeAll: false, removeUnselected: false)
        item.configureSubtitleSavePolicy(bilingual)
        let english = PendingQueueSubtitle(id: UUID(), data: cues, format: "srt", language: "en", title: "English")
        let french = PendingQueueSubtitle(id: UUID(), data: cues, format: "srt", language: "fr", title: "French")
        item.addPendingSubtitle(english)
        item.addPendingSubtitle(french)
        try file.applyQueueSubtitles(item.pendingSubtitles, policy: bilingual)
        try item.refreshSubtitleSettings(bilingual, cancellation: SubtitleWorkCancellation())
        #expect(Set(item.pendingSubtitles.map(\.id)) == [english.id, french.id])
        #expect(file.tracks.count == 2)
        let englishOnly = SubtitleSavePolicy(mainLanguage: "en", languages: ["en"], removeAll: false, removeUnselected: false)
        try item.refreshSubtitleSettings(englishOnly, cancellation: SubtitleWorkCancellation())
        #expect(item.pendingSubtitles.map(\.id) == [english.id])
        #expect(file.tracks.count == 1)
        #expect(file.tracks.first?.language == "en")
    }

    @Test("Import rollback keeps prior selections without resurrecting a changed identity")
    func rollbackImport() throws {
        let item = QueueItem(fileURL: URL(fileURLWithPath: "/TV/fixture.mkv"), destination: URL(fileURLWithPath: "/TV/out.mp4"))
        let file = MP42File()
        item.mp4File = file
        let policy = SubtitleSavePolicy(mainLanguage: "en", languages: ["en", "fr"], removeAll: false, removeUnselected: false)
        item.configureSubtitleSavePolicy(policy)
        let english = PendingQueueSubtitle(id: UUID(), data: cues, format: "srt", language: "en", title: "English")
        let french = PendingQueueSubtitle(id: UUID(), data: cues, format: "srt", language: "fr", title: "French")
        item.addPendingSubtitle(english)
        try file.applyQueueSubtitles(item.pendingSubtitles, policy: policy)
        item.addPendingSubtitle(french)
        try file.applyQueueSubtitles(item.pendingSubtitles, policy: policy)
        try item.rollbackSubtitleImport(french.id, previous: [english])
        #expect(item.pendingSubtitles.map(\.id) == [english.id])
        #expect(file.tracks.count == 1)
        item.addPendingSubtitle(french)
        try file.applyQueueSubtitles(item.pendingSubtitles, policy: policy)
        item.setPendingSubtitle(nil) // A different media identity was chosen during the import.
        try item.rollbackSubtitleImport(french.id, previous: [english])
        #expect(item.pendingSubtitles.isEmpty)
        #expect(file.tracks.isEmpty)
    }
}

private final class BlockingSubtitleURLProtocol: URLProtocol, @unchecked Sendable {
    static let started = DispatchSemaphore(value: 0)

    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host == "subtitle-cancellation.test"
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { Self.started.signal() }
    override func stopLoading() {}
}

@Suite("Subtitle HTTP cancellation", .serialized)
struct SubtitleHTTPCancellationTests {
    @Test("Cancelling an in-flight provider request releases its synchronous waiter")
    func cancelInFlightRequest() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [BlockingSubtitleURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let token = SubtitleWorkCancellation()
        let url = try #require(URL(string: "https://subtitle-cancellation.test/search"))
        let request = Task.detached {
            SubtitleServiceHTTP.get(url, cancellation: token, session: session)
        }
        let started = await Task.detached {
            BlockingSubtitleURLProtocol.started.wait(timeout: .now() + 5) == .success
        }.value
        #expect(started)
        token.cancel()
        switch await request.value {
        case .failure: break
        case .success: Issue.record("Cancelled provider request unexpectedly succeeded")
        }
    }
}
