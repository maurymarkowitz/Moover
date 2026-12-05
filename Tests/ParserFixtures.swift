import Foundation
@testable import Moover

struct ParserFixture: Sendable, CustomStringConvertible {
    enum Parser: Sendable { case rules, regex, ranked }

    struct Expected: Sendable {
        let title: String
        let type: ParsedMediaMetadata.MediaType
        var year: Int? = nil
        var season: Int? = nil
        var episode: Int? = nil
        var confidence: ParsedMediaMetadata.Confidence? = nil
    }

    let name: String
    let path: String
    var parser: Parser = .ranked
    let expected: Expected
    var knownIssue: String? = nil

    var description: String { name }

    // Absolute virtual paths keep folder context independent of the checkout directory.
    // No media files need to exist for these local parsers.
    static let cases: [Self] = [
        .init(name: "Movie release noise", path: "/Movies/The.Matrix.1999.1080p.BluRay.x264-GROUP.mkv",
              expected: .init(title: "The Matrix", type: .movie, year: 1999, confidence: .high)),
        .init(name: "A title beginning with a year", path: "/Movies/2001.A.Space.Odyssey.1968.1080p.BluRay.mkv",
              expected: .init(title: "2001 A Space Odyssey", type: .movie, year: 1968, confidence: .medium)),
        .init(name: "Numbers belong to the movie title", path: "/Movies/Leonard.Part.6.1987.1080p.mkv",
              expected: .init(title: "Leonard Part 6", type: .movie, year: 1987),
              knownIssue: "Rules parser treats Part 6 as a release property and outranks the intact regex title."),
        .init(name: "Regex preserves numbers in a title", path: "/Movies/Leonard.Part.6.1987.1080p.mkv", parser: .regex,
              expected: .init(title: "Leonard Part 6", type: .movie, confidence: .medium)),
        .init(name: "Standard TV numbering", path: "/TV/Doctor.Who.S01E02.1080p.WEB-DL.mkv",
              expected: .init(title: "Doctor Who", type: .tv, season: 1, episode: 2, confidence: .high)),
        .init(name: "Regex standard TV numbering", path: "/TV/Doctor.Who.S01E02.1080p.WEB-DL.mkv", parser: .regex,
              expected: .init(title: "Doctor Who", type: .tv, season: 1, episode: 2, confidence: .high)),
        .init(name: "Alternate x numbering wins over regex movie guess", path: "/TV/Show.Name.1x03.mkv",
              expected: .init(title: "Show Name", type: .tv, season: 1, episode: 3, confidence: .high)),
        .init(name: "Episode without an invented season", path: "/TV/Show.Name.E03.mkv",
              expected: .init(title: "Show Name", type: .tv, episode: 3, confidence: .high)),
        .init(name: "Resolution is not episode numbering", path: "/Movies/Movie.Title.2000.1280x720.mkv",
              expected: .init(title: "Movie Title", type: .movie, year: 2000)),
        .init(name: "Accented title", path: "/Movies/Amélie.2001.1080p.mkv",
              expected: .init(title: "Amélie", type: .movie, year: 2001, confidence: .medium)),
        .init(name: "Movie title from parent folder", path: "/Movies/The Matrix (1999)/feature.mkv", parser: .rules,
              expected: .init(title: "The Matrix", type: .movie, confidence: .medium)),
        .init(name: "Series and season from folders", path: "/TV/Doctor Who/Season 2/03.mkv",
              expected: .init(title: "Doctor Who", type: .tv, season: 2, episode: 3, confidence: .high)),
        .init(name: "Dotted episode regression", path: "/S1.03.Ispytaniya.mkv",
              expected: .init(title: "Ispytaniya", type: .tv, season: 1, episode: 3, confidence: .high)),
        .init(name: "Generic TV folder must not replace an episode title", path: "/TV/S1.03.Ispytaniya.mkv",
              expected: .init(title: "Ispytaniya", type: .tv, season: 1, episode: 3, confidence: .high),
              knownIssue: "The generic TV parent directory replaces the parsed title with TV."),
        .init(name: "Filename echo stays uncertain", path: "/Movies/The.Man.Who.Never.Was.1956.1080p.BluRay.x264.mkv",
              expected: .init(title: "The Man Who Never Was", type: .movie, year: 1956, confidence: .medium))
    ]

    static let ambiguousPaths = ["/Movies/4k77.mkv", "/Movies/4K77.2160p.H265.mkv"]
}
