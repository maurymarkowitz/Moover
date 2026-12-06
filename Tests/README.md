# Parser regression tests

Run **Product → Test** (⌘U) with the **Moover** scheme in Xcode. The `MooverTests` target uses Swift Testing and imports the actual app implementation with `@testable import Moover`.

From the repository root, the equivalent command is:

```sh
xcodebuild test -project Moover.xcodeproj -scheme Moover -destination 'platform=macOS'
```

The tests cover local filename parsing/ranking, queue candidate enrichment, subtitle coverage/status text, recursive sidecar discovery, and subtitle working-file retention/restoration, settings refresh, cancellation, and interrupted-import rollback. A stalled HTTP cancellation test uses an intercepted URLSession request and makes no external network connection. They do not use network providers, Apple Intelligence, or user media files. File-based subtitle tests create disposable fixtures in the temporary directory; no video downloads are required.

The scheme sets `MOOVER_PARSER_REGRESSION=1` for the hosted test launch. AppDelegate then avoids normal queue restoration, startup lookups, preference registration, log clearing, document opening, and queue/preferences saving. Normal app launches do not set this variable.

## Add a case

Add a named `ParserFixture` in `ParserFixtures.swift` with an absolute virtual path, the expected identity fields, and optionally a confidence level. Use `.ranked` for the winning candidate across both parsers, `.rules` or `.regex` for a parser-specific expectation. A missing optional year/season/episode is asserted to remain absent; it is not ignored.

Use intended outcomes rather than copying a wrong parser result into the expected data. Known defects are wrapped in Swift Testing's `withKnownIssue`, so they remain visible in results. An unexpected pass is reported when a fix makes the known-issue annotation obsolete. Remove that annotation after confirming the fix. These annotations do not mean those bugs are fixed.

Initial known issues:

- `4k77` release names are incorrectly treated as high-confidence episode identities. They must remain uncertain until other evidence identifies the movie.
- The rules parser removes `Part 6` from `Leonard Part 6` and outranks the intact regex result.
- A generic `/TV/` parent folder replaces the title in `S1.03.Ispytaniya.mkv` with `TV`.

The large parser comparison tools and reports remain useful for upstream GuessIt parity. This small suite protects selected real regressions and uncertainty expectations; it does not claim complete GuessIt coverage or test catalog identity.
