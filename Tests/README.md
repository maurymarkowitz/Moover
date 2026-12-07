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

- The rules parser removes `Part 6` from `Leonard Part 6` and outranks the intact regex result.
- A generic `/TV/` parent folder replaces the title in `S1.03.Ispytaniya.mkv` with `TV`.

The large parser comparison tools and reports remain useful for upstream GuessIt parity. This small suite protects selected real regressions and uncertainty expectations; it does not claim complete GuessIt coverage or test catalog identity.


## Generic metadata regression coverage

`FreeformMetadataTests` uses temporary MP4 outputs (and a tiny generated subtitle track for the credit-clearing fixture). It verifies repeated/unknown freeforms, typed binary bytes, Unicode/NUL, multiple/empty data elements, namespace separation, type-set/locale, copy/merge/undo, queue coding, source import/new output, removal/protected save, unknown movie-credit members and failure preserving existing output. No live media or provider requests are used. Latest full suite: 76 cases, 72 passed, four known parser failures.


`QuickTimeSourceMetadataTests` verifies official ©src/©fmt placement, international-text lengths/languages, Unicode/NUL, import/archive/protected save, localized-record edit/clear/undo, unrelated udta/freeforms, encoded sample preservation via mp4v2, and oversized-text failure without replacement. Fixtures are generated temporary media; no real files are modified. Latest suite: 79 tests, 75 passed, four known parser failures. Reopen tests use fresh path URLs after replacement to avoid cached file-reference identities.


`ReleaseMetadataTests` checks agreed release keys/provenance, existing-value precedence (empty, binary and false values included), ambiguity/missing fields, original filenames after renaming, queue preparation/restoration, manual removals, explicit clear/reseed and actual saved output. Current full suite: 83 tests, 79 passed, four existing expected parser failures.


`MatroskaMetadataTests` generates small MKV fixtures covering assigned/custom fields, repeated/localized values, target scopes, IMDb/TMDB/TVDB2 normalization, ambiguous identifiers, movie collections, embedded lookup queries and actual MP4 save/reopen. Nested and binary Tag payloads are checked byte-for-byte after saving. Full suite: 89 cases, 85 passed, four existing expected parser failures.


`OriginalSubtitleHashTests` verifies first capture, differing embedded/current hashes, invalid/empty original preservation, clear pre-actions, archived fallback state, remux/save/reopen and subsequent lookup hash/filename. Generated fixtures only. Full suite: 91 cases, 87 passed, four existing expected parser failures.


**UI load/query verification (2026-12-06):** Early embedded-query construction now recognizes a valid ORIGINAL_HASH even without catalog IDs and carries ORIGINAL_FILENAME. Queue hash caching reads embedded metadata before calculating, including calls made before a working MP42File exists. The original filename is cached/archived for that early path. Tests assert zero calculator calls for stored valid hashes and verify the exact OpenSubtitles moviehash and original-filename query parameters without network requests. Full suite: 92 tests, 88 passed, four existing expected parser failures.


`CustomMetadataEditorTests` loads document and settings editor nibs, checks field menus and read-only rows, edits repeated freeforms without changing neighboring typed values, exercises undo and arbitrary-field validation, saves/reloads/edits reusable sets in a temporary directory and verifies editor/queue application plus actual MP4 output. Original hashes are protected; source identity is not transferred by sets. Suite: 95 tests, 91 passed, four existing expected parser failures.


`StandardMetadataRoundTripTests` covers descriptive/TV/sorting/store fields in generated MP4 output and metadata-only updates, 64-bit playlist IDs, partial release dates, repeated cast names, account-kind/compilation/iTunes U true/zero/removal and explicit-versus-derived podcast/iTunes U flags. Raw mp4v2 checks confirm cleared atoms are absent. Suite: 98 tests, 94 passed, four existing expected parser failures.


`QuickTimeImportMetadataTests` builds MOV-branded fixtures with mdta creation/author/artist and indexed typed/localized unknown values, unknown ilst binary data and legacy udta dates/authors. It verifies semantic separation, exact binary source snapshots, archive/remux/save/reopen, edited-field precedence, nonrecursive saves, clearing and set exclusion. Unknown values remain source snapshots, not active native metadata. Suite: 100 cases, 96 passed, four existing expected parser failures.


Track fixtures in `MatroskaMetadataTests` cover BCP 47/legacy languages, source enabled/default/forced states, modern accessibility flags, alternate-group normalization, actual subtitle MP4 save/archive/reopen, raw elng and zero-valued mastering metadata. `VideoTrackMetadataTests` generates two H.264 frames using AVAssetWriter and verifies container color/HDR descriptors, partial MaxCLL/MaxFALL, custom tags and language through metadata-only save and archive/remux while comparing encoded sample bytes. The descriptors are synthetic; no HDR picture-quality claim is made. Full suite: 104 cases, 100 passed, four existing expected parser failures.


`AACChannelLayoutTests` checks explicit mono/stereo AAC configurations reopen with defined layouts instead of unknown. `Tests/Manual/ValidateExternalMedia.swift` is an optional standalone driver for real read-only input files, temporary remuxes, per-track comparisons, source SHA-256 integrity and MP4/M4V compressed-video digests. It records source/output decode failures separately; those are not playback passes. Compile/run instructions are at the top of the driver. Latest suite: 105 cases, 101 passed, four existing expected parser failures. External run results are in Plans 2/Representative Media Validation.md.
