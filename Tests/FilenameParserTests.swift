import Foundation
import Testing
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
