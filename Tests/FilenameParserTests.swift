import Foundation
import AppKit
import AVFoundation
import Testing
import MP42Foundation
import CMP42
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

    @Test("4K77 must remain uncertain so Apple Intelligence can inspect it", arguments: ParserFixture.ambiguousPaths)
    func ambiguousRestoration(_ path: String) {
        let results = candidates(path: path, parser: .ranked)
        #expect(!results.contains { $0.confidence == .high })
        #expect(!results.contains { $0.mediaType == .tv && $0.episode == 77 })
    }

    @Test("AI confidence is limited when documents identify different sibling releases")
    @available(macOS 26.0, *)
    func siblingDocumentsDoNotEstablishTargetIdentity() {
        let siblings = ["4k77.mkv", "4k80.mkv", "4k83.mkv"]
        let documents = ["Star.Wars.4K77.nfo", "Return.of.the.Jedi.4K83.nfo"]
        let output = AppleIntelligenceParser.CandidateOutput(title: "Star Wars", mediaType: "movie", year: nil, season: nil, episode: nil, confidence: "high")
        let ambiguous = AppleIntelligenceParser.makeIdentification(candidates: [output], mediaFilename: "4k80.mkv",
            siblingFilenames: siblings, documentFilenames: documents, documentSummary: nil)
        #expect(ambiguous.candidates.first?.confidence == "medium")
        let matched = AppleIntelligenceParser.makeIdentification(candidates: [output], mediaFilename: "4k77.mkv",
            siblingFilenames: siblings, documentFilenames: documents, documentSummary: nil)
        #expect(matched.candidates.first?.confidence == "high")
        let noDocuments = AppleIntelligenceParser.makeIdentification(candidates: [output], mediaFilename: "4k80.mkv",
            siblingFilenames: siblings, documentFilenames: [], documentSummary: nil)
        #expect(noDocuments.candidates.first?.confidence == "high")
        #expect(!AppleIntelligenceParser.hasOnlySiblingDocumentEvidence(target: "Dune.2021.mkv", siblings: ["Dune.2021.mkv", "Other.2022.mkv"], documents: ["Other.2022.nfo"]))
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

    @Test("Complete embedded TV metadata wins and keeps lookup coordinates")
    func completeEmbeddedMetadataPriority() throws {
        let item = QueueItem(fileURL: URL(fileURLWithPath: "/TV/fixture.mkv"),
                             destination: URL(fileURLWithPath: "/TV/fixture.mp4"))
        let filenameCandidate = candidate("Filename Series")
        let embeddedCandidate = ParsedMediaMetadata(originalFilename: "fixture.mkv", title: "Embedded Series",
            mediaType: .tv, year: 2001, season: 4, episode: 7,
            confidence: .high, collector: .embeddedFile)
        item.setEmbeddedEpisodeTitle("Embedded Episode")
        item.setParsedMetadataResults([filenameCandidate, embeddedCandidate])

        #expect(item.selectedParsedMetadataResult == embeddedCandidate)
        #expect(item.mediaName == "Embedded Series")
        #expect(item.seasonNumber == 4)
        #expect(item.episodeNumber == 7)
        #expect(item.metadataCandidateDisplayTitle(at: 1) == "Embedded Series — Embedded Episode")
        switch MetadataParser.bestSearchTerms(from: [try #require(item.selectedParsedMetadataResult)]) {
        case .tvShow(let series, let season, let episode, _):
            #expect(series == "Embedded Series")
            #expect(season == 4)
            #expect(episode == 7)
        default: Issue.record("Embedded TV lookup coordinates were not preserved")
        }
    }

    @Test("Incomplete embedded movie metadata does not replace a complete filename identity")
    func incompleteEmbeddedMetadataDoesNotTakePriority() throws {
        let item = QueueItem(fileURL: URL(fileURLWithPath: "/Movies/fixture.mkv"),
                             destination: URL(fileURLWithPath: "/Movies/fixture.mp4"))
        let filenameCandidate = ParsedMediaMetadata(originalFilename: "fixture.mkv", title: "Filename Movie",
            mediaType: .movie, year: 2020, season: nil, episode: nil,
            confidence: .high, collector: .rulesBasedFilename)
        let incompleteEmbedded = ParsedMediaMetadata(originalFilename: "fixture.mkv", title: "Embedded Movie",
            mediaType: .movie, year: nil, season: nil, episode: nil,
            confidence: .high, collector: .embeddedFile)
        item.setParsedMetadataResults([filenameCandidate, incompleteEmbedded])
        #expect(item.selectedParsedMetadataResult == filenameCandidate)
        #expect(item.mediaName == "Filename Movie")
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
        #expect(item.subtitleFormatTooltip.contains("English subtitles are already in the file."))
        #expect(item.subtitleFormatTooltip.contains("Existing text subtitles will be converted to tx3g."))
    }

    @Test("Bitmap-only coverage is green and retains VobSub alongside OCR")
    func bitmapConversion() throws {
        let source = track(kMP42SubtitleCodecType_VobSub, "en")
        let item = item(["en"], tracks: [source])
        #expect(item.subtitleFormatReadiness == .ready)
        #expect(item.missingSubtitleLanguages.isEmpty)
        #expect(item.subtitleTooltip.contains("will be copied as-is"))
        let file = MP42File()
        SubtitleFormatPolicy.addSourceTracks([source], to: file)
        try file.applyQueueSubtitles([], policy: item.subtitleSavePolicy)
        #expect(file.tracks.count == 2)
        #expect(source.conversionSettings == nil)
        #expect(file.tracks.filter { $0.conversionSettings != nil }.count == 1)
    }

    @Test("VobSub already in an MP4 gains an OCR copy without duplicating its original")
    func existingBitmap() throws {
        let source = track(kMP42SubtitleCodecType_VobSub, "en")
        let file = MP42File()
        file.addTrack(source)
        SubtitleFormatPolicy.addSourceTracks([source], to: file, sourcesAlreadyAdded: true)
        try file.applyQueueSubtitles([], policy: .init(mainLanguage: "en", languages: ["en"], removeAll: false, removeUnselected: false))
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
        item.addPendingSubtitle(PendingQueueSubtitle(id: UUID(), data: Data(), format: "srt", language: "fr", title: "French", providerName: "OpenSubtitles"))
        #expect(item.missingSubtitleLanguages.isEmpty)
        #expect(item.subtitleFormatTooltip.contains("French was found online and will be added."))
    }

    @Test("Local and online subtitles contribute to selected language coverage")
    func additionSources() {
        let item = item(["en", "fr", "es"], tracks: [track(kMP42SubtitleCodecType_3GText, "en")])
        item.recordSubtitleSources([track(kMP42SubtitleCodecType_Text, "fr")], append: true)
        #expect(item.missingSubtitleLanguages == ["es"])
        #expect(item.subtitleFormatTooltip.contains("Subtitles for some of your selected languages are already in the file."))
        item.addPendingSubtitle(.init(id: UUID(), data: Data(), format: "srt", language: "es", title: "Spanish", providerName: "Wyzie"))
        #expect(item.missingSubtitleLanguages.isEmpty)
        #expect(item.subtitleFormatTooltip.contains("Spanish was found online and will be added."))
    }

    @Test("Removal policies exclude unselected languages and retain selected local tracks")
    func removalCoverage() {
        let sources = [SubtitleSourceSummary(format: kMP42SubtitleCodecType_3GText, language: "en")]
        let policy = SubtitleSavePolicy(mainLanguage: "fr", languages: ["fr"], removeAll: false, removeUnselected: true)
        #expect(SubtitleSourceSummary.missingLanguages(selected: ["en"], sources: sources, policy: policy, added: []) == ["en"])
        let local = SubtitleSourceSummary(format: kMP42SubtitleCodecType_3GText, language: "fr", isLocal: true)
        #expect(SubtitleSourceSummary.missingLanguages(selected: ["fr"], sources: [local], policy: policy, added: []).isEmpty)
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
    @Test("Unselected embedded subtitles are removed while a selected local subtitle is imported once")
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
        original.language = "en"
        file.addTrack(original)
        item.mp4File = file
        item.recordSubtitleSources([original])
        let policy = SubtitleSavePolicy(mainLanguage: "fr", languages: ["fr"], removeAll: false, removeUnselected: true)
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

    @Test("An exact adjacent sidecar matches an episode identified by metadata")
    func adjacentSidecarForEmbeddedEpisode() {
        let video = URL(fileURLWithPath: "/Media/queue test.mp4")
        let adjacent = URL(fileURLWithPath: "/Media/queue test.fr.srt")
        let elsewhere = URL(fileURLWithPath: "/Media/other/queue test.fr.srt")
        #expect(LocalSubtitleMatching.score(video: video, subtitle: adjacent,
            title: "The Hitchhiker's Guide to the Galaxy", season: 1, episode: 1) != nil)
        #expect(LocalSubtitleMatching.score(video: video, subtitle: elsewhere,
            title: "The Hitchhiker's Guide to the Galaxy", season: 1, episode: 1) == nil)
        let conflicting = URL(fileURLWithPath: "/Media/queue test S01E02.fr.srt")
        #expect(LocalSubtitleMatching.score(video: video, subtitle: conflicting,
            title: "The Hitchhiker's Guide to the Galaxy", season: 1, episode: 1) == nil)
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
        #expect(restored.subtitleFormatTooltip.contains("English subtitles were found online and will be added."))
        #expect(!restored.subtitleFormatTooltip.contains("No retained"))
        #expect(restored.subtitleLookupStatusTooltip.isEmpty)
        restored.setPendingSubtitle(nil)
        #expect(!restored.subtitleLookup.hasCurrentSelection(restored.pendingSubtitles))
    }

    @Test("Retained coverage does not add a redundant no-lookup message")
    func retainedCoverage() {
        let item = QueueItem(fileURL: URL(fileURLWithPath: "/TV/fixture.mkv"),
                             destination: URL(fileURLWithPath: "/TV/fixture.mp4"))
        let track = MP42SubtitleTrack()
        track.language = "en"
        item.recordSubtitleSources([track])
        item.configureSubtitleSavePolicy(.init(mainLanguage: "en", languages: ["en"], removeAll: false, removeUnselected: false))
        item.subtitleLookup.skip(.disabled, message: "Already covered")
        #expect(item.subtitleLookupStatusTooltip.isEmpty)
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
        #expect(tooltip.hasPrefix("English subtitles are already in the file"))
        #expect(!tooltip.contains("English subtitles were missing"))
        if addedLanguage == "en" {
            #expect(item.pendingSubtitles.isEmpty)
            #expect(!tooltip.contains("found online"))
            #expect(!tooltip.contains("Additional English"))
        } else {
            #expect(tooltip.contains("French was found online and will be added."))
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
        var policy = SubtitleSavePolicy(mainLanguage: "en", languages: ["en"], removeAll: false, removeUnselected: false)
        policy.keepOverrides["en"] = false
        item.configureSubtitleSavePolicy(policy)
        item.addPendingSubtitle(.init(id: UUID(), data: Data(), format: "srt", language: "en", title: "Downloaded"))
        #expect(!item.hasRetainedTextSubtitles)
        #expect(item.subtitleFormatTooltip.contains("English subtitles were found online and will be added."))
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
        #expect(item.subtitleTooltip.contains("French was found online and will be added."))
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

@Suite("Generic freeform metadata", .serialized)
struct FreeformMetadataTests {
    private func sample() -> [MP42FreeformItem] {
        [
            MP42FreeformItem(namespace: "com.moover", name: "EDITION", values: [MP42FreeformValue(string: "Édition 日本語\0tail")]),
            MP42FreeformItem(namespace: "com.moover", name: "EDITION", values: [MP42FreeformValue(string: "Other"), MP42FreeformValue(data: Data([0, 255, 17]), typeCode: 255, typeSetIdentifier: 7, locale: 0x12345678)]),
            MP42FreeformItem(namespace: "org.example", name: "EDITION", values: [MP42FreeformValue(string: "Independent")]),
            MP42FreeformItem(namespace: "org.example", name: "EMPTY", values: [])
        ]
    }

    private func verify(_ metadata: MP42Metadata, expected: [MP42FreeformItem]) {
        let fields = metadata.freeformItems.filter { !($0.namespaceName == "com.moover" && ["QT_MOOV_META", "QT_UDTA_META", "QT_UDTA_ITEMS"].contains($0.name ?? "")) }
        #expect(fields.count == expected.count)
        for (actual, wanted) in zip(fields, expected) {
            #expect(actual.namespaceName == wanted.namespaceName)
            #expect(actual.name == wanted.name)
            #expect(actual.values.count == wanted.values.count)
            for (value, reference) in zip(actual.values, wanted.values) {
                #expect(value.data == reference.data)
                #expect(value.typeCode == reference.typeCode)
                #expect(value.typeSetIdentifier == reference.typeSetIdentifier)
                #expect(value.locale == reference.locale)
            }
        }
    }

    @Test("Repeated keys, namespaces, binary values and Unicode survive copy and secure archive")
    func codingAndCopy() throws {
        let metadata = MP42Metadata()
        let expected = sample()
        metadata.freeformItems = expected
        #expect(expected[0].values[0].stringValue == "Édition 日本語\0tail")
        #expect(expected[1].values[1].stringValue == nil)
        verify(try #require(metadata.copy() as? MP42Metadata), expected: expected)
        let data = try NSKeyedArchiver.archivedData(withRootObject: metadata, requiringSecureCoding: true)
        verify(try #require(try NSKeyedUnarchiver.unarchivedObject(ofClass: MP42Metadata.self, from: data)), expected: expected)
        let typed = MP42FreeformValue(data: Data([1, 2]), typeCode: 0x123456, typeSetIdentifier: 9, locale: 0x12345678)
        let typedData = try NSKeyedArchiver.archivedData(withRootObject: typed, requiringSecureCoding: true)
        let restored = try #require(try NSKeyedUnarchiver.unarchivedObject(ofClass: MP42FreeformValue.self, from: typedData))
        #expect(restored.typeCode == typed.typeCode && restored.typeSetIdentifier == 9 && restored.locale == typed.locale)
    }

    @Test("Namespace/name replacement, merge and undo preserve repeated incoming values")
    func mergeAndUndo() throws {
        let metadata = MP42Metadata()
        metadata.freeformItems = sample()
        let undo = UndoManager()
        undo.groupsByEvent = false
        metadata.undo = undo
        undo.beginUndoGrouping()
        metadata.setFreeformValues([MP42FreeformValue(string: "Changed")], forNamespace: "com.moover", name: "EDITION")
        undo.endUndoGrouping()
        #expect(metadata.freeformItems(forNamespace: "com.moover", name: "EDITION").count == 1)
        undo.undo()
        verify(metadata, expected: sample())
        let incoming = MP42Metadata()
        incoming.freeformItems = sample()
        let destination = MP42Metadata()
        destination.setFreeformValues([MP42FreeformValue(string: "Keep")], forNamespace: "com.moover", name: "EDITION")
        destination.merge(incoming, overwrite: false)
        #expect(destination.freeformItems(forNamespace: "com.moover", name: "EDITION").first?.values.first?.stringValue == "Keep")
        destination.merge(incoming, overwrite: true)
        #expect(destination.freeformItems(forNamespace: "com.moover", name: "EDITION").count == 2)
    }

    @Test("Text conveniences distinguish empty text from removal and clear metadata includes freeforms")
    func textAndClear() throws {
        let file = MP42File()
        file.metadata.setFreeformString("", name: "EMPTY")
        #expect(file.metadata.freeformStrings(name: "EMPTY") == [""])
        file.metadata.setFreeformString(nil, name: "EMPTY")
        #expect(file.metadata.freeformStrings(name: "EMPTY").isEmpty)
        file.metadata.freeformItems = sample()
        let queueItem = QueueItem(fileURL: URL(fileURLWithPath: "/fixture.mp4"), destination: URL(fileURLWithPath: "/out.mp4"))
        queueItem.mp4File = file
        #expect(QueueClearExistingMetadataAction().runAction(queueItem))
        #expect(file.metadata.freeformItems.isEmpty)
    }

    @Test("Queue archives retain freeform metadata and binary standard-item values")
    func queueArchive() throws {
        let item = QueueItem(fileURL: URL(fileURLWithPath: "/fixture.mp4"), destination: URL(fileURLWithPath: "/out.mp4"))
        let file = MP42File()
        file.metadata.freeformItems = sample()
        file.metadata.addItem(MP42MetadataItem(identifier: "Binary", value: Data([0, 255]) as NSData,
                                              dataType: .data, extendedLanguageTag: nil))
        item.mp4File = file
        let data = try NSKeyedArchiver.archivedData(withRootObject: item, requiringSecureCoding: true)
        let restored = try #require(try NSKeyedUnarchiver.unarchivedObject(ofClass: QueueItem.self, from: data))
        let metadata = try #require(restored.mp4File?.metadata)
        verify(metadata, expected: sample())
        #expect(metadata.metadataItemsFiltered(byIdentifier: "Binary").first?.value as? Data == Data([0, 255]))
    }

    @Test("Unknown movie-credit members survive remux but can be explicitly cleared")
    func unknownMovieCredits() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("credits.mp4")
        let output = root.appendingPathComponent("credits-remux.mp4")
        let file = MP42File()
        let subtitle = PendingQueueSubtitle(id: UUID(), data: Data("1\n00:00:01,000 --> 00:00:02,000\nHello\n\n".utf8), format: "srt", language: "en", title: "English")
        let resource = try subtitle.makeImportResource()
        defer { withExtendedLifetime(resource) {} }
        SubtitleFormatPolicy.addSourceTracks(resource.tracks, to: file)
        file.metadata.addItem(MP42MetadataItem(identifier: MP42MetadataKeyCast, value: ["Actor"] as NSArray,
                                              dataType: .stringArray, extendedLanguageTag: nil))
        try file.write(to: source, options: [:])
        // Change only the equal-length plist key, leaving the atom framing intact.
        var bytes = try Data(contentsOf: source)
        let key = Data("<key>cast</key>".utf8)
        let unknown = Data("<key>xxxx</key>".utf8)
        let range = try #require(bytes.range(of: key))
        bytes.replaceSubrange(range, with: unknown)
        try bytes.write(to: source)
        let importer = try MP42FileImporter(url: source)
        let remux = MP42File()
        remux.metadata.merge(importer.metadata, overwrite: true)
        SubtitleFormatPolicy.addSourceTracks(importer.tracks.compactMap { $0 as? MP42SubtitleTrack }, to: remux)
        try remux.write(to: output, options: [:])
        #expect(try Data(contentsOf: output).range(of: unknown) != nil)
        let reopened = try MP42File(url: output)
        reopened.metadata.removeAllFreeformMetadata()
        _ = try ProtectedMediaSave.save(reopened, to: output, options: [:], confirmOverwrite: { true })
        #expect(try Data(contentsOf: output).range(of: unknown) == nil)
    }

    @Test("A failed freeform write leaves existing output intact")
    func failedWrite() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("protected.mp4")
        let original = MP42File()
        original.metadata.freeformItems = sample()
        try original.write(to: url, options: [:])
        let before = try Data(contentsOf: url)
        let invalid = MP42File()
        invalid.metadata.freeformItems = [MP42FreeformItem(namespace: "com.moover", name: "BAD", values: [
            MP42FreeformValue(data: Data([0]), typeCode: 0x1000000, typeSetIdentifier: 0, locale: 0)
        ])]
        #expect(throws: (any Error).self) {
            _ = try ProtectedMediaSave.save(invalid, to: url, options: [:], confirmOverwrite: { true })
        }
        #expect(try Data(contentsOf: url) == before)
    }

    @Test("Freeforms round-trip through MP4 save, import, removal and protected save")
    func fileRoundTrip() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("source.mp4")
        let destination = root.appendingPathComponent("remux.mp4")
        let file = MP42File()
        file.metadata.freeformItems = sample()
        try file.write(to: source, options: [:])
        let read = try MP42File(url: source)
        verify(read.metadata, expected: sample())
        let importer = try MP42FileImporter(url: source)
        verify(importer.metadata, expected: sample())
        let remux = MP42File()
        remux.metadata.merge(importer.metadata, overwrite: true)
        try remux.write(to: destination, options: [:])
        verify(try MP42File(url: destination).metadata, expected: sample())
        read.metadata.setFreeformValues([], forNamespace: "com.moover", name: "EDITION")
        let archived = try NSKeyedArchiver.archivedData(withRootObject: read.metadata, requiringSecureCoding: true)
        let restored = try #require(try NSKeyedUnarchiver.unarchivedObject(ofClass: MP42Metadata.self, from: archived))
        read.metadata.merge(restored, overwrite: true)
        let saved = try ProtectedMediaSave.save(read, to: source, options: [:], confirmOverwrite: { true })
        #expect(saved.metadata.freeformItems(forNamespace: "com.moover", name: "EDITION").isEmpty)
        #expect(saved.metadata.freeformItems(forNamespace: "org.example", name: "EDITION").count == 1)
    }
}

@Suite("Official QuickTime source and format", .serialized)
struct QuickTimeSourceMetadataTests {
    private struct Atom {
        let type: Data
        let range: Range<Int>
        let payload: Data
    }

    private func integer(_ bytes: Data.SubSequence) -> UInt64 {
        bytes.reduce(0) { ($0 << 8) | UInt64($1) }
    }

    private func atoms(_ data: Data) throws -> [Atom] {
        var offset = 0
        var result: [Atom] = []
        while offset < data.count {
            try #require(data.count - offset >= 8)
            var size = Int(integer(data[offset..<offset + 4]))
            var header = 8
            if size == 1 {
                try #require(data.count - offset >= 16)
                size = Int(integer(data[offset + 8..<offset + 16]))
                header = 16
            } else if size == 0 { size = data.count - offset }
            try #require(size >= header && size <= data.count - offset)
            result.append(Atom(type: Data(data[offset + 4..<offset + 8]), range: offset..<offset + size,
                               payload: Data(data[offset + header..<offset + size])))
            offset += size
        }
        return result
    }

    private func box(_ type: Data, _ payload: Data) -> Data {
        var length = UInt32(payload.count + 8).bigEndian
        var result = withUnsafeBytes(of: &length) { Data($0) }
        result.append(type)
        result.append(payload)
        return result
    }

    private func record(_ text: String, language: UInt16) -> Data {
        let bytes = Data(text.utf8)
        var size = UInt16(bytes.count + 4).bigEndian
        var code = language.bigEndian
        var result = withUnsafeBytes(of: &size) { Data($0) }
        result.append(withUnsafeBytes(of: &code) { Data($0) })
        result.append(bytes)
        return result
    }

    private func set(_ metadata: MP42Metadata, _ key: String, _ value: String, language: String = "en") {
        metadata.addItem(MP42MetadataItem(identifier: key, value: value as NSString, dataType: .string, extendedLanguageTag: language))
    }

    private func samples(_ url: URL) throws -> [Data] {
        let handle = try #require(MP4Read(url.path))
        defer { MP4Close(handle, 0) }
        var samples: [Data] = []
        for trackIndex in 0..<MP4GetNumberOfTracks(handle, nil, 0) {
            let track = MP4FindTrackId(handle, UInt16(trackIndex), nil, 0)
            let count = MP4GetTrackNumberOfSamples(handle, track)
            guard count > 0 else { continue }
            for index in 1...count {
                var bytes: UnsafeMutablePointer<UInt8>?
                var size: UInt32 = 0
                try #require(MP4ReadSample(handle, track, index, &bytes, &size, nil, nil, nil, nil))
                defer { MP4Free(bytes) }
                let pointer = try #require(bytes)
                samples.append(Data(bytes: pointer, count: Int(size)))
            }
        }
        return samples
    }

    private func fieldAtoms(_ url: URL) throws -> [Atom] {
        let top = try atoms(Data(contentsOf: url))
        #expect(top.filter { $0.type == Data("moov".utf8) }.count == 1)
        let moov = try #require(top.first { $0.type == Data("moov".utf8) })
        return try atoms(moov.payload).filter { $0.type == Data("udta".utf8) }.flatMap { try atoms($0.payload) }
    }

    @Test("Source and format use direct udta atoms and survive import, archive and protected saving")
    func roundTrip() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("source.mp4")
        let output = root.appendingPathComponent("output.mp4")
        let file = MP42File()
        let resource = try PendingQueueSubtitle(id: UUID(), data: Data("1\n00:00:01,000 --> 00:00:02,000\nHello\n\n".utf8), format: "srt", language: "en", title: "English").makeImportResource()
        defer { withExtendedLifetime(resource) {} }
        SubtitleFormatPolicy.addSourceTracks(resource.tracks, to: file)
        set(file.metadata, MP42MetadataKeyOriginalSource, "Blu-ray 日本語\0source")
        set(file.metadata, MP42MetadataKeyOriginalFormat, "35 mm")
        file.metadata.setFreeformString("Unrelated", name: "KEEP")
        try file.write(to: url, options: [:])
        let fields = try fieldAtoms(url)
        let source = try #require(fields.first { $0.type == Data([0xA9, 0x73, 0x72, 0x63]) })
        #expect(source.payload == record("Blu-ray 日本語\0source", language: 0x15C7)) // packed eng
        #expect(fields.contains { $0.type == Data([0xA9, 0x66, 0x6D, 0x74]) })
        let read = try MP42File(url: url)
        #expect(read.metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyOriginalSource).first?.stringValue == "Blu-ray 日本語\0source")
        #expect(read.metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyOriginalFormat).first?.stringValue == "35 mm")
        let importer = try MP42FileImporter(url: url)
        #expect(importer.metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyOriginalSource).first?.extendedLanguageTag == "en")
        let remux = MP42File()
        SubtitleFormatPolicy.addSourceTracks(importer.tracks.compactMap { $0 as? MP42SubtitleTrack }, to: remux)
        remux.metadata.merge(importer.metadata, overwrite: true)
        let archived = try NSKeyedArchiver.archivedData(withRootObject: remux, requiringSecureCoding: true)
        let restored = try #require(try NSKeyedUnarchiver.unarchivedObject(ofClass: MP42File.self, from: archived))
        try restored.write(to: output, options: [:])
        let written = try MP42File(url: output)
        #expect(written.metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyOriginalSource).first?.stringValue == "Blu-ray 日本語\0source")
        #expect(written.metadata.freeformStrings(name: "KEEP") == ["Unrelated"])
        let beforeMedia = try samples(output)
        set(written.metadata, MP42MetadataKeyOriginalSource, "DVD")
        let saved = try ProtectedMediaSave.save(written, to: output, options: [:], confirmOverwrite: { true })
        #expect(saved.metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyOriginalSource).first?.stringValue == "DVD")
        #expect(saved.tracks.count == 1)
        #expect(try samples(output) == beforeMedia)
        let queueItem = QueueItem(fileURL: output, destination: output)
        queueItem.mp4File = saved
        #expect(QueueClearExistingMetadataAction().runAction(queueItem))
        let cleared = try ProtectedMediaSave.save(saved, to: output, options: [:], confirmOverwrite: { true })
        #expect(cleared.metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyOriginalSource).isEmpty)
        #expect(cleared.metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyOriginalFormat).isEmpty)
        #expect(try !fieldAtoms(output).contains { $0.type.first == 0xA9 })
    }

    @Test("Localized records and unrelated udta survive edits to the displayed language")
    func localizedRecords() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        let file = MP42File()
        let resource = try PendingQueueSubtitle(id: UUID(), data: Data("1\n00:00:01,000 --> 00:00:02,000\nHello\n\n".utf8), format: "srt", language: "en", title: "English").makeImportResource()
        defer { withExtendedLifetime(resource) {} }
        SubtitleFormatPolicy.addSourceTracks(resource.tracks, to: file)
        set(file.metadata, MP42MetadataKeyOriginalSource, "Blu-ray")
        try file.write(to: url, options: [:])
        var bytes = try Data(contentsOf: url)
        let moov = try #require(try atoms(bytes).first { $0.type == Data("moov".utf8) })
        try #require(moov.range.upperBound == bytes.count)
        let originalPayload = record("Blu-ray", language: 0x15C7) + record("Disque", language: 0x1A41) // fra
        let sourceType = Data([0xA9, 0x73, 0x72, 0x63])
        var children = Data()
        for child in try atoms(moov.payload) {
            if child.type == Data("udta".utf8) {
                var userData = Data()
                for field in try atoms(child.payload) where field.type != sourceType {
                    userData.append(box(field.type, field.payload))
                }
                userData.append(box(sourceType, originalPayload))
                userData.append(box(Data("test".utf8), Data([0, 255, 17])))
                children.append(box(child.type, userData))
            } else { children.append(box(child.type, child.payload)) }
        }
        bytes.replaceSubrange(moov.range, with: box(Data("moov".utf8), children))
        try bytes.write(to: url)
        let read = try MP42File(url: url)
        set(read.metadata, MP42MetadataKeyOriginalSource, "DVD")
        _ = try ProtectedMediaSave.save(read, to: url, options: [:], confirmOverwrite: { true })
        let fields = try fieldAtoms(url)
        #expect(fields.first { $0.type == sourceType }?.payload == record("DVD", language: 0x15C7) + record("Disque", language: 0x1A41))
        #expect(fields.first { $0.type == Data("test".utf8) }?.payload == Data([0, 255, 17]))
        let afterEdit = try MP42File(url: URL(fileURLWithPath: url.path))
        let undo = UndoManager()
        undo.groupsByEvent = false
        afterEdit.metadata.undo = undo
        undo.beginUndoGrouping()
        afterEdit.metadata.removeAllQuickTimeSourceMetadata()
        undo.endUndoGrouping()
        undo.undo()
        _ = try ProtectedMediaSave.save(afterEdit, to: url, options: [:], confirmOverwrite: { true })
        #expect(try fieldAtoms(url).first { $0.type == sourceType }?.payload == record("DVD", language: 0x15C7) + record("Disque", language: 0x1A41))
    }

    @Test("Oversized international text fails without replacing output")
    func oversizedText() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        let file = MP42File()
        set(file.metadata, MP42MetadataKeyOriginalSource, "DVD")
        try file.write(to: url, options: [:])
        let before = try Data(contentsOf: url)
        let read = try MP42File(url: url)
        set(read.metadata, MP42MetadataKeyOriginalSource, String(repeating: "x", count: 65532))
        #expect(throws: (any Error).self) {
            _ = try ProtectedMediaSave.save(read, to: url, options: [:], confirmOverwrite: { true })
        }
        #expect(try Data(contentsOf: url) == before)
    }
}

@Suite("Moover release metadata", .serialized)
struct ReleaseMetadataTests {
    private func candidate(filename: String = "Movie.2000.mp4") -> ParsedMediaMetadata {
        var candidate = ParsedMediaMetadata(originalFilename: filename, title: "Movie", mediaType: .movie,
                                             year: 2000, season: nil, episode: nil, confidence: .high,
                                             collector: .rulesBasedFilename)
        candidate.source = ["Blu-ray", "Ultra HD Blu-ray"]
        candidate.container = ["MKV"]
        candidate.edition = ["Extended", "Director's Cut", "Extended"]
        candidate.releaseGroup = "GROUP"
        candidate.streamingService = "Netflix"
        candidate.version = 2
        candidate.properCount = 3
        candidate.other = ["Proper", "Repack", "Remux", "Hardcoded Subtitles"]
        return candidate
    }

    @Test("Release details use the agreed keys and retain filename provenance")
    func fields() throws {
        let metadata = MP42Metadata()
        MooverReleaseMetadata.apply(to: metadata, sourceURL: URL(fileURLWithPath: "/input/Movie.2000.mp4"), candidate: candidate())
        #expect(metadata.freeformStrings(name: "ORIGINAL_FILENAME") == ["Movie.2000.mp4"])
        #expect(metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyOriginalSource).first?.stringValue == "Ultra HD Blu-ray")
        #expect(metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyOriginalFormat).isEmpty)
        #expect(metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyEncodedBy).isEmpty)
        #expect(metadata.freeformStrings(name: "EDITION") == ["Extended", "Director's Cut"])
        #expect(metadata.freeformStrings(name: "RELEASE_GROUP") == ["GROUP"])
        #expect(metadata.freeformStrings(name: "PROVIDER") == ["Netflix"])
        #expect(metadata.freeformStrings(name: "RELEASE_REVISION") == ["v2", "PROPER3", "REPACK"])
        #expect(metadata.freeformStrings(name: "REMUX") == ["true"])
        #expect(metadata.freeformStrings(name: "HARDCODED_SUBTITLES") == ["true"])
        #expect(metadata.freeformStrings(name: "RELEASE_STATUS").isEmpty)
        let json = try #require(metadata.freeformStrings(name: "RELEASE_PROVENANCE").first?.data(using: .utf8))
        let provenance = try JSONDecoder().decode([String: String].self, from: json)
        #expect(provenance["ORIGINAL_FILENAME"] == "sourceFile")
        #expect(provenance["REMUX"] == "filenameParser:rulesBasedFilename")
    }

    @Test("Existing embedded or manual values beat filename hints, including empty and binary values")
    func existingValues() {
        let metadata = MP42Metadata()
        metadata.setFreeformString("Original.release.mkv", name: "ORIGINAL_FILENAME")
        metadata.setFreeformString("", name: "EDITION")
        metadata.setFreeformString("false", name: "REMUX")
        let binary = MP42FreeformValue(data: Data([0, 255]), typeCode: 0, typeSetIdentifier: 0, locale: 0)
        metadata.setFreeformValues([binary], forNamespace: "com.moover", name: "PROVIDER")
        metadata.addItem(MP42MetadataItem(identifier: MP42MetadataKeyOriginalSource, value: "DVD" as NSString, dataType: .string, extendedLanguageTag: "en"))
        MooverReleaseMetadata.apply(to: metadata, sourceURL: URL(fileURLWithPath: "/renamed/Movie.2000.mp4"), candidate: candidate())
        #expect(metadata.freeformStrings(name: "ORIGINAL_FILENAME") == ["Original.release.mkv"])
        #expect(metadata.freeformStrings(name: "EDITION") == [""])
        #expect(metadata.freeformStrings(name: "REMUX") == ["false"])
        #expect(metadata.freeformItems(forNamespace: "com.moover", name: "PROVIDER").first?.values.first?.data == binary.data)
        #expect(metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyOriginalSource).first?.stringValue == "DVD")
        #expect(metadata.freeformStrings(name: "SOURCE").isEmpty)
    }

    @Test("Ambiguous sources remain hints; absent flags and mismatched candidates remain unknown")
    func missingAndAmbiguous() {
        let metadata = MP42Metadata()
        var parsed = candidate()
        parsed.source = ["DVD", "Web"]
        parsed.other = []
        parsed.version = nil
        parsed.properCount = nil
        MooverReleaseMetadata.apply(to: metadata, sourceURL: URL(fileURLWithPath: "/Movie.2000.mp4"), candidate: parsed)
        #expect(metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyOriginalSource).isEmpty)
        #expect(metadata.freeformStrings(name: "SOURCE") == ["DVD", "Web"])
        #expect(metadata.freeformStrings(name: "REMUX").isEmpty)
        #expect(metadata.freeformStrings(name: "HARDCODED_SUBTITLES").isEmpty)
        #expect(metadata.freeformStrings(name: "RELEASE_REVISION").isEmpty)
        let otherFile = MP42Metadata()
        MooverReleaseMetadata.apply(to: otherFile, sourceURL: URL(fileURLWithPath: "/Other.mp4"), candidate: parsed)
        #expect(otherFile.freeformStrings(name: "ORIGINAL_FILENAME") == ["Other.mp4"])
        #expect(otherFile.freeformStrings(name: "EDITION").isEmpty)
        let legacy = MP42Metadata()
        legacy.setFreeformString("opaque legacy data", name: "RELEASE_PROVENANCE")
        MooverReleaseMetadata.apply(to: legacy, sourceURL: URL(fileURLWithPath: "/Movie.2000.mp4"), candidate: candidate())
        #expect(legacy.freeformStrings(name: "RELEASE_PROVENANCE") == ["opaque legacy data"])
        #expect(legacy.freeformStrings(name: "EDITION").isEmpty)
        let spaced = MP42Metadata()
        MooverReleaseMetadata.apply(to: spaced, sourceURL: URL(fileURLWithPath: "/ Movie.mp4 "), candidate: parsed)
        #expect(spaced.freeformStrings(name: "ORIGINAL_FILENAME") == [" Movie.mp4 "])
        let renamed = MP42Metadata()
        renamed.setFreeformString("Movie.2000.BluRay.Remux.mp4", name: "ORIGINAL_FILENAME")
        MooverReleaseMetadata.apply(to: renamed, sourceURL: URL(fileURLWithPath: "/Renamed title.mp4"))
        #expect(renamed.freeformStrings(name: "REMUX") == ["true"])
        #expect(renamed.freeformStrings(name: "ORIGINAL_FILENAME") == ["Movie.2000.BluRay.Remux.mp4"])
    }

    @Test("Queue preparation seeds before editing, persists through save, and does not undo manual removals after restoration")
    func queueLifecycle() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("Movie.2000.BluRay.Extended.v2.REMUX.1080p.x264-GROUP.mp4")
        let output = root.appendingPathComponent("renamed.mp4")
        let file = MP42File()
        let resource = try PendingQueueSubtitle(id: UUID(), data: Data("1\n00:00:01,000 --> 00:00:02,000\nHello\n\n".utf8), format: "srt", language: "en", title: "English").makeImportResource()
        defer { withExtendedLifetime(resource) {} }
        SubtitleFormatPolicy.addSourceTracks(resource.tracks, to: file)
        try file.write(to: source, options: [:])
        let item = QueueItem(fileURL: source, destination: output)
        try item.prepare(runActions: false)
        let metadata = try #require(item.mp4File?.metadata)
        #expect(metadata.freeformStrings(name: "ORIGINAL_FILENAME") == [source.lastPathComponent])
        #expect(metadata.freeformStrings(name: "EDITION").contains("Extended"))
        #expect(metadata.freeformStrings(name: "REMUX") == ["true"])
        metadata.setFreeformString(nil, name: "REMUX")
        let archive = try NSKeyedArchiver.archivedData(withRootObject: item, requiringSecureCoding: true)
        let restored = try #require(try NSKeyedUnarchiver.unarchivedObject(ofClass: QueueItem.self, from: archive))
        try restored.prepare(runActions: false)
        let working = try #require(restored.mp4File)
        #expect(working.metadata.freeformStrings(name: "REMUX").isEmpty)
        _ = try ProtectedMediaSave.save(working, to: output, options: [:], confirmOverwrite: { true })
        let saved = try MP42File(url: URL(fileURLWithPath: output.path))
        #expect(saved.metadata.freeformStrings(name: "ORIGINAL_FILENAME") == [source.lastPathComponent])
        #expect(saved.metadata.freeformStrings(name: "EDITION").contains("Extended"))
        #expect(saved.metadata.freeformStrings(name: "REMUX").isEmpty)
        restored.addAction(QueueClearExistingMetadataAction())
        try restored.prepare()
        #expect(restored.mp4File?.metadata.freeformStrings(name: "REMUX") == ["true"])
        #expect(restored.mp4File?.metadata.freeformStrings(name: "ORIGINAL_FILENAME") == [source.lastPathComponent])
    }
}

@Suite("Original subtitle hash", .serialized)
struct OriginalSubtitleHashTests {
    @Test("UI startup recognizes hash-only metadata and never calls the calculator")
    func startupIdentity() throws {
        let url = URL(fileURLWithPath: "/not-present/renamed.mp4")
        let metadata = MP42Metadata()
        metadata.setFreeformString("ABCDEF0123456789", name: "ORIGINAL_HASH")
        metadata.setFreeformString("Original.Release.mkv", name: "ORIGINAL_FILENAME")
        let embedded = try #require(QueueSubtitleLookup.embeddedQuery(fileURL: url, metadata: metadata, language: "en"))
        #expect(embedded.openSubtitlesHash == "abcdef0123456789")
        #expect(embedded.hashCalculationCompleted)
        #expect(QueueSubtitleLookup.canSearch(query: embedded, metadataCompleted: false))
        let item = QueueItem(fileURL: url, destination: url)
        var calculations = 0
        item.cacheSubtitleFileHash(metadata: metadata, calculate: { _ in calculations += 1; return "1111111111111111" })
        item.cacheSubtitleFileHash(metadata: metadata, calculate: { _ in calculations += 1; return nil })
        #expect(calculations == 0)
        #expect(item.subtitleFileHash == "abcdef0123456789")
        #expect(item.subtitleLookupFilename == "Original.Release.mkv")
        for query in [embedded, QueueSubtitleLookup.query(for: item, language: "en")] {
            let requestURL = try SubtitlesOpenSubtitles(apiKey: "fixture").searchURL(query: query)
            let fields = try #require(URLComponents(url: requestURL, resolvingAgainstBaseURL: false)?.queryItems)
            #expect(fields.contains { $0.name == "moviehash" && $0.value == "abcdef0123456789" })
            #expect(fields.contains { $0.name == "query" && $0.value?.replacingOccurrences(of: "+", with: " ") == "original release" })
        }
    }

    @Test("Original hash survives clear, queue restoration and saved output; invalid originals remain untouched")
    func preservation() throws {
        for original in ["ABCDEF0123456789", "invalid-original", ""] {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: root) }
            let source = root.appendingPathComponent("input.mp4")
            let output = root.appendingPathComponent("output.mp4")
            let file = MP42File()
            let resource = try PendingQueueSubtitle(id: UUID(), data: Data("1\n00:00:01,000 --> 00:00:02,000\nHello\n\n".utf8), format: "srt", language: "en", title: "English").makeImportResource()
            defer { withExtendedLifetime(resource) {} }
            SubtitleFormatPolicy.addSourceTracks(resource.tracks, to: file)
            file.metadata.setFreeformString(original, name: "ORIGINAL_HASH")
            try file.write(to: source, options: [:])
            let handle = try FileHandle(forWritingTo: source)
            try handle.seekToEnd()
            var size = UInt32(140_008).bigEndian
            try handle.write(contentsOf: withUnsafeBytes(of: &size) { Data($0) } + Data("free".utf8) + Data(repeating: 0, count: 140_000))
            try handle.close()
            let currentHash = try #require(try SubtitleFileHash.calculate(for: source))
            #expect(currentHash != SubtitleFileHash.normalized(original))
            let expectedLookupHash = SubtitleFileHash.normalized(original) ?? currentHash
            let item = QueueItem(fileURL: source, destination: output)
            item.addAction(QueueClearExistingMetadataAction())
            try item.prepare()
            #expect(item.mp4File?.metadata.freeformStrings(name: "ORIGINAL_HASH") == [original])
            #expect(item.subtitleFileHash == expectedLookupHash)
            let archive = try NSKeyedArchiver.archivedData(withRootObject: item, requiringSecureCoding: true)
            let restored = try #require(try NSKeyedUnarchiver.unarchivedObject(ofClass: QueueItem.self, from: archive))
            try restored.prepare(runActions: false)
            let working = try #require(restored.mp4File)
            try working.write(to: output, options: [:])
            let saved = try MP42File(url: output)
            #expect(saved.metadata.freeformStrings(name: "ORIGINAL_HASH") == [original])
            #expect(QueueSubtitleLookup.query(for: restored, language: "en").openSubtitlesHash == expectedLookupHash)
        }
    }

    @Test("New original hash uses cached source bytes and remains stable after remux")
    func capture() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("original.mp4")
        let output = root.appendingPathComponent("renamed.mp4")
        let file = MP42File()
        let resource = try PendingQueueSubtitle(id: UUID(), data: Data("1\n00:00:01,000 --> 00:00:02,000\nHello\n\n".utf8), format: "srt", language: "en", title: "English").makeImportResource()
        defer { withExtendedLifetime(resource) {} }
        SubtitleFormatPolicy.addSourceTracks(resource.tracks, to: file)
        try file.write(to: source, options: [:])
        let handle = try FileHandle(forWritingTo: source)
        try handle.seekToEnd()
        var size = UInt32(140_008).bigEndian
        try handle.write(contentsOf: withUnsafeBytes(of: &size) { Data($0) } + Data("free".utf8) + Data(repeating: 0, count: 140_000))
        try handle.close()
        let expected = try #require(try SubtitleFileHash.calculate(for: source))
        let item = QueueItem(fileURL: source, destination: output)
        item.cacheSubtitleFileHash()
        try item.prepare(runActions: false)
        #expect(item.mp4File?.metadata.freeformStrings(name: "ORIGINAL_HASH") == [expected])
        try #require(item.mp4File).write(to: output, options: [:])
        let next = QueueItem(fileURL: output, destination: root.appendingPathComponent("next.mp4"))
        var calculations = 0
        next.cacheSubtitleFileHash(calculate: { _ in calculations += 1; return "1111111111111111" })
        #expect(calculations == 0)
        #expect(next.subtitleFileHash == expected)
        #expect(next.subtitleLookupFilename == "original.mp4")
        try next.prepare(runActions: false)
        #expect(next.subtitleFileHash == expected)
        #expect(next.subtitleLookupFilename == "original.mp4")
        #expect(next.mp4File?.metadata.freeformStrings(name: "ORIGINAL_HASH") == [expected])
    }
}

@Suite("Matroska metadata and identifiers", .serialized)
struct MatroskaMetadataTests {
    private func bytes(_ number: UInt64) -> Data {
        var value = number.bigEndian
        let data = withUnsafeBytes(of: &value) { Data($0) }
        return Data(data.drop { $0 == 0 }.isEmpty ? [0] : Array(data.drop { $0 == 0 }))
    }

    private func element(_ id: UInt64, _ payload: Data) -> Data {
        var width = 1
        while payload.count >= (1 << (7 * width)) - 1 { width += 1 }
        var encoded = UInt64(payload.count) | (1 << (7 * width))
        encoded = encoded.bigEndian
        return bytes(id) + withUnsafeBytes(of: &encoded) { Data($0.suffix(width)) } + payload
    }

    private func uint(_ id: UInt64, _ value: UInt64) -> Data { element(id, bytes(value)) }
    private func text(_ id: UInt64, _ value: String) -> Data { element(id, Data(value.utf8)) }
    private func simple(_ name: String, _ value: String, language: String = "eng", isDefault: Bool? = nil) -> Data {
        element(0x67C8, text(0x45A3, name) + text(0x4487, value) + text(0x447A, language)
                + (isDefault.map { uint(0x4484, $0 ? 1 : 0) } ?? Data()))
    }
    private func group(_ fields: [(String, String)], level: UInt64 = 50, targets: Data = Data()) -> Data {
        element(0x7373, element(0x63C0, targets + uint(0x68CA, level)) + fields.reduce(Data()) { $0 + simple($1.0, $1.1) })
    }
    private func fixture(tags: Data, trackEntries: Data? = nil, extraBlocks: Data = Data()) throws -> URL {
        let header = element(0x1A45DFA3, uint(0x4286, 1) + uint(0x42F7, 1) + uint(0x42F2, 4) + uint(0x42F3, 8)
                             + text(0x4282, "matroska") + uint(0x4287, 4) + uint(0x4285, 2))
        var duration = Double(2000).bitPattern.bigEndian
        let info = element(0x1549A966, uint(0x2AD7B1, 1_000_000) + element(0x4489, withUnsafeBytes(of: &duration) { Data($0) })
                           + text(0x4D80, "Moover test") + text(0x5741, "Moover test"))
        let tracks = element(0x1654AE6B, trackEntries ?? element(0xAE, uint(0xD7, 1) + uint(0x73C5, 1) + uint(0x83, 17)
                                               + text(0x86, "S_TEXT/UTF8") + text(0x22B59C, "eng")))
        let block = element(0xA0, element(0xA1, Data([0x81, 0, 0, 0]) + Data("Hello".utf8)) + uint(0x9B, 1000))
        let cluster = element(0x1F43B675, uint(0xE7, 0) + block + extraBlocks)
        let data = header + element(0x18538067, info + tracks + element(0x1254C367, tags) + cluster)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mkv")
        try data.write(to: url)
        return url
    }
    private func string(_ metadata: MP42Metadata, _ key: String) -> String? {
        metadata.metadataItemsFiltered(byIdentifier: key).first?.stringValue
    }

    @Test("Audit queued MKV preparation against imported metadata")
    func auditQueuePreparation() throws {
        let source = try fixture(tags: group([("TITLE", "Audit title"), ("UNRECOGNIZED_AUDIT_FIELD", "kept source evidence")]))
        defer { try? FileManager.default.removeItem(at: source) }
        let before = try Data(contentsOf: source)
        let importer = try MP42FileImporter(url: source)
        let item = QueueItem(fileURL: source, destination: source.deletingPathExtension().appendingPathExtension("mp4"))
        let current = QueueMetadataPreferencesSnapshot.current
        item.setMetadataPreferencesSnapshot(.init(movieResultMap: current.movieResultMap,
            tvShowResultMap: current.tvShowResultMap, keepEmptyAnnotations: current.keepEmptyAnnotations,
            overwriteExistingAnnotations: current.overwriteExistingAnnotations,
            addOriginalHash: false, addOriginalFilename: false))
        item.configureSubtitleSavePolicy(.init(mainLanguage: "en", languages: ["en"],
            removeAll: false, removeUnselected: false, searchLocalFiles: false, useVobSub: false))
        try item.prepare(runActions: false)
        let working = try #require(item.mp4File)
        #expect(string(working.metadata, MP42MetadataKeyName) == string(importer.metadata, MP42MetadataKeyName))
        #expect(working.tracks.count == importer.tracks.count)
        let importedTags = importer.metadata.freeformItems(forNamespace: "com.moover", name: "MKV_TAGS_EBML")
            .flatMap(\.values).map(\.data)
        #expect(!importedTags.isEmpty)
        #expect(working.metadata.freeformItems(forNamespace: "com.moover", name: "MKV_TAGS_EBML")
            .flatMap(\.values).map(\.data) == importedTags)
        let archive = try NSKeyedArchiver.archivedData(withRootObject: item, requiringSecureCoding: true)
        let decoded = try NSKeyedUnarchiver.unarchivedObject(ofClass: QueueItem.self, from: archive)
        let restored = try #require(decoded)
        let restoredFile = try #require(restored.mp4File)
        #expect(restoredFile.metadata.freeformItems(forNamespace: "com.moover", name: "MKV_TAGS_EBML")
            .flatMap(\.values).map(\.data) == importedTags)
        let output = source.deletingPathExtension().appendingPathExtension("mp4")
        defer { try? FileManager.default.removeItem(at: output) }
        let saved = try ProtectedMediaSave.save(restoredFile, to: output, options: [:], confirmOverwrite: { true })
        #expect(saved.metadata.freeformItems(forNamespace: "com.moover", name: "MKV_TAGS_EBML")
            .flatMap(\.values).map(\.data) == importedTags)
        let after = try Data(contentsOf: source)
        #expect(after == before)
    }

    @Test("MKV language variants, default/forced selection and accessibility survive MP4 import")
    func trackFlags() throws {
        var entries = Data(), blocks = Data()
        for (index, language) in ["pt-BR", "sr-Latn", "zh-Hant"].enumerated() {
            let flags = uint(0xB9, index == 2 ? 0 : 1) + uint(0x88, index == 1 ? 1 : 0)
                + uint(0x55AA, index == 1 ? 1 : 0) + uint(0x55AB, index == 1 ? 1 : 0)
                + uint(0x55AD, index == 1 ? 1 : 0) + uint(0x55AE, index == 0 ? 1 : 0)
                + uint(0x55AF, index == 2 ? 1 : 0)
            entries += element(0xAE, uint(0xD7, UInt64(index + 1)) + uint(0x73C5, UInt64(index + 1))
                               + uint(0x83, 17) + text(0x86, "S_TEXT/UTF8") + text(0x22B59C, "eng") + text(0x22B59D, language) + flags)
            if index > 0 {
                blocks += element(0xA0, element(0xA1, Data([UInt8(0x81 + index), 0, 0, 0]) + Data("Hello".utf8)) + uint(0x9B, 1000))
            }
        }
        let url = try fixture(tags: Data(), trackEntries: entries, extraBlocks: blocks)
        let output = url.deletingPathExtension().appendingPathExtension("mp4")
        defer { try? FileManager.default.removeItem(at: url); try? FileManager.default.removeItem(at: output) }
        let importer = try MP42FileImporter(url: url)
        let tracks = importer.tracks.compactMap { $0 as? MP42SubtitleTrack }
        #expect(tracks.map(\.language) == ["pt-BR", "sr-Latn", "zh-Hant"])
        #expect(tracks.map(\.isEnabled) == [false, true, false])
        #expect(tracks[1].allSamplesAreForced)
        let disabledOnly = MP42File()
        SubtitleFormatPolicy.addSourceTracks([tracks[2].copy() as! MP42SubtitleTrack], to: disabledOnly)
        disabledOnly.organizeAlternateGroups()
        #expect(disabledOnly.tracks.first?.isEnabled == false)
        let nonDefaultOnly = MP42File()
        SubtitleFormatPolicy.addSourceTracks([tracks[0].copy() as! MP42SubtitleTrack], to: nonDefaultOnly)
        nonDefaultOnly.organizeAlternateGroups()
        #expect(nonDefaultOnly.tracks.first?.isEnabled == false)
        #expect(tracks[1].mediaCharacteristicTags.contains("public.accessibility.transcribes-spoken-dialog"))
        #expect(tracks[1].mediaCharacteristicTags.contains("com.moover.matroska.text-descriptions"))
        #expect(!tracks[1].mediaCharacteristicTags.contains("public.accessibility.describes-video"))
        let file = MP42File()
        SubtitleFormatPolicy.addSourceTracks(tracks, to: file)
        let archive = try NSKeyedArchiver.archivedData(withRootObject: file, requiringSecureCoding: true)
        let restored = try #require(try NSKeyedUnarchiver.unarchivedObject(ofClass: MP42File.self, from: archive))
        try restored.write(to: output, options: [:])
        let saved = try MP42File(url: output)
        let savedTracks = saved.tracks.compactMap { $0 as? MP42SubtitleTrack }
        #expect(savedTracks.map(\.language) == ["pt-BR", "sr-Latn", "zh-Hant"])
        #expect(savedTracks.map(\.isEnabled) == [false, true, false])
        #expect(savedTracks[1].allSamplesAreForced)
        for index in tracks.indices { #expect(savedTracks[index].mediaCharacteristicTags == tracks[index].mediaCharacteristicTags) }
        let handle = try #require(MP4Read(output.path))
        defer { MP4Close(handle, 0) }
        for track in savedTracks {
            #expect(MP4HaveTrackAtom(handle, track.trackId, "mdia.elng") != 0)
            var tag: UnsafePointer<CChar>?
            #expect(MP4GetTrackStringProperty(handle, track.trackId, "mdia.elng.extended_language", &tag) != 0)
            #expect(tag.map { String(cString: $0) } == track.language)
        }
    }

    @Test("MKV audio description, original-language and commentary flags remain track characteristics")
    func audioCharacteristics() throws {
        let entry = element(0xAE, uint(0xD7, 1) + uint(0x73C5, 1) + uint(0x83, 2) + text(0x86, "A_AAC")
                            + element(0x63A2, Data([0x12, 0x10])) + element(0xE1, uint(0x9F, 2))
                            + uint(0x55AC, 1) + uint(0x55AE, 1) + uint(0x55AF, 1) + text(0x22B59C, "fra"))
        let url = try fixture(tags: Data(), trackEntries: entry)
        defer { try? FileManager.default.removeItem(at: url) }
        let audio = try #require(try MP42FileImporter(url: url).tracks.first as? MP42AudioTrack)
        #expect(audio.language == "fr")
        #expect(audio.mediaCharacteristicTags.contains("public.accessibility.describes-video"))
        #expect(audio.mediaCharacteristicTags.contains("public.original-content"))
        #expect(audio.mediaCharacteristicTags.contains("com.moover.matroska.commentary"))
        let data = try NSKeyedArchiver.archivedData(withRootObject: audio, requiringSecureCoding: true)
        let restored = try #require(try NSKeyedUnarchiver.unarchivedObject(ofClass: MP42AudioTrack.self, from: data))
        #expect(restored.mediaCharacteristicTags == audio.mediaCharacteristicTags)
    }

    @Test("MKV mastering metadata retains zero-valued coordinates and minimum luminance")
    func masteringZeros() throws {
        func floating(_ id: UInt64, _ value: Double) -> Data {
            var bits = value.bitPattern.bigEndian
            return element(id, withUnsafeBytes(of: &bits) { Data($0) })
        }
        let coordinates: [Double] = [0.68, 0.32, 0, 0.69, 0.15, 0.06, 0.3127, 0.3290, 1000, 0]
        let mastering = element(0x55D0, coordinates.enumerated().reduce(Data()) { $0 + floating(UInt64(0x55D1 + $1.offset), $1.element) })
        let colour = element(0x55B0, uint(0x55B1, 9) + uint(0x55BA, 16) + uint(0x55BB, 9) + uint(0x55B9, 2) + uint(0x55BC, 1000) + mastering)
        let entry = element(0xAE, uint(0xD7, 1) + uint(0x73C5, 1) + uint(0x83, 1) + text(0x86, "V_AV1")
                            + element(0xE0, uint(0xB0, 16) + uint(0xBA, 16) + colour))
        let url = try fixture(tags: Data(), trackEntries: entry)
        defer { try? FileManager.default.removeItem(at: url) }
        let track = try #require(try MP42FileImporter(url: url).tracks.first as? MP42VideoTrack)
        #expect(track.colorPrimaries == 9 && track.transferCharacteristics == 16 && track.matrixCoefficients == 9)
        #expect(track.colorRange == 1)
        #expect(track.coll.MaxCLL == 1000 && track.coll.MaxFALL == 0)
        #expect(track.mastering.has_primaries == 1 && track.mastering.has_luminance == 1)
        #expect(track.mastering.min_luminance.num == 0)
        let data = try NSKeyedArchiver.archivedData(withRootObject: track, requiringSecureCoding: true)
        let restored = try #require(try NSKeyedUnarchiver.unarchivedObject(ofClass: MP42VideoTrack.self, from: data))
        #expect(restored.mastering.has_luminance == 1 && restored.mastering.min_luminance.num == 0)
        #expect(restored.colorPrimaries == 9 && restored.colorRange == 1)
    }

    @Test("Assigned and custom tags map to standard metadata and survive actual MKV-to-MP4 import")
    func mappedFields() throws {
        let url = try fixture(tags: group([
            ("TITLE", "Movie"), ("DATE_RELEASED", "2000"), ("ORIGINAL_MEDIA_TYPE", "DVD"),
            ("ORIGINAL_FORMAT", "35 mm"), ("ENCODED_BY", "Encoder Person"), ("ENCODER", "Encoder App"),
            ("ENCODER_SETTINGS", "crf=18"), ("ORIGINAL_FILENAME", "Original.release.mkv"), ("ORIGINAL_HASH", "preserve-original-value"),
            ("EDITION", "Extended"), ("EDITION", "Unrated"), ("RELEASE_GROUP", "GROUP"),
            ("PROVIDER", "Netflix"), ("RELEASE_REVISION", "REPACK"), ("REMUX", "false"),
            ("HARDCODED_SUBTITLES", "true"), ("RELEASE_STATUS", "Internal"),
            ("IMDB", "tt0001234"), ("TMDB", "movie/123"),
            ("ACTOR", "Smith, Jane"), ("ACTOR", "Doe, John"),
            ("DIRECTOR_OF_PHOTOGRAPHY", "Cinematographer"), ("ART_DIRECTOR", "Art Director"), ("_UNKNOWN", "Keep me")]))
        let output = url.deletingPathExtension().appendingPathExtension("mp4")
        defer { try? FileManager.default.removeItem(at: url); try? FileManager.default.removeItem(at: output) }
        let importer = try MP42FileImporter(url: url)
        let metadata = importer.metadata
        #expect(string(metadata, MP42MetadataKeyOriginalSource) == "DVD")
        #expect(string(metadata, MP42MetadataKeyOriginalFormat) == "35 mm")
        #expect(string(metadata, MP42MetadataKeyEncodedBy) == "Encoder Person")
        #expect(string(metadata, MP42MetadataKeyEncodingTool) == "Encoder App")
        #expect(string(metadata, MP42MetadataKeyIMDB) == "tt0001234")
        #expect(string(metadata, MP42MetadataKeyTMDB) == "123")
        #expect(metadata.freeformStrings(name: "TMDB_MEDIA_TYPE") == ["movie"])
        #expect(metadata.freeformStrings(name: "EDITION") == ["Extended", "Unrated"])
        #expect(metadata.freeformStrings(name: "ENCODER_SETTINGS") == ["crf=18"])
        #expect(metadata.freeformStrings(name: "DIRECTOR_OF_PHOTOGRAPHY") == ["Cinematographer"])
        #expect(string(metadata, MP42MetadataKeyArtDirector) == "Art Director")
        #expect(metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyCast).first?.arrayValue as? [String] == ["Smith, Jane", "Doe, John"])
        let raw = try #require(metadata.freeformStrings(name: "MKV_TAGS").first)
        #expect(raw.contains("_UNKNOWN") && raw.contains("Keep me"))
        let working = MP42File()
        working.metadata.merge(metadata, overwrite: true)
        SubtitleFormatPolicy.addSourceTracks(importer.tracks.compactMap { $0 as? MP42SubtitleTrack }, to: working)
        try working.write(to: output, options: [:])
        let saved = try MP42File(url: output)
        #expect(saved.metadata.freeformStrings(name: "MKV_TAGS") == [raw])
        #expect(saved.metadata.freeformStrings(name: "ORIGINAL_FILENAME") == ["Original.release.mkv"])
        #expect(saved.metadata.freeformStrings(name: "ORIGINAL_HASH") == ["preserve-original-value"])
        #expect(saved.metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyCast).first?.arrayValue as? [String] == ["Smith, Jane", "Doe, John"])
        #expect(string(saved.metadata, MP42MetadataKeyIMDB) == "tt0001234")
        #expect(string(saved.metadata, MP42MetadataKeyTMDB) == "123")
        #expect(string(saved.metadata, MP42MetadataKeyOriginalSource) == "DVD")
    }

    @Test("Nested and binary Matroska tag payloads survive MP4 saving unchanged")
    func opaqueTagPayloads() throws {
        let nested = element(0x67C8, text(0x45A3, "ACTOR") + text(0x4487, "Person")
                             + text(0x447B, "pt-BR") + simple("CHARACTER", "Role"))
        let binary = element(0x67C8, text(0x45A3, "_BINARY") + element(0x4485, Data([0, 255, 1, 128])))
        let payload = element(0x63C0, uint(0x68CA, 50)) + nested + binary
        let url = try fixture(tags: element(0x7373, payload))
        let output = url.deletingPathExtension().appendingPathExtension("mp4")
        defer { try? FileManager.default.removeItem(at: url); try? FileManager.default.removeItem(at: output) }
        let importer = try MP42FileImporter(url: url)
        let values = try #require(importer.metadata.freeformItems(forNamespace: "com.moover", name: "MKV_TAGS_EBML").first?.values)
        #expect(values.count == 1 && values.first?.data == payload)
        let working = MP42File()
        working.metadata.merge(importer.metadata, overwrite: true)
        SubtitleFormatPolicy.addSourceTracks(importer.tracks.compactMap { $0 as? MP42SubtitleTrack }, to: working)
        try working.write(to: output, options: [:])
        let saved = try MP42File(url: output)
        let savedValues = saved.metadata.freeformItems(forNamespace: "com.moover", name: "MKV_TAGS_EBML").first?.values
        #expect(savedValues?.count == 1 && savedValues?.first?.data == payload)
    }

    @Test("All targets are examined and series IDs stay distinct from episode IDs")
    func scopeAndIdentifiers() throws {
        let tags = group([("TITLE", "Series"), ("IMDB", "tt0001000"), ("TMDB", "tv/100"), ("TVDB", "1000")], level: 70)
            + group([("PART_NUMBER", "2")], level: 60)
            + group([("TITLE", "Episode"), ("PART_NUMBER", "3"), ("IMDB_ID", "2000"), ("TVDB2", "episodes/2000"), ("TVDB2", "series/1000")])
            + group([("TITLE", "Track title"), ("IMDB", "tt9999999"), ("TMDB", "movie/999")], targets: uint(0x63C5, 1))
        let url = try fixture(tags: tags)
        defer { try? FileManager.default.removeItem(at: url) }
        let metadata = try MP42FileImporter(url: url).metadata
        #expect(string(metadata, MP42MetadataKeyName) == "Episode")
        #expect(string(metadata, MP42MetadataKeyTVShow) == "Series")
        #expect(metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyTVSeason).first?.numberValue?.intValue == 2)
        #expect(metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyTVEpisodeNumber).first?.numberValue?.intValue == 3)
        #expect(string(metadata, MP42MetadataKeyIMDB) == "tt0002000")
        #expect(string(metadata, MP42MetadataKeyTMDB) == "100")
        #expect(string(metadata, MP42MetadataKeyTVDB) == "1000")
        #expect(metadata.freeformStrings(name: "TVDB_EPISODE_ID") == ["2000"])
        #expect(metadata.freeformStrings(name: "TVDB_SERIES_ID").contains("1000"))
        let query = try #require(QueueSubtitleLookup.embeddedQuery(fileURL: url, metadata: metadata, language: "en"))
        #expect(query.imdbID == "tt0002000")
        #expect(query.tmdbID == "100")
        #expect(query.tvdbID == "1000")
        #expect(query.season == 2 && query.episode == 3)
    }

    @Test("Conflicting or malformed identifiers remain source data rather than lookup IDs")
    func uncertainIdentifiers() throws {
        let tags = group([("TITLE", "Movie"), ("IMDB", "tt0001234"), ("IMDB", "tt0005678"),
                          ("TMDB_ID", "123"), ("TMDB", "movie/not-a-number"), ("TVDB", "777"), ("TVDB2", "movies/888")])
        let url = try fixture(tags: tags)
        defer { try? FileManager.default.removeItem(at: url) }
        let metadata = try MP42FileImporter(url: url).metadata
        #expect(string(metadata, MP42MetadataKeyIMDB) == nil)
        #expect(string(metadata, MP42MetadataKeyTMDB) == nil)
        #expect(string(metadata, MP42MetadataKeyTVDB) == nil)
        #expect(metadata.freeformStrings(name: "TVDB_ID") == ["777"])
        #expect(metadata.freeformStrings(name: "TVDB_MOVIE_ID") == ["888"])
        let raw = try #require(metadata.freeformStrings(name: "MKV_TAGS").first?.data(using: .utf8))
        let envelope = try #require(try JSONSerialization.jsonObject(with: raw) as? [String: Any])
        let records = try #require(envelope["tags"] as? [[String: Any]])
        #expect(records.contains { $0["value"] as? String == "movie/not-a-number" })
    }

    @Test("Movie collections and part numbers do not invent television identity")
    func movieCollection() throws {
        let url = try fixture(tags: group([("TITLE", "Franchise")], level: 70)
                              + group([("TITLE", "Movie"), ("PART_NUMBER", "2"), ("TMDB", "movie/123")]))
        defer { try? FileManager.default.removeItem(at: url) }
        let metadata = try MP42FileImporter(url: url).metadata
        #expect(string(metadata, MP42MetadataKeyTVShow) == nil)
        #expect(string(metadata, MP42MetadataKeyTVEpisodeNumber) == nil)
        #expect(metadata.freeformStrings(name: "COLLECTION_TITLE") == ["Franchise"])
        #expect(string(metadata, MP42MetadataKeyTMDB) == "123")
    }

    @Test("Localized defaults are selected deterministically and all source variants are preserved")
    func languages() throws {
        let fields = simple("TITLE", "English", language: "eng", isDefault: true)
            + simple("TITLE", "Français", language: "fra", isDefault: false)
            + simple("EDITION", "Version A", language: "eng") + simple("EDITION", "Version B", language: "eng")
        let url = try fixture(tags: element(0x7373, fields))
        defer { try? FileManager.default.removeItem(at: url) }
        let metadata = try MP42FileImporter(url: url).metadata
        #expect(string(metadata, MP42MetadataKeyName) == "English")
        #expect(metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyName).first?.extendedLanguageTag == "en")
        #expect(metadata.freeformStrings(name: "EDITION") == ["Version A", "Version B"])
        #expect(metadata.freeformStrings(name: "MKV_TAGS").first?.contains("Français") == true)
    }
}

@Suite("Custom metadata editor and sets", .serialized)
struct CustomMetadataEditorTests {
    @Test("Editing one repeated freeform value preserves neighboring atoms, type information and undo")
    func editRows() throws {
        let metadata = MP42Metadata()
        let first = MP42FreeformValue(data: Data("First, edition".utf8), typeCode: 1, typeSetIdentifier: 0, locale: 7)
        let binary = MP42FreeformValue(data: Data([0, 255, 3]), typeCode: 0, typeSetIdentifier: 2, locale: 9)
        metadata.freeformItems = [
            MP42FreeformItem(namespace: "com.moover", name: "EDITION", values: [first, MP42FreeformValue(string: "Second")]),
            MP42FreeformItem(namespace: "org.example", name: "CUSTOM", values: [binary]),
            MP42FreeformItem(namespace: "com.moover", name: "EDITION", values: [MP42FreeformValue(string: "Third")])
        ]
        let rows = FreeformMetadataRow.rows(in: metadata)
        #expect(rows.count == 4)
        #expect(rows[0].title == "Edition [1]")
        #expect(rows[0].isEditable && !rows[2].isEditable)
        let undo = UndoManager()
        undo.groupsByEvent = false
        metadata.undo = undo
        undo.beginUndoGrouping()
        rows[0].replaceText("Changed, intact", in: metadata)
        undo.endUndoGrouping()
        #expect(metadata.freeformItems[0].values[0].stringValue == "Changed, intact")
        #expect(metadata.freeformItems[0].values[0].locale == 7)
        #expect(metadata.freeformStrings(name: "EDITION") == ["Changed, intact", "Second", "Third"])
        #expect(metadata.freeformItems[1].values[0].data == binary.data)
        #expect(metadata.freeformItems[1].values[0].typeSetIdentifier == 2)
        undo.undo()
        #expect(metadata.freeformStrings(name: "EDITION") == ["First, edition", "Second", "Third"])
        metadata.undo = nil
        try FreeformMetadataRow.addText(name: "EDITION", namespace: "com.moover", value: "Fourth", appendValue: true, to: metadata)
        #expect(metadata.freeformStrings(name: "EDITION") == ["First, edition", "Second", "Third", "Fourth"])
        #expect(throws: (any Error).self) {
            try FreeformMetadataRow.addText(name: "IMDB", namespace: "com.apple.iTunes", value: "bad", to: metadata)
        }
        #expect(throws: (any Error).self) {
            try FreeformMetadataRow.addText(name: "bad\0key", namespace: "com.moover", value: "bad", to: metadata)
        }
        try FreeformMetadataRow.addText(name: "AD_HOC", namespace: "org.example", value: "", to: metadata)
        #expect(metadata.freeformStrings(name: "AD_HOC", namespace: "org.example") == [""])
        metadata.setFreeformString("original", name: "ORIGINAL_HASH")
        let hash = try #require(FreeformMetadataRow.rows(in: metadata).first { $0.isOriginalHash })
        #expect(!hash.isEditable)
        hash.replaceText("replacement", in: metadata)
        #expect(metadata.freeformStrings(name: "ORIGINAL_HASH") == ["original"])
    }

    @Test("Sets persist to settings storage and apply custom fields consistently in editor and queue")
    func savedSets() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = MP42Metadata()
        source.setFreeformString("Extended", name: "EDITION")
        source.setFreeformString("wrong-file-hash", name: "ORIGINAL_HASH")
        source.setFreeformString("source snapshot", name: "MKV_TAGS")
        let binary = MP42FreeformValue(data: Data([0, 255, 4]), typeCode: 0, typeSetIdentifier: 2, locale: 99)
        source.freeformItems += [MP42FreeformItem(namespace: "org.example", name: "CUSTOM", values: [binary, MP42FreeformValue(string: "Text")])]
        source.addItem(MP42MetadataItem(identifier: MP42MetadataKeyName, value: "New title" as NSString, dataType: .string, extendedLanguageTag: nil))
        let manager = PresetManager(directoryURL: root)
        try manager.append(newElement: MetadataPreset(title: "Release fields", metadata: source, replaceArtworks: false, replaceAnnotations: false))
        let loadedManager = PresetManager(directoryURL: root)
        let loaded = try #require(loadedManager.metadataPresets.first)
        #expect(loaded.metadata.freeformStrings(name: "EDITION") == ["Extended"])
        #expect(loaded.metadata.freeformStrings(name: "ORIGINAL_HASH").isEmpty)
        #expect(loaded.metadata.freeformStrings(name: "MKV_TAGS").isEmpty)
        #expect(loaded.metadata.freeformItems(forNamespace: "org.example", name: "CUSTOM").first?.values.first?.data == binary.data)
        loaded.metadata.setFreeformString("Unrated", name: "EDITION")
        loaded.changed = true
        try loadedManager.save()
        let preset = try #require(PresetManager(directoryURL: root).metadataPresets.first)
        #expect(preset.metadata.freeformStrings(name: "EDITION") == ["Unrated"])
        for replace in [false, true] {
            preset.replaceAnnotations = replace
            let target = MP42Metadata()
            target.setFreeformString("own-hash", name: "ORIGINAL_HASH")
            target.setFreeformString("retained", name: "UNRELATED")
            preset.apply(to: target)
            #expect(target.freeformStrings(name: "ORIGINAL_HASH") == ["own-hash"])
            #expect(target.freeformStrings(name: "EDITION") == ["Unrated"])
            #expect(target.freeformStrings(name: "UNRELATED") == (replace ? [] : ["retained"]))
            let item = QueueItem(fileURL: root.appendingPathComponent("input.mp4"), destination: root.appendingPathComponent("output.mp4"))
            item.mp4File = MP42File()
            item.mp4File?.metadata.setFreeformString("own-hash", name: "ORIGINAL_HASH")
            item.mp4File?.metadata.setFreeformString("retained", name: "UNRELATED")
            let action = QueueSetAction(preset: preset)
            #expect(action.runAction(item))
            #expect(item.mp4File?.metadata.freeformStrings(name: "EDITION") == target.freeformStrings(name: "EDITION"))
            #expect(item.mp4File?.metadata.freeformStrings(name: "UNRELATED") == target.freeformStrings(name: "UNRELATED"))
            #expect(item.mp4File?.metadata.freeformStrings(name: "ORIGINAL_HASH") == ["own-hash"])
            let file = try #require(item.mp4File)
            let resource = try PendingQueueSubtitle(id: UUID(), data: Data("1\n00:00:01,000 --> 00:00:02,000\nHello\n\n".utf8), format: "srt", language: "en", title: "English").makeImportResource()
            defer { withExtendedLifetime(resource) {} }
            SubtitleFormatPolicy.addSourceTracks(resource.tracks, to: file)
            let output = root.appendingPathComponent("saved-\(replace).mp4")
            try file.write(to: output, options: [:])
            let saved = try MP42File(url: output)
            #expect(saved.metadata.freeformStrings(name: "EDITION") == ["Unrated"])
            let savedBinary = saved.metadata.freeformItems(forNamespace: "org.example", name: "CUSTOM").first?.values.first
            #expect(savedBinary?.data == binary.data && savedBinary?.locale == 99 && savedBinary?.typeSetIdentifier == 2)
        }
    }

    @Test("Both document and settings set editors display custom fields and preserve read-only values")
    @MainActor func editorViews() throws {
        let metadata = MP42Metadata()
        metadata.setFreeformString("Extended", name: "EDITION")
        metadata.setFreeformString("0123456789abcdef", name: "ORIGINAL_HASH")
        metadata.freeformItems += [MP42FreeformItem(namespace: "org.example", name: "BINARY", values: [MP42FreeformValue(data: Data([255, 0]), typeCode: 0, typeSetIdentifier: 0, locale: 0)])]
        let document = MovieViewController(mp4: nil, metadata: metadata, metadataOnly: true)
        let setEditor = PresetEditorViewController(preset: MetadataPreset(title: "Test", metadata: metadata, replaceArtworks: false, replaceAnnotations: false))
        for editor in [document, setEditor] {
            _ = editor.view
            #expect(editor.metadataTableView.numberOfRows == editor.metadata.freeformItems.count)
            #expect(editor.tagsPopUp.itemTitles.contains("Edition"))
            #expect(editor.tagsPopUp.itemTitles.contains("Custom Field…"))
            let rows = FreeformMetadataRow.rows(in: editor.metadata)
            for index in rows.indices {
                let cell = try #require(editor.tableView(editor.metadataTableView, viewFor: editor.metadataTableView.tableColumns[1], row: index) as? NSTableCellView)
                #expect(cell.textField?.isEditable == rows[index].isEditable)
            }
        }
    }
}

@Suite("Standard metadata round trips", .serialized)
struct StandardMetadataRoundTripTests {
    private func set(_ metadata: MP42Metadata, _ key: String, _ value: NSObject & NSCopying) {
        metadata.addItem(MP42MetadataItem(identifier: key, value: value, dataType: .unspecified, extendedLanguageTag: nil))
    }

    private func fixture(_ metadata: MP42Metadata) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        let file = MP42File()
        file.metadata.merge(metadata, overwrite: true)
        let resource = try PendingQueueSubtitle(id: UUID(), data: Data("1\n00:00:01,000 --> 00:00:02,000\nHello\n\n".utf8), format: "srt", language: "en", title: "English").makeImportResource()
        defer { withExtendedLifetime(resource) {} }
        SubtitleFormatPolicy.addSourceTracks(resource.tracks, to: file)
        try file.write(to: url, options: [:])
        return url
    }

    private func number(_ metadata: MP42Metadata, _ key: String) -> Int? {
        metadata.metadataItemsFiltered(byIdentifier: key).first?.numberValue?.intValue
    }

    @Test("Account kind and compilation persist and can be explicitly cleared from existing files")
    func storeAndClear() throws {
        let metadata = MP42Metadata()
        set(metadata, MP42MetadataKeyAccountKind, NSNumber(value: 1))
        set(metadata, MP42MetadataKeyDiscCompilation, NSNumber(value: true))
        set(metadata, MP42MetadataKeyiTunesU, NSNumber(value: true))
        let url = try fixture(metadata)
        defer { try? FileManager.default.removeItem(at: url) }
        var file = try MP42File(url: url)
        #expect(number(file.metadata, MP42MetadataKeyAccountKind) == 1)
        #expect(number(file.metadata, MP42MetadataKeyDiscCompilation) == 1)
        #expect(number(file.metadata, MP42MetadataKeyiTunesU) == 1)
        set(file.metadata, MP42MetadataKeyAccountKind, NSNumber(value: 0))
        set(file.metadata, MP42MetadataKeyDiscCompilation, NSNumber(value: false))
        set(file.metadata, MP42MetadataKeyiTunesU, NSNumber(value: false))
        _ = try ProtectedMediaSave.save(file, to: url, options: [:], confirmOverwrite: { true })
        file = try MP42File(url: URL(fileURLWithPath: url.path))
        #expect(number(file.metadata, MP42MetadataKeyAccountKind) == 0)
        #expect(number(file.metadata, MP42MetadataKeyDiscCompilation) == 0)
        #expect(number(file.metadata, MP42MetadataKeyiTunesU) == 0)
        file.metadata.removeItems(file.metadata.items)
        _ = try ProtectedMediaSave.save(file, to: URL(fileURLWithPath: url.path), options: [:], confirmOverwrite: { true })
        let cleared = try MP42File(url: URL(fileURLWithPath: url.path))
        #expect(number(cleared.metadata, MP42MetadataKeyAccountKind) == nil)
        #expect(number(cleared.metadata, MP42MetadataKeyDiscCompilation) == nil)
        #expect(number(cleared.metadata, MP42MetadataKeyiTunesU) == nil)
        let handle = try #require(MP4Read(url.path))
        defer { MP4Close(handle, 0) }
        let tags = try #require(MP4TagsAlloc())
        defer { MP4TagsFree(tags) }
        #expect(MP4TagsFetch(tags, handle) != 0)
        #expect(tags.pointee.iTunesAccountType == nil && tags.pointee.compilation == nil && tags.pointee.itunesu == nil)
    }

    @Test("Explicit podcast and iTunes U flags override media-kind inference, including false")
    func flagPrecedence() throws {
        let cases: [(Int?, Bool?, Bool?, Int?, Int?)] = [
            (nil, nil, nil, nil, nil), (21, nil, nil, 1, nil), (23, nil, nil, nil, 1),
            (21, false, nil, 0, nil), (23, nil, false, nil, 0),
            (9, true, true, 1, 1), (nil, false, false, 0, 0)
        ]
        for (kind, podcast, university, expectedPodcast, expectedUniversity) in cases {
            let metadata = MP42Metadata()
            if let kind { set(metadata, MP42MetadataKeyMediaKind, NSNumber(value: kind)) }
            if let podcast { set(metadata, MP42MetadataKeyPodcast, NSNumber(value: podcast)) }
            if let university { set(metadata, MP42MetadataKeyiTunesU, NSNumber(value: university)) }
            let url = try fixture(metadata)
            defer { try? FileManager.default.removeItem(at: url) }
            let file = try MP42File(url: url)
            #expect(number(file.metadata, MP42MetadataKeyPodcast) == expectedPodcast)
            #expect(number(file.metadata, MP42MetadataKeyiTunesU) == expectedUniversity)
        }
    }

    @Test("Descriptive, television, credit, sorting and store fields survive new output and metadata-only saves")
    func descriptiveCoverage() throws {
        let metadata = MP42Metadata()
        let strings: [(String, String)] = [
            (MP42MetadataKeyName, "Episode 日本語"), (MP42MetadataKeyTrackSubTitle, "Subtitle"),
            (MP42MetadataKeyArtist, "Artist"), (MP42MetadataKeyAlbumArtist, "Album Artist"),
            (MP42MetadataKeyAlbum, "Album"), (MP42MetadataKeyGrouping, "Group"),
            (MP42MetadataKeyUserComment, "Comment"), (MP42MetadataKeyUserGenre, "Science Fiction"),
            (MP42MetadataKeyReleaseDate, "2001"), (MP42MetadataKeyDescription, "Short description"),
            (MP42MetadataKeyLongDescription, "Long description"), (MP42MetadataKeySeriesDescription, "Series description"),
            (MP42MetadataKeyTVShow, "Series"), (MP42MetadataKeyTVNetwork, "Network"),
            (MP42MetadataKeyTVEpisodeID, "S02E03"), (MP42MetadataKeyCopyright, "Rights"),
            (MP42MetadataKeyComposer, "Composer"), (MP42MetadataKeyLyrics, "Line one\nLine two"),
            (MP42MetadataKeyEncodedBy, "Encoder"), (MP42MetadataKeyEncodingTool, "Encoding App"),
            (MP42MetadataKeyKeywords, "One, Two"), (MP42MetadataKeyCategory, "Category"),
            (MP42MetadataKeySortName, "Episode"), (MP42MetadataKeySortArtist, "Artist"),
            (MP42MetadataKeySortAlbumArtist, "Album Artist"), (MP42MetadataKeySortAlbum, "Album"),
            (MP42MetadataKeySortComposer, "Composer"), (MP42MetadataKeySortTVShow, "Series"),
            (MP42MetadataKeyAppleID, "fixture@example.invalid"), (MP42MetadataKeyPurchasedDate, "2001-02-03"),
            (MP42MetadataKeyXID, "fixture:123"), (MP42MetadataKeyOnlineExtras, "https://example.invalid/extras")
        ]
        for (key, value) in strings { set(metadata, key, value as NSString) }
        let numbers: [(String, Int)] = [
            (MP42MetadataKeyMediaKind, 10), (MP42MetadataKeyTVSeason, 2), (MP42MetadataKeyTVEpisodeNumber, 3),
            (MP42MetadataKeyBeatsPerMin, 120), (MP42MetadataKeyHDVideo, 1), (MP42MetadataKeyContentRating, 2),
            (MP42MetadataKeyAccountKind, 1), (MP42MetadataKeyAccountCountry, 143441),
            (MP42MetadataKeyArtistID, 123), (MP42MetadataKeyComposerID, 456), (MP42MetadataKeyContentID, 789),
            (MP42MetadataKeyGenreID, 12), (MP42MetadataKeyPlaylistID, 5_000_000_000)
        ]
        for (key, value) in numbers { set(metadata, key, NSNumber(value: value)) }
        set(metadata, MP42MetadataKeyCast, ["Smith, Jane", "Doe, John"] as NSArray)
        set(metadata, MP42MetadataKeyDirector, ["Director"] as NSArray)
        set(metadata, MP42MetadataKeyScreenwriters, ["Writer"] as NSArray)
        let url = try fixture(metadata)
        defer { try? FileManager.default.removeItem(at: url) }
        for pass in 0..<2 {
            let file = try MP42File(url: URL(fileURLWithPath: url.path))
            for (key, value) in strings {
                #expect(file.metadata.metadataItemsFiltered(byIdentifier: key).first?.stringValue == value, "Missing/changed field: \(key)")
            }
            for (key, value) in numbers { #expect(number(file.metadata, key) == value, "Missing/changed field: \(key)") }
            #expect(file.metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyCast).first?.arrayValue as? [String] == ["Smith, Jane", "Doe, John"])
            if pass == 0 {
                set(file.metadata, MP42MetadataKeyUserComment, "Comment" as NSString)
                _ = try ProtectedMediaSave.save(file, to: URL(fileURLWithPath: url.path), options: [:], confirmOverwrite: { true })
            }
        }
    }
}

@Suite("QuickTime metadata import semantics", .serialized)
struct QuickTimeImportMetadataTests {
    private func uint(_ value: UInt32) -> Data {
        var value = value.bigEndian
        return withUnsafeBytes(of: &value) { Data($0) }
    }
    private func box(_ type: Data, _ payload: Data) -> Data { uint(UInt32(payload.count + 8)) + type + payload }
    private func box(_ type: String, _ payload: Data) -> Data { box(Data(type.utf8), payload) }
    private func children(_ data: Data) throws -> [(type: Data, raw: Data, payload: Data)] {
        var offset = 0
        var result: [(Data, Data, Data)] = []
        while offset < data.count {
            try #require(data.count - offset >= 8)
            let size = data[offset..<offset + 4].reduce(0) { ($0 << 8) | Int($1) }
            try #require(size >= 8 && size <= data.count - offset)
            result.append((Data(data[offset + 4..<offset + 8]), Data(data[offset..<offset + size]), Data(data[offset + 8..<offset + size])))
            offset += size
        }
        return result
    }
    private func mdta() -> Data {
        let fields = [
            ("com.apple.quicktime.author", "Author Person"),
            ("com.apple.quicktime.artist", "Artist Person"),
            ("com.apple.quicktime.creationdate", "2024-05-06T07:08:09+02:00"),
            ("org.example.unknown", "Unknown 日本語")
        ]
        let keys = box("keys", uint(0) + uint(UInt32(fields.count)) + fields.reduce(Data()) {
            $0 + uint(UInt32($1.0.utf8.count + 8)) + Data("mdta".utf8) + Data($1.0.utf8)
        })
        var items = Data()
        for (index, field) in fields.enumerated() {
            var values = box("data", uint(1) + uint(7) + Data(field.1.utf8))
            if index == fields.count - 1 {
                values += box("data", uint(0) + uint(99) + Data([0, 255, 128, 1]))
            }
            items += box(uint(UInt32(index + 1)), values)
        }
        let handler = box("hdlr", uint(0) + uint(0) + Data("mdta".utf8) + Data(repeating: 0, count: 13))
        return box("meta", handler + keys + box("ilst", items))
    }
    private func fixture(release: String?, includeMdta: Bool = true) throws -> (URL, Data, Data) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        let file = MP42File()
        file.metadata.addItem(MP42MetadataItem(identifier: MP42MetadataKeyName, value: "Fixture" as NSString, dataType: .string, extendedLanguageTag: nil))
        if let release {
            file.metadata.addItem(MP42MetadataItem(identifier: MP42MetadataKeyReleaseDate, value: release as NSString, dataType: .string, extendedLanguageTag: nil))
        }
        let resource = try PendingQueueSubtitle(id: UUID(), data: Data("1\n00:00:01,000 --> 00:00:02,000\nHello\n\n".utf8), format: "srt", language: "en", title: "English").makeImportResource()
        defer { withExtendedLifetime(resource) {} }
        SubtitleFormatPolicy.addSourceTracks(resource.tracks, to: file)
        try file.write(to: url, options: [:])
        var bytes = try Data(contentsOf: url)
        bytes.replaceSubrange(8..<12, with: Data("qt  ".utf8))
        let top = try children(bytes)
        let moov = try #require(top.first { $0.type == Data("moov".utf8) })
        let metadata = mdta()
        let unknown = box("zzzz", box("data", uint(0) + uint(42) + Data([255, 0, 17, 128])))
        var moovPayload = Data()
        for atom in try children(moov.payload) {
            if atom.type == Data("udta".utf8) {
                var udta = Data()
                for child in try children(atom.payload) {
                    if child.type == Data("meta".utf8) {
                        var meta = Data(child.payload.prefix(4))
                        for part in try children(Data(child.payload.dropFirst(4))) {
                            meta += part.type == Data("ilst".utf8) ? box("ilst", part.payload + unknown) : part.raw
                        }
                        udta += box("meta", meta)
                    } else { udta += child.raw }
                }
                if !includeMdta {
                    for (code, text) in [("aut", "User-data Author"), ("day", "2020-07-08T09:10:11Z")] {
                        let value = Data(text.utf8)
                        var size = UInt16(value.count + 4).bigEndian
                        var language = UInt16(0).bigEndian
                        let record = withUnsafeBytes(of: &size) { Data($0) } + withUnsafeBytes(of: &language) { Data($0) } + value
                        udta += box(Data([0xA9]) + Data(code.utf8), record)
                    }
                }
                moovPayload += box("udta", udta)
            } else { moovPayload += atom.raw }
        }
        let newMoov = box("moov", moovPayload + (includeMdta ? metadata : Data()))
        var offset = 0
        for atom in top {
            if atom.type == Data("moov".utf8) { bytes.replaceSubrange(offset + 4..<offset + 8, with: Data("free".utf8)); break }
            offset += atom.raw.count
        }
        bytes += newMoov
        try bytes.write(to: url)
        let udta = try #require(try children(moovPayload).first { $0.type == Data("udta".utf8) })
        let originalItunes = try #require(try children(udta.payload).first { $0.type == Data("meta".utf8) }?.raw)
        return (url, metadata, originalItunes)
    }

    @Test("Legacy QuickTime user-data creation dates do not become release dates")
    func userDataSemantics() throws {
        let (url, _, _) = try fixture(release: nil, includeMdta: false)
        defer { try? FileManager.default.removeItem(at: url) }
        let importer = try MP42FileImporter(url: url)
        #expect(importer.metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyReleaseDate).isEmpty)
        #expect(importer.metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyAuthor).first?.stringValue == "User-data Author")
        #expect(importer.metadata.freeformStrings(name: "CREATION_DATE") == ["2020-07-08T09:10:11Z"])
    }

    @Test("QuickTime author/artist and creation/release dates remain distinct through import and saving")
    func semanticsAndPreservation() throws {
        for release in [nil, "2001-02-03"] as [String?] {
            let (url, originalMeta, originalItunes) = try fixture(release: release)
            let output = url.deletingPathExtension().appendingPathExtension("mp4")
            defer { try? FileManager.default.removeItem(at: url); try? FileManager.default.removeItem(at: output) }
            let importer = try MP42FileImporter(url: url)
            let metadata = importer.metadata
            #expect(metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyReleaseDate).first?.stringValue?.hasPrefix(release ?? "never") == (release == nil ? nil : true))
            #expect(metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyAuthor).first?.stringValue == "Author Person")
            #expect(metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyArtist).first?.stringValue == "Artist Person")
            #expect(metadata.freeformStrings(name: "CREATION_DATE") == ["2024-05-06T07:08:09+02:00"])
            #expect(metadata.freeformItems(forNamespace: "com.moover", name: "QT_MOOV_META").first?.values.first?.data == originalMeta)
            #expect(metadata.freeformItems(forNamespace: "com.moover", name: "QT_UDTA_META").first?.values.first?.data == originalItunes)
            let working = MP42File()
            working.metadata.merge(metadata, overwrite: true)
            SubtitleFormatPolicy.addSourceTracks(importer.tracks.compactMap { $0 as? MP42SubtitleTrack }, to: working)
            let archive = try NSKeyedArchiver.archivedData(withRootObject: working, requiringSecureCoding: true)
            let restored = try #require(try NSKeyedUnarchiver.unarchivedObject(ofClass: MP42File.self, from: archive))
            try restored.write(to: output, options: [:])
            let saved = try MP42File(url: output)
            #expect(saved.metadata.freeformStrings(name: "CREATION_DATE") == ["2024-05-06T07:08:09+02:00"])
            for (name, raw) in [("QT_MOOV_META", originalMeta), ("QT_UDTA_META", originalItunes)] {
                let values = try #require(saved.metadata.freeformItems(forNamespace: "com.moover", name: name).first?.values)
                #expect(values.count == 1 && values.first?.data == raw)
            }
            #expect(saved.metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyReleaseDate).first?.stringValue?.hasPrefix(release ?? "never") == (release == nil ? nil : true))
            saved.metadata.addItem(MP42MetadataItem(identifier: MP42MetadataKeyAuthor, value: "Edited author" as NSString, dataType: .string, extendedLanguageTag: nil))
            _ = try ProtectedMediaSave.save(saved, to: output, options: [:], confirmOverwrite: { true })
            let reopened = try MP42File(url: URL(fileURLWithPath: output.path))
            #expect(reopened.metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyAuthor).first?.stringValue == "Edited author")
            #expect(reopened.metadata.freeformItems(forNamespace: "com.moover", name: "QT_MOOV_META").first?.values.count == 1)
            #expect(reopened.metadata.freeformItems(forNamespace: "com.moover", name: "QT_MOOV_META").first?.values.first?.data == originalMeta)
            let preset = MetadataPreset(title: "Portable", metadata: reopened.metadata, replaceArtworks: false, replaceAnnotations: false)
            #expect(preset.metadata.freeformItems(forNamespace: "com.moover", name: "QT_MOOV_META").isEmpty)
            reopened.metadata.removeAllFreeformMetadata()
            _ = try ProtectedMediaSave.save(reopened, to: URL(fileURLWithPath: output.path), options: [:], confirmOverwrite: { true })
            #expect(try Data(contentsOf: output).range(of: originalMeta) == nil)
        }
    }
}

@Suite("Video track metadata preservation", .serialized)
struct VideoTrackMetadataTests {
    private func makeVideo(_ url: URL) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: 16, AVVideoHeightKey: 16
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input,
            sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
                                         kCVPixelBufferWidthKey as String: 16, kCVPixelBufferHeightKey as String: 16])
        writer.add(input)
        try #require(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        var buffer: CVPixelBuffer?
        try #require(CVPixelBufferCreate(kCFAllocatorDefault, 16, 16, kCVPixelFormatType_32ARGB, nil, &buffer) == kCVReturnSuccess)
        let pixel = try #require(buffer)
        CVPixelBufferLockBaseAddress(pixel, [])
        if let base = CVPixelBufferGetBaseAddress(pixel) { memset(base, 0, CVPixelBufferGetBytesPerRow(pixel) * 16) }
        CVPixelBufferUnlockBaseAddress(pixel, [])
        for frame in 0..<2 {
            for _ in 0..<500 {
                if input.isReadyForMoreMediaData { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            try #require(input.isReadyForMoreMediaData)
            try #require(adaptor.append(pixel, withPresentationTime: CMTime(value: Int64(frame), timescale: 30)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        try #require(writer.status == .completed)
    }

    private func samples(_ url: URL, trackIndex: UInt16 = 0) throws -> [Data] {
        let handle = try #require(MP4Read(url.path))
        defer { MP4Close(handle, 0) }
        let track = MP4FindTrackId(handle, trackIndex, nil, 0)
        var result: [Data] = []
        let count = MP4GetTrackNumberOfSamples(handle, track)
        try #require(count > 0)
        for index in 1...count {
            var bytes: UnsafeMutablePointer<UInt8>?
            var size: UInt32 = 0
            try #require(MP4ReadSample(handle, track, index, &bytes, &size, nil, nil, nil, nil))
            defer { MP4Free(bytes) }
            result.append(Data(bytes: try #require(bytes), count: Int(size)))
        }
        return result
    }

    @Test("Queue Go preserves an unchanged MP4's tracks, chapters, metadata and video samples")
    func queueSavePreservesWorkingFile() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("Untitled.mp4")
        let output = root.appendingPathComponent("output.mp4")
        try await makeVideo(source)
        let initial = try MP42File(url: source)
        let video = try #require(initial.tracks.first as? MP42VideoTrack)
        video.name = "Main picture"
        video.language = "en"
        let resource = try PendingQueueSubtitle(id: UUID(), data: Data("1\n00:00:00,000 --> 00:00:00,050\nHello\n\n".utf8), format: "srt", language: "en", title: "English").makeImportResource()
        defer { withExtendedLifetime(resource) {} }
        SubtitleFormatPolicy.addSourceTracks(resource.tracks, to: initial)
        let chapters = MP42ChapterTrack()
        chapters.addChapter("Opening", timestamp: 0)
        initial.addTrack(chapters)
        initial.metadata.addItem(MP42MetadataItem(identifier: MP42MetadataKeyName, value: "Fixture" as NSString, dataType: .string, extendedLanguageTag: nil))
        initial.metadata.setFreeformString("retained", name: "AUDIT_FIELD")
        _ = try ProtectedMediaSave.save(initial, to: source, options: [:], confirmOverwrite: { true })
        let sourceBytes = try Data(contentsOf: source)
        let sourceSamples = try samples(source)
        let subtitleSamples = try samples(source, trackIndex: 1)
        let original = try MP42File(url: URL(fileURLWithPath: source.path))
        let item = QueueItem(mp4: original, destURL: URL(fileURLWithPath: source.path), attributes: [:])
        item.destURL = output
        let preferences = QueueMetadataPreferencesSnapshot.current
        item.setMetadataPreferencesSnapshot(.init(movieResultMap: preferences.movieResultMap,
            tvShowResultMap: preferences.tvShowResultMap, keepEmptyAnnotations: preferences.keepEmptyAnnotations,
            overwriteExistingAnnotations: preferences.overwriteExistingAnnotations,
            addOriginalHash: false, addOriginalFilename: false))
        item.configureSubtitleSavePolicy(.init(mainLanguage: "en", languages: ["en"],
            removeAll: false, removeUnselected: false, searchLocalFiles: false, useVobSub: false))
        try item.process(confirmHomeVideo: { _ in true }, confirmOverwrite: { _, _ in true })
        let saved = try MP42File(url: output)
        #expect(saved.tracks.map(\.format) == original.tracks.map(\.format))
        #expect(saved.tracks.map(\.name) == original.tracks.map(\.name))
        #expect(saved.tracks.map(\.language) == original.tracks.map(\.language))
        #expect(saved.tracks.map(\.isEnabled) == original.tracks.map(\.isEnabled))
        #expect(saved.chapters?.chapters.map(\.title) == original.chapters?.chapters.map(\.title))
        #expect(saved.chapters?.chapters.map(\.timestamp) == original.chapters?.chapters.map(\.timestamp))
        #expect(saved.metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyName).first?.stringValue == "Fixture")
        #expect(saved.metadata.freeformStrings(name: "AUDIT_FIELD") == ["retained"])
        #expect(try samples(output) == sourceSamples)
        #expect(try samples(output, trackIndex: 1) == subtitleSamples)
        #expect(try Data(contentsOf: source) == sourceBytes)
    }

    @Test("Color, HDR descriptors, language and custom characteristics survive save/archive/remux without changing video samples")
    func roundTrip() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("source.mp4")
        let output = root.appendingPathComponent("remux.mp4")
        try await makeVideo(source)
        let before = try samples(source)
        let file = try MP42File(url: source)
        let video = try #require(file.tracks.first as? MP42VideoTrack)
        // Synthetic container descriptors test persistence, not encoded HDR imagery.
        video.colorPrimaries = 9
        video.transferCharacteristics = 16
        video.matrixCoefficients = 9
        video.colorRange = 1
        video.coll = MP42ContentLightMetadata(MaxCLL: 1000, MaxFALL: 0)
        var mastering = MP42MasteringDisplayMetadata()
        func rational(_ value: Int32) -> MP42Rational { MP42Rational(num: value, den: 50_000) }
        mastering.display_primaries = ((rational(34_000), rational(16_000)),
                                      (rational(0), rational(34_500)),
                                      (rational(7_500), rational(3_000)))
        mastering.white_point = (rational(15_635), rational(16_450))
        mastering.min_luminance = MP42Rational(num: 0, den: 1)
        mastering.max_luminance = MP42Rational(num: 1000, den: 1)
        mastering.has_primaries = 1
        mastering.has_luminance = 1
        video.mastering = mastering
        video.language = "pt-BR"
        video.mediaCharacteristicTags = ["public.original-content", "org.example.custom-track-tag"]
        _ = try ProtectedMediaSave.save(file, to: source, options: [:], confirmOverwrite: { true })
        #expect(try samples(URL(fileURLWithPath: source.path)) == before)
        let importer = try MP42FileImporter(url: URL(fileURLWithPath: source.path))
        let working = MP42File()
        for track in importer.tracks { working.addTrack(track) }
        let archive = try NSKeyedArchiver.archivedData(withRootObject: working, requiringSecureCoding: true)
        let restored = try #require(try NSKeyedUnarchiver.unarchivedObject(ofClass: MP42File.self, from: archive))
        try restored.write(to: output, options: [:])
        let saved = try MP42File(url: output)
        let result = try #require(saved.tracks.first as? MP42VideoTrack)
        #expect(result.colorPrimaries == 9 && result.transferCharacteristics == 16 && result.matrixCoefficients == 9)
        #expect(result.colorRange == 1)
        #expect(result.coll.MaxCLL == 1000 && result.coll.MaxFALL == 0)
        #expect(result.mastering.has_primaries == 1 && result.mastering.has_luminance == 1)
        #expect(result.mastering.min_luminance.num == 0)
        #expect(result.language == "pt-BR")
        #expect(result.mediaCharacteristicTags == ["public.original-content", "org.example.custom-track-tag"])
        #expect(try samples(output) == before)
    }
}


@Suite("AAC channel layout metadata", .serialized)
struct AACChannelLayoutTests {
    @Test("Explicit mono/stereo AAC configurations reopen with their defined layout")
    func explicitLayouts() throws {
        for (config, channels, layout) in [(UInt8(0x08), 1, kAudioChannelLayoutTag_Mono), (UInt8(0x10), 2, kAudioChannelLayoutTag_Stereo)] {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
            defer { try? FileManager.default.removeItem(at: url) }
            let handle = try #require(MP4Create(url.path, 0))
            let id = MP4AddAudioTrack(handle, 44_100, 1024, 0x40)
            try #require(id != 0)
            let cookie = Data([0x12, config])
            let stored = cookie.withUnsafeBytes { buffer in
                MP4SetTrackESConfiguration(handle, id, buffer.baseAddress?.assumingMemoryBound(to: UInt8.self), UInt32(cookie.count))
            }
            MP4Close(handle, 0)
            try #require(stored)
            let file = try MP42File(url: url)
            let audio = try #require(file.tracks.first as? MP42AudioTrack)
            #expect(audio.channels == channels)
            #expect(audio.channelLayoutTag == layout)
        }
    }
}

@Suite("Subtitle source preferences")
struct SubtitleSourcePreferenceTests {
    private func bitmap(_ language: String = "en") -> MP42SubtitleTrack {
        let track = MP42SubtitleTrack()
        track.setValue(NSNumber(value: kMP42SubtitleCodecType_VobSub), forKey: "format")
        track.language = language
        return track
    }

    @Test("VobSub OCR can be disabled and changes can be undone without duplicate tracks")
    func reversibleOCR() throws {
        let file = MP42File()
        let original = bitmap()
        original.isEnabled = true
        SubtitleFormatPolicy.addSourceTracks([original], to: file)
        var policy = SubtitleSavePolicy(mainLanguage: "en", languages: ["en"], removeAll: false,
                                        removeUnselected: false, useVobSub: false)
        try file.applyQueueSubtitles([], policy: policy)
        #expect(file.tracks.count == 1)
        #expect(original.conversionSettings == nil)

        policy.useVobSub = true
        try file.applyQueueSubtitles([], policy: policy)
        #expect(file.tracks.count == 2)
        #expect(file.tracks.filter { $0.conversionSettings != nil }.count == 1)
        try file.applyQueueSubtitles([], policy: policy)
        #expect(file.tracks.count == 2)

        policy.keepVobSub = false
        try file.applyQueueSubtitles([], policy: policy)
        #expect(file.tracks.count == 1)
        #expect(file.tracks.first !== original)
        #expect(file.tracks.first?.conversionSettings != nil)

        policy.useVobSub = false
        try file.applyQueueSubtitles([], policy: policy)
        #expect(file.tracks.count == 1)
        #expect(file.tracks.first === original)
        #expect(original.isEnabled)
    }

    @Test("Existing text and unselected bitmap languages do not trigger OCR")
    func onlyMissingSelectedLanguages() throws {
        let file = MP42File()
        let text = MP42SubtitleTrack()
        text.setValue(NSNumber(value: kMP42SubtitleCodecType_3GText), forKey: "format")
        text.language = "en"
        SubtitleFormatPolicy.addSourceTracks([bitmap(), bitmap("fr"), text], to: file)
        let policy = SubtitleSavePolicy(mainLanguage: "en", languages: ["en"], removeAll: false, removeUnselected: false)
        try file.applyQueueSubtitles([], policy: policy)
        #expect(file.tracks.count == 3)
        #expect(file.tracks.allSatisfy { $0.conversionSettings == nil })
    }

    @Test("Disabled local search imports nothing even when matching files exist")
    func localSearchDisabled() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("1\n00:00:01,000 --> 00:00:02,000\nHello\n\n".utf8)
            .write(to: root.appendingPathComponent("Example.en.srt"))
        let item = QueueItem(fileURL: root.appendingPathComponent("Example.mkv"),
                             destination: root.appendingPathComponent("Example.mp4"))
        let file = MP42File()
        item.mp4File = file
        item.configureSubtitleSavePolicy(.init(mainLanguage: "en", languages: ["en"], removeAll: false,
                                               removeUnselected: false, searchLocalFiles: false))
        #expect(!QueueSubtitlesAction().runAction(item))
        #expect(file.tracks.isEmpty)
        #expect(item.missingSubtitleLanguages == ["en"])
    }

    @Test("VobSub covers missing languages only when OCR is enabled")
    func bitmapCoverage() {
        let sources = [SubtitleSourceSummary(format: kMP42SubtitleCodecType_VobSub, language: "en")]
        var policy = SubtitleSavePolicy(mainLanguage: "en", languages: ["en"], removeAll: false, removeUnselected: false)
        #expect(SubtitleSourceSummary.missingLanguages(selected: ["en"], sources: sources, policy: policy, added: []).isEmpty)
        policy.useVobSub = false
        #expect(SubtitleSourceSummary.missingLanguages(selected: ["en"], sources: sources, policy: policy, added: []) == ["en"])
    }

    @Test("Older queued policies retain source behavior")
    func legacyPolicy() throws {
        let data = Data(#"{"mainLanguage":"en","languages":["en"],"removeAll":false,"removeUnselected":false}"#.utf8)
        let policy = try JSONDecoder().decode(SubtitleSavePolicy.self, from: data)
        #expect(policy.searchLocalFiles && policy.useVobSub && policy.keepVobSub)
    }
}

extension SubtitleSourcePreferenceTests {
    @Test("Turning local search off removes staged sidecars while retaining embedded tracks")
    func disableStagedLocalSearch() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let movie = root.appendingPathComponent("Example.mkv")
        try Data().write(to: movie)
        try Data("1\n00:00:01,000 --> 00:00:02,000\nBonjour\n\n".utf8)
            .write(to: root.appendingPathComponent("Example.fr.srt"))
        let item = QueueItem(fileURL: movie, destination: root.appendingPathComponent("Example.mp4"))
        let file = MP42File()
        let embedded = MP42SubtitleTrack()
        embedded.language = "en"
        file.addTrack(embedded)
        item.mp4File = file
        item.recordSubtitleSources([embedded])
        var policy = SubtitleSavePolicy(mainLanguage: "en", languages: ["en", "fr"], removeAll: false, removeUnselected: false)
        item.configureSubtitleSavePolicy(policy)
        #expect(QueueSubtitlesAction().runAction(item))
        try file.applyQueueSubtitles([], policy: policy)
        #expect(file.tracks.count == 2)
        policy.searchLocalFiles = false
        try item.refreshSubtitleSettings(policy, cancellation: SubtitleWorkCancellation())
        #expect(file.tracks.count == 1)
        #expect(file.tracks.first === embedded)
        #expect(item.missingSubtitleLanguages == ["fr"])
    }

    @Test("Disabled VobSub OCR allows online text selections for the same language")
    func onlineFallbackWithoutOCR() {
        let item = QueueItem(fileURL: URL(fileURLWithPath: "/Example.mkv"),
                             destination: URL(fileURLWithPath: "/Example.mp4"))
        item.recordSubtitleSources([bitmap()])
        item.configureSubtitleSavePolicy(.init(mainLanguage: "en", languages: ["en"], removeAll: false,
                                               removeUnselected: false, useVobSub: false))
        item.addPendingSubtitle(.init(id: UUID(), data: Data(), format: "srt", language: "en", title: "English"))
        item.discardRedundantSubtitleDownloads()
        #expect(item.pendingSubtitles.count == 1)
        #expect(item.missingSubtitleLanguages.isEmpty)
    }

    @Test("OCR originals remain recoverable after queue archiving")
    func archivedOCRRestoration() throws {
        let item = QueueItem(fileURL: URL(fileURLWithPath: "/Example.mkv"),
                             destination: URL(fileURLWithPath: "/Example.mp4"))
        let file = MP42File()
        let original = bitmap()
        SubtitleFormatPolicy.addSourceTracks([original], to: file)
        var policy = SubtitleSavePolicy(mainLanguage: "en", languages: ["en"], removeAll: false,
                                        removeUnselected: false, keepVobSub: false)
        item.mp4File = file
        item.recordSubtitleSources([original])
        item.configureSubtitleSavePolicy(policy)
        try file.applyQueueSubtitles([], policy: policy)
        let data = try NSKeyedArchiver.archivedData(withRootObject: item, requiringSecureCoding: true)
        let decoded = try NSKeyedUnarchiver.unarchivedObject(ofClass: QueueItem.self, from: data)
        let restored = try #require(decoded)
        let restoredFile = try #require(restored.mp4File)
        policy.useVobSub = false
        try restoredFile.applyQueueSubtitles([], policy: policy)
        #expect(restoredFile.tracks.count == 1)
        #expect(restoredFile.tracks.first?.format == kMP42SubtitleCodecType_VobSub)
        #expect(restoredFile.tracks.first?.conversionSettings == nil)
    }
}

extension SubtitleSourcePreferenceTests {
    @Test("Remove all VobSub overrides keep-originals without deleting OCR or existing text",
          arguments: [false, true])
    func removeAllVobSub(_ useOCR: Bool) throws {
        let file = MP42File()
        let english = bitmap("en")
        let french = bitmap("fr")
        let text = MP42SubtitleTrack()
        text.setValue(NSNumber(value: kMP42SubtitleCodecType_3GText), forKey: "format")
        text.language = "es"
        SubtitleFormatPolicy.addSourceTracks([english, french, text], to: file)
        var policy = SubtitleSavePolicy(mainLanguage: "en", languages: ["en", "es"],
                                        removeAll: false, removeUnselected: false,
                                        useVobSub: useOCR, keepVobSub: true, removeAllVobSub: true)
        try file.applyQueueSubtitles([], policy: policy)
        #expect(file.tracks.contains { $0 === text })
        #expect(!file.tracks.contains { $0 === english || $0 === french })
        #expect(file.tracks.count == (useOCR ? 2 : 1))
        #expect(file.tracks.filter { $0.conversionSettings != nil }.count == (useOCR ? 1 : 0))
        try file.applyQueueSubtitles([], policy: policy)
        #expect(file.tracks.count == (useOCR ? 2 : 1))

        policy.removeAllVobSub = false
        try file.applyQueueSubtitles([], policy: policy)
        #expect(file.tracks.contains { $0 === english })
        #expect(file.tracks.contains { $0 === french })
        #expect(file.tracks.count == (useOCR ? 4 : 3))
    }

    @Test("Remove-all VobSub backups survive queue archiving")
    func archivedVobSubRemoval() throws {
        let item = QueueItem(fileURL: URL(fileURLWithPath: "/Example.mkv"),
                             destination: URL(fileURLWithPath: "/Example.mp4"))
        let file = MP42File()
        let original = bitmap()
        SubtitleFormatPolicy.addSourceTracks([original], to: file)
        var policy = SubtitleSavePolicy(mainLanguage: "en", languages: ["en"], removeAll: false,
                                        removeUnselected: false, useVobSub: false, removeAllVobSub: true)
        item.mp4File = file
        item.recordSubtitleSources([original])
        item.configureSubtitleSavePolicy(policy)
        try file.applyQueueSubtitles([], policy: policy)
        #expect(file.tracks.isEmpty)
        let data = try NSKeyedArchiver.archivedData(withRootObject: item, requiringSecureCoding: true)
        let decoded = try NSKeyedUnarchiver.unarchivedObject(ofClass: QueueItem.self, from: data)
        let restored = try #require(decoded)
        let restoredFile = try #require(restored.mp4File)
        #expect(restored.subtitleSavePolicy?.removeAllVobSub == true)
        policy.removeAllVobSub = false
        try restoredFile.applyQueueSubtitles([], policy: policy)
        #expect(restoredFile.tracks.count == 1)
        #expect(restoredFile.tracks.first?.format == kMP42SubtitleCodecType_VobSub)
    }
}

@Suite("Original file metadata preferences")
struct OriginalFileMetadataPreferenceTests {
    private func configureIdentityPreferences(_ item: QueueItem, addHash: Bool, addFilename: Bool) {
        let current = QueueMetadataPreferencesSnapshot.current
        item.setMetadataPreferencesSnapshot(QueueMetadataPreferencesSnapshot(
            movieResultMap: current.movieResultMap,
            tvShowResultMap: current.tvShowResultMap,
            keepEmptyAnnotations: current.keepEmptyAnnotations,
            overwriteExistingAnnotations: current.overwriteExistingAnnotations,
            addOriginalHash: addHash,
            addOriginalFilename: addFilename
        ))
    }

    @Test("Hash and filename additions are independently controlled",
          arguments: [(false, false), (true, false), (false, true), (true, true)])
    func additionSwitches(_ flags: (Bool, Bool)) {
        let item = QueueItem(fileURL: URL(fileURLWithPath: "/Original.Release.mkv"),
                             destination: URL(fileURLWithPath: "/Renamed.mp4"))
        let file = MP42File()
        item.mp4File = file
        item.cacheSubtitleFileHash(metadata: file.metadata, calculate: { _ in "0123456789abcdef" })
        configureIdentityPreferences(item, addHash: flags.0, addFilename: flags.1)
        item.stageOriginalFileIdentity()
        MooverReleaseMetadata.apply(to: file.metadata, sourceURL: item.fileURL, addOriginalFilename: flags.1)
        #expect(file.metadata.freeformStrings(name: "ORIGINAL_HASH") == (flags.0 ? ["0123456789abcdef"] : []))
        #expect(file.metadata.freeformStrings(name: "ORIGINAL_FILENAME") == (flags.1 ? ["Original.Release.mkv"] : []))
    }

    @Test("Existing original identity survives clear even when additions are disabled")
    func preserveOriginalIdentity() {
        let item = QueueItem(fileURL: URL(fileURLWithPath: "/Renamed.mp4"),
                             destination: URL(fileURLWithPath: "/Again.mp4"))
        let file = MP42File()
        item.mp4File = file
        file.metadata.setFreeformString("fedcba9876543210", name: "ORIGINAL_HASH")
        file.metadata.setFreeformString("Original.mkv", name: "ORIGINAL_FILENAME")
        var calculations = 0
        item.cacheSubtitleFileHash(metadata: file.metadata, calculate: { _ in
            calculations += 1
            return "0123456789abcdef"
        })
        configureIdentityPreferences(item, addHash: true, addFilename: true)
        item.stageOriginalFileIdentity()
        #expect(calculations == 0)
        #expect(QueueClearExistingMetadataAction().runAction(item))
        configureIdentityPreferences(item, addHash: false, addFilename: false)
        item.stageOriginalFileIdentity()
        #expect(file.metadata.freeformStrings(name: "ORIGINAL_HASH") == ["fedcba9876543210"])
        #expect(file.metadata.freeformStrings(name: "ORIGINAL_FILENAME") == ["Original.mkv"])
        #expect(item.subtitleLookupFilename == "Original.mkv")
    }

    @Test("Empty and binary original identity entries are not replaced")
    func preserveOpaqueValues() {
        let item = QueueItem(fileURL: URL(fileURLWithPath: "/Renamed.mp4"),
                             destination: URL(fileURLWithPath: "/Again.mp4"))
        let file = MP42File()
        item.mp4File = file
        file.metadata.setFreeformValues([MP42FreeformValue(data: Data([1, 2]), typeCode: 0, typeSetIdentifier: 0, locale: 0)],
                                       forNamespace: "com.moover", name: "ORIGINAL_HASH")
        file.metadata.setFreeformString("", name: "ORIGINAL_FILENAME")
        item.cacheSubtitleFileHash(metadata: file.metadata, calculate: { _ in "0123456789abcdef" })
        configureIdentityPreferences(item, addHash: true, addFilename: true)
        item.stageOriginalFileIdentity()
        #expect(file.metadata.freeformStrings(name: "ORIGINAL_FILENAME") == [""])
        #expect(file.metadata.freeformItems(forNamespace: "com.moover", name: "ORIGINAL_HASH").first?.values.first?.data == Data([1, 2]))
    }
}
