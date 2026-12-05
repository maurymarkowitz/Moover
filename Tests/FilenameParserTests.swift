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
    @Test("Nested subtitles include VobSub pairs and exclude unrelated files and symlinks")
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
        #expect(Set(matches.map(\.lastPathComponent)) == ["Episode2.en.srt", "Episode2.fr.ass", "Episode2.idx"])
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
        #expect(item.subtitleFormatTooltip.contains("will be copied as-is"))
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
        #expect(item.subtitleFormatTooltip.contains("Original PGS tracks cannot be copied as-is into MP4."))
    }
}

@Suite("Local subtitle working-file retention")
struct LocalSubtitleRetentionTests {
    @Test("Remove all clears embedded tracks without removing new local subtitles or importing them twice")
    func localRetention() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let srt = root.appendingPathComponent("Episode2.fr.srt")
        try Data("1\n00:00:01,000 --> 00:00:02,000\nBonjour\n\n".utf8).write(to: srt)
        let item = QueueItem(fileURL: root.appendingPathComponent("Episode2.mkv"),
                             destination: root.appendingPathComponent("Episode2.mp4"))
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
