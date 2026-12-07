# Custom metadata review

Reviewed 2026-12-06. This is a source review and proposed design, not an implemented refactor or a verified round-trip guarantee.

The follow-up [Moover Metadata Field Inventory](Moover%20Metadata%20Field%20Inventory.md) defines the requested field scope and verified mapping/status matrix. Its official-Apple-first and `com.moover` fallback policy guides implementation.

## Findings

The main limitation is persistence, not the number of properties on the metadata object. `MP42Metadata` already stores an array of generic `MP42MetadataItem` objects. Adding an arbitrary identifier works in memory, but the file reader/writer has no general mapping from that identifier to a freeform atom's namespace and name.

| Area | Current behavior | Consequence |
| --- | --- | --- |
| Generic items | Identifier, value, type, optional extended language tag; copying, secure coding and undo already exist | Reuse standard metadata rather than replacing it |
| Identity | `addMetadataItem:` replaces an existing item with the same identifier, except artwork | Repeated values and localized variants cannot be preserved as separate items |
| Freeform reading | Hardcoded `com.apple.iTunes` names: ratings, movie credits, SUBTITLE, LANGUAGE, ASIN, ABRIDGED, IMDB, TMDB, TVDB | Other namespaces/names never enter the working document |
| Freeform writing | Selected fields are removed/recreated, generally as one UTF-8 data element | Cannot represent arbitrary binary/type/locale or repeated data elements |
| Binary archives | Item type includes Data, but `initWithCoder:` does not allow `NSData` when decoding the value | Existing generic item coding is insufficient for binary custom values |
| Metadata copies | Copy uses merge, whose identity is the identifier | Adding repeat support only to the reader would still lose values during copying/merging |
| Movie credits | `iTunMOVI` writer starts from the destination plist and updates known members | Unknown plist members may survive an update to that destination; they are not represented in the source model for a new-file remux |
| Save | `MP42File` writes metadata before closing its private handle; new outputs are created with `MP4CreateEx` | Unknown atoms cannot be assumed to follow media tracks into a fresh output |
| Queue | Archives the working `MP42File`; protected saving creates another archived copy | Custom data must survive both archives, not just remain attached to the original object |
| Release model | `MooverReleaseMetadata` describes string values/provenance/schema/original filename, but has no current disk reader/writer or callers | Reuse its semantics, not a claim that these values already persist |

Unknown freeforms may remain untouched in an existing destination, but that is not a preservation contract. Test metadata-only updates separately from new-file/remux output.

Source anchors: `MP42Foundation/MP42/MP42Metadata.m` (`addMetadataItem:`, `mergeMetadata:overwrite:`, `readMetaDataFromFileHandle:`, `writeMetadataWithFileHandle:`, secure coding/copy); `MP42MetadataItem.h/.m`; `MP42Metadata+Private.h`; `MP42File.m`; `Classes/MP42FileAdditions.swift` (`ProtectedMediaSave`); `Classes/QueueItem.swift` (coding); `Classes/Parsers/MetadataParser.swift` (release model).

## Alternatives, from least framework impact

1. **Entirely app-side additions and file adapter.** Keep an app-owned collection on the working file, explicitly copy/archive it with queue and protected-save state, enumerate source freeforms through mp4v2, then patch the staged output after the framework closes it and before validation/replacement. The project already exposes mp4v2 through the `CMP42` module/include path; actual symbol availability/linking needs verification. This can avoid original framework edits. Its cost is coordinating every open/import/copy/save path, editor undo and direct document saves. A Swift extension alone does not automatically intercept framework copying or secure coding. Do not use method swizzling or write directly to the final destination.
2. **Minimal generic framework support, with app-side additions — recommended.** Add a small generic freeform value/item representation and collection to metadata; integrate enumeration, writing, copy/merge and secure coding at the existing framework boundaries. Keep Moover field names, convenience setters, provenance and UI in `MP42MetadataAdditions`. This changes the framework, but makes preservation part of its normal document lifecycle rather than requiring an extra save pass. No dedicated property or disk branch per new field.
3. **Replace the whole metadata collection.** Unify standard, freeform and track-scoped metadata under a new model. Most intrusive; unnecessary for the initial requirement. Retain the existing standard-item interface and specialized rating/credits support instead.

Option 2 is a recommendation for implementation, not a decision to edit the framework during this review. If zero original-framework changes is required, option 1 is feasible subject to the integration/linking checks above.

## Smallest adequate collection

| Representation | Assessment |
| --- | --- |
| Dictionary of tuples | Convenient for a few text fields, but awkward to version/code and extend; a scalar value loses repeated items |
| Dictionary of small objects | Good convenience API if each namespace/name maps to an array; dictionary alone loses original item ordering |
| Ordered array of small items with a namespace/name index | Recommended backing storage; retains repeated atom occurrences and data-element order, with dictionary-like lookup/set convenience |

Proposed shape: `FreeformItem(namespace, name, values: [FreeformValue])`; each value retains raw bytes, raw type code, type-set identifier and locale. Keep repeated items as repeated items, rather than flattening them into a single data list. Add safe UTF-8 text conveniences; retain undecodable/binary values unchanged. This follows the structures already exposed by `itmf_generic.h` without exposing C allocation details to app code.

Use a structured namespace/name key, not an ambiguous concatenated string. Start with movie/file-level `ilst` freeforms only. Track scope is a separate capability and must not be silently flattened. The raw iTMF locale field is not interchangeable with a BCP 47 tag; do not claim localized freeform support until its encoding is established. Standard track languages continue through MP42's existing language paths.

Define distinct operations: append (preserve repeats), replace all values for an owned key, remove key, and preserve untouched. An empty string is a legitimate generic value; use explicit removal. The older release plan's “empty removes” rule can remain an app convenience for owned release fields, not a lossless storage rule.

Known iTunes keys must have one writer. Keep existing rating and credits editors as semantic views; reconcile them with raw items before writing so stale raw values cannot overwrite edits. Unknown `iTunMOVI` members need source-side preservation on remux, not only destination-side merging. Preserve IMDB/TMDB/TVDB's current names and namespace for compatibility. Move their hardcoded disk handling behind the generic bridge while retaining existing lookup identifiers as views.

Use the previously proposed `com.moover` namespace for new release keys, with a schema version. Keep provenance in the release model or a documented companion entry; do not convert measured codec facts into filename guesses. No current persisted Moover release values were found to migrate, but preserve unrecognized keys when reading future/other versions.

## Standard-field and MKV coverage

The MP4 writer already covers most common descriptive fields. Adding another freeform copy of each would create conflicting sources of truth. Import mapping, precedence and preservation need more work than new standard atom setters.

| Source/group | Existing destination/support | Review action |
| --- | --- | --- |
| Title, subtitle, album, artist, composer, genre, comments, release date | Existing MP42 standard items and MP4Tags writer | Reuse; distinguish episode title from series title |
| TV series/season/episode/episode ID/network; descriptions | Standard TV/description writers already exist | MKV maps collection title, season PART_NUMBER and episode PART_NUMBER; define target precedence and do not derive TV identity from unrelated audio numbering |
| MKV album artist, performer, original artist, encoded-by, publisher/credits | Several standard destination writers already exist, but MKV simpleMap is incomplete | Add semantically equivalent import mappings after fixture review; do not create custom fields where these destinations suffice |
| Cast/director/producer/writers/studio | Existing credit items and iTunMOVI support; MKV maps several roles | Retain repeated people instead of last-value replacement; distinguish song producer from movie producer |
| MKV DIRECTOR_OF_PHOTOGRAPHY | Currently mapped to Art Director | Different roles: preserve separately; do not label cinematography as art direction |
| IMDb/TMDB/TVDB IDs | Existing selected iTunes freeforms; online metadata populates supported IDs | MKV simpleMap does not include IDs; add generic preservation and known-ID mapping with normalization |
| MKV keywords, copyright, lyrics, BPM, encoder | Existing mappings/writers | Retain repeated values and date precision; do not split people arbitrarily on commas |
| Artwork | Existing cover-art collection and MKV image attachments | Validate role/selection and multiple images separately from generic binary metadata |
| HD classification, encoding tool | Standard writer exists; technical collector reads values | Expose supported metadata as needed; HD classification is not the measured pixel dimensions |
| QuickTime mdta/user-data | AVF importer maps selected descriptive fields into MP42 items | Unknown keys, camera/location/accessibility descriptions and localized/repeated metadata are not comprehensively carried through; preserve or explicitly report unsupported, rather than claiming all QuickTime metadata is supported |
| Track languages, accessibility, forced/default behavior | Track properties and MediaTagsController already exist | Keep these at track scope; audit MKV flag-to-track mappings with fixtures rather than putting flags in file freeforms |
| Codec/dimensions/aspect/aperture/color/HDR/Dolby Vision | Track reader/writer support varies by importer; technical collector has a partial inventory | Preserve valid track properties during remux; never synthesize structural atoms from release strings |
| Source/edition/release group/original filename/provenance | No equivalent existing standard writer established in this review | Use owned namespaced entries and the release model; share them with filename formatting |
| Account kind and compilation flags | Account kind is read but has no corresponding setter in this writer; compilation setter is conditional without a clearing branch | Investigate read/write asymmetry with fixtures; never invent account/store values to fill fields |
| Podcast flag | Writer sets it from media kind, then sets/clears it again from the explicit Podcast item | Define one precedence rule and test it |

MKV importer currently examines only the first target, maps selected names and stores values through the single-identifier collection. It does not carry tag language/default/nested/binary structure through this mapping. Matroska explicitly allows repeated tags and target-dependent meanings, so last-value replacement is not a lossless import strategy. See the [Matroska tagging specification](https://www.matroska.org/technical/tagging.html). File/track scope and original tag structure should survive in a preservation record when no safe MP4 semantic mapping exists; an MP4 freeform copy is not native MKV round-tripping.

Apple documents separate [metadata key spaces](https://developer.apple.com/documentation/avfoundation/avmetadatakeyspace) and [track media characteristics](https://developer.apple.com/documentation/avfoundation/avmediacharacteristic). Standard iTunes metadata, QuickTime mdta/user data and track characteristics require separate coverage checks; support for one does not imply the others.

## Proposed implementation sequence and verification

1. Implement generic file-level preservation and text conveniences; retain specialized standard metadata APIs. Verify unknown namespace/name, duplicate items, multiple data elements, Unicode, embedded NUL, binary bytes and unrecognized type codes.
2. Integrate copy, merge, undo, archive/restore, queue editor and protected save. Test both untouched values and explicit replacement/removal, metadata clearing policy, failed/cancelled saves and reopens. Decide whether “clear metadata” removes unknown entries and describe that policy explicitly.
3. Migrate the hardcoded simple freeform writers and reconcile ratings/credits without duplicate ownership. Add old-file compatibility fixtures.
4. Expand MKV mappings and fix inaccurate roles/target precedence. Test repeated/localized people, series versus episode titles, identifiers and missing values. Check the parser library exposes the needed tag structure before promising full MKV preservation.
5. Audit remaining standard fields with real source/output fixtures and a read/write coverage table. Separate metadata-only MP4 updates, new MP4 output, MKV imports and MOV imports. The current review establishes source-level support, not runtime preservation.

Reconciliation: the technical/release plan's generic freeform reading and Stage 4 remain open; this document supplies their design review. Its early “not returned” collector table is historical and superseded by its later progress/status sections. The output filename plan should consume the existing technical/release records and provenance, not invent another metadata store. No codec facts, output naming behavior or existing framework code were changed by this review.


## Implementation follow-up — 2026-12-06

The minimal framework approach is now implemented for **unknown file-level iTunes freeforms**. `MP42FreeformItem` / `MP42FreeformValue` are declared in `MP42Metadata.h`; their implementation and generic read/write/copy/archive integration live in `MP42Metadata.m`. The property is `namespaceName` because `namespace` is reserved in Objective-C++. `freeformItems` preserves original item/data-element order and repeated keys. Structured namespace/name arrays track owned/removed keys without delimiter collisions. This uses linear filtering for small collections rather than adding a cache/index that can become stale.

`MP42AVFImporter` reads source freeforms through the existing mp4v2 reader so they enter the normal working metadata, rather than relying on the destination retaining source atoms. `MP42File` propagates generic write failure. Unknown movie-info plist members are carried separately through copy/archive/import; known credit fields still use their existing semantic writer. Existing IDs/rating/credits and selected legacy iTunes keys are excluded from the public raw collection; attempts to write those keys through the generic API are rejected, avoiding competing owners. Their field-specific disk adapters are retained for compatibility in this step.

The Moover extension in `Classes/MP42FileAdditions.swift` provides:

```swift
file.metadata.setFreeformString("Director's Cut", name: "EDITION")
let editions = file.metadata.freeformStrings(name: "EDITION")
file.metadata.setFreeformString(nil, name: "EDITION") // explicit removal
```

The default namespace is `com.moover`; callers may pass an existing namespace explicitly. Empty strings remain values. Full raw items are available for binary, repeated and multi-element data. Generic Clear Metadata clears custom entries and preserved unknown movie-info members. NSData is now allowed by the existing metadata-item archive decoder as well.

Regression validation covers UTF-8/Unicode/NUL, binary and unknown type codes, nonzero type-set/locale, multiple/empty data lists, repeated namespace/name keys, copy/merge/undo, queue archives, source import and new-file MP4 output, removal after archive and protected save, unknown movie-info members, and failure without replacing existing output. Latest run: 76 tests, 72 pass, four existing expected parser failures; build succeeds.

Remaining: wire the requested field inventory into extraction/UI, support official QuickTime `udta` source/format atoms, add assigned/custom MKV ingestion, and broaden representative media/metadata-only fixtures. This is not arbitrary `mdta`, track-scoped metadata, or a promise to preserve malformed known iTunes atoms byte-for-byte. The codec and filename-formatting models remain separate.


### Official source/format follow-up — 2026-12-06

Official QuickTime `udta` Original Source/Original Format support is now implemented separately from the generic freeform collection. See the field inventory's implementation section for language-record handling, bounded atom bridge, preservation and limits. These fields are registered for existing metadata editors and imports; automatic filename-derived assignment remains open. Validation: build passes; 79 tests, 75 passed and four existing expected parser failures.


### Release-field capture follow-up — 2026-12-06

Queue preparation now fills original filename and available filename release hints using the existing generic collection and official ©src mapping. Existing values win; provenance/schema distinguish filename evidence from embedded/measured data. Original Format, Encoded By, missing boolean states and release status are not guessed. See the inventory for exact keys, lifecycle and remaining MKV/UI work. Validation: 83 tests, 79 pass and four existing expected parser failures.


## MKV tags and identifiers — 2026-12-06

Implemented in MP42MkvImporter with generated MKV-to-MP4 regression fixtures. Original source/format, encoded-by, encoder, encoding settings and requested custom release fields import into their standard/custom destinations. Existing ORIGINAL_HASH text passes through unchanged; capturing the queue hash and reusing it in later lookups remain pending. Embedded values carry matroskaImporter provenance and take precedence over filename hints.

All targets are inspected before promoting tags to file metadata. Movie/episode, season and collection scopes remain distinct; movie collections do not automatically become TV shows. Repeated credit names are retained without splitting commas. Art Director and Director of Photography are separate roles. Default/localized text selection prefers the user's languages while retaining alternatives.

IMDb values are validated and normalized. Typed TMDB movie/N and tv/N values use the existing MP4 ID key plus com.moover:TMDB_MEDIA_TYPE. TVDB2 series/N, episodes/N and movies/N populate separate TVDB_SERIES_ID, TVDB_EPISODE_ID and TVDB_MOVIE_ID fields; only series IDs enter the existing TVDB lookup key. Ambiguous legacy episode-level TVDB values and conflicting or malformed identifiers remain preserved source data rather than guessed lookup IDs. See the [assigned Matroska tags](https://www.matroska.org/technical/tagging.html).

com.moover:MKV_TAGS stores a version-1 JSON envelope of readable records, retaining original names, values, language/default flags and targets. com.moover:MKV_TAGS_EBML stores ordered binary data elements, each containing one complete original Tag payload (excluding its EBML element header). This preserves nested/binary tags, IETF language fields and other structure omitted by the current flat-text parser. Original payloads are limited to 16 MiB total; unreadable or oversized preservation data fails import instead of silently losing tags. This is preservation inside MP4 freeforms, not native MKV export or individual editing of opaque tags. Interpreting nested/binary values, IETF languages and textual TargetType remains future work.

Validation: 89 tests, 85 passed, four existing expected parser failures, zero unexpected failures. Coverage includes real generated MKV import and MP4 save/reopen, repeated/localized values, movie/series/episode identity, conflicting IDs, embedded subtitle lookup queries and exact nested/binary payload preservation. Custom-field UI, broader standard-field auditing and original-hash capture/reuse remain open.


## Original subtitle hash implementation — 2026-12-06

Queue preparation stores the cached source OpenSubtitles hash in com.moover:ORIGINAL_HASH only when absent. Source hash values are captured before Clear Metadata runs and restored afterward. Existing text, empty, undecodable or binary values are retained rather than replaced by a current-file hash. Validation accepts exactly 16 ASCII hexadecimal digits; lookup normalization lowercases without modifying stored bytes. A valid stored hash avoids recalculation; invalid originals remain untouched while the current-source calculation is used only as a lookup fallback. Failed/too-small calculations leave an absent hash absent.

The queue archives original values, cached fallback and calculation-completed state. Preparation restores the protected identity after pre-actions, so saves/remuxes and subsequent queue opens retain the first original. Newly captured values have sourceFile:opensubtitlesHash provenance when the provenance dictionary is writable. Lookup queries prefer the retained hash and the existing ORIGINAL_FILENAME when available. Current provider adapters send no file-size parameter; no old-hash/new-output-size pairing is introduced. A future adapter requiring source size must add corresponding original-size capture rather than using output size.

Regression tests use generated media with deliberately different source and embedded hashes. They verify valid/invalid/empty originals, clear pre-actions, fallback lookup requests, queue archiving/restoration, first capture, save/reopen and remuxed output lookup identity. Full suite: 91 tests, 87 passed, four existing expected parser failures, no unexpected failures. Video recoding itself is not exercised by these fixtures; the retained identity travels in the same working metadata used by that save path.


## Custom metadata editor and reusable sets — 2026-12-06

The document/queue metadata editor and Settings → Sets share the custom-field rows and add-field menu. Requested source/release/encoding/identifier text fields have readable labels; Custom Field… accepts an arbitrary namespace/name/value, defaulting to com.moover. Selecting an existing field in the menu selects its row; entering an existing key through Custom Field… adds another ordered value. Each existing value is displayed separately. Text edits retain neighboring values, atom occurrences and locale/type information; removal, undo and copy/paste include custom entries. Binary/undecodable values and importer snapshots are displayed read-only and retained without text conversion. Original hash is read-only and cannot be deleted through this editor.

MetadataPreset.apply is shared by the editor and queue. Custom fields follow the existing replace-annotations/keep-existing options: incoming keys replace matching keys; unrelated custom fields survive in keep mode and are cleared in replace mode. The target's original hash is always protected. Saved reusable sets exclude ORIGINAL_HASH, MKV_TAGS, MKV_TAGS_EBML, RELEASE_PROVENANCE and RELEASE_SCHEMA_VERSION, preventing source identities/snapshots from being stamped onto other files. Other arbitrary typed freeform values remain in set archives. Standard fields retain their normal editor and artwork options.

Settings set edits are saved on Done. Set creation creates the application-support directory before writing, reports storage errors instead of retrying forever, and publishes the new set only after a successful atomic write. Existing sbpreset2 archives remain readable. No preference-format migration is needed.

Validation: 95 tests, 91 passed, four existing expected parser failures. Tests load both AppKit editor nibs, verify field-menu/row editability, preserve repeated typed values with undo, reject reserved managed keys safely, save/reload/edit sets in an isolated temporary settings directory, compare editor/queue application and verify actual MP4 save/reopen. Full UI interaction/screenshot review and localization remain separate release checks. Binary data is preserved/read-only; this does not add a hex editor or native MKV tag editor.


## Standard metadata audit follow-up — 2026-12-06

See [Standard Metadata Coverage Audit](Standard%20Metadata%20Coverage%20Audit.md) for the current coverage table, which supersedes the initial asymmetry findings above. Account kind now writes/removes; compilation clears; podcast uses explicit-over-media-kind precedence; iTunes U now reads, writes and appears in the editor. Expanded tests cover new MP4 and metadata-only saves. 98 tests: 94 passed, four existing expected failures. MOV creation-date/author semantics, unknown mdta/ilst preservation and track-level fixtures remain open.


## QuickTime import semantics and source preservation — 2026-12-06

Implemented the next file-level import audit step. QuickTime mdta Author now maps to Author, separately from Artist. Format-specific creation dates are no longer assigned to Release Date; they are retained as com.moover:CREATION_DATE with their source timestamp/time-zone spelling. The field is visible/editable in the custom metadata editor. Real iTunes release dates retain their existing semantic path. Generic common creation-date fallback was removed because it cannot safely establish publication/release meaning. QuickTime aliases fill missing semantic fields rather than arbitrarily overriding explicitly mapped iTunes metadata. Legacy udta ©aut/©day have a raw international-text fallback when AVFoundation omits them.

The bounded raw reader preserves ordered, complete file-level metadata atoms as binary freeforms: QT_MOOV_META contains moov/meta boxes; QT_UDTA_META contains moov/udta/meta boxes; QT_UDTA_ITEMS contains other direct udta children. Each data value includes the complete source atom header and payload. Keeping keys, one-based indexes, data types, locale fields and unknown children together avoids losing unknown indexed mdta values or opaque ilst items. Source snapshots use the existing copy/merge/undo/archive/save infrastructure. They are read-only in the editor and excluded from reusable sets. Once any source snapshot exists, rereading output does not snapshot its generated metadata again, preventing recursive growth. Explicit metadata clearing removes snapshots.

**Scope:** This is lossless source-byte preservation in Moover-owned freeforms for structurally readable metadata within the existing 64 MiB moov reader bound. Unknown fields are not promoted into active native mdta/ilst output entries, and snapshots are not replayed over edited standard fields. Other applications will see mapped standard output fields, not automatically interpret Moover's source snapshots. Native unknown-key rewriting, track/timed metadata, malformed/oversized moov structures and a general binary editor remain separate work. Complete source boxes can include artwork and increase output size; no byte-exact whole-file preservation is claimed.

QuickTimeImportMetadataTests generates MOV-branded fixtures containing QuickTime mdta keys/values, distinct Author/Artist, creation timestamps, optional iTunes release date, repeated typed/localized unknown data and an unknown binary ilst child. Tests verify semantic import, exact snapshot bytes, secure queue-working-file archives, actual remux/save/reopen, edited-author precedence, repeat-save stability, clearing and exclusion from sets. A separate legacy-udta fixture verifies date/author fallback. Complete suite: **100 tests, 96 passed, four existing expected parser failures**, zero unexpected failures.

Apple's [metadata item keys](https://developer.apple.com/documentation/quicktime-file-format/metadata_item_keys_atom) and [metadata item atoms](https://developer.apple.com/documentation/quicktime-file-format/metadata_item_atom) document the indexed key/value structure. The [QuickTime metadata key space](https://developer.apple.com/documentation/coremedia/kcmmetadatakeyspace_quicktimemetadata) uses reverse-DNS key names; the [user-data key space](https://developer.apple.com/documentation/coremedia/kcmmetadatakeyspace_quicktimeuserdata) uses four-byte codes. These are distinct from the Moover freeform namespace used for source snapshots.


## Track audit follow-up — 2026-12-06

See [Track Metadata Preservation Audit](Track%20Metadata%20Preservation%20Audit.md) for language/selection/accessibility/color/HDR coverage, fixed MKV selection and flag parsing, alternate-group behavior, zero-valued mastering data and partial content-light preservation. Generated H.264 samples remain unchanged through save/remux. 104 tests: 100 passed, four existing expected failures. Real-world playback/dynamic HDR and additional track-structure cases remain to verify.


**Release scope decision — 2026-12-06:** Native rewriting/preservation of unknown QuickTime mdta/ilst fields is deferred to the master plan’s Post-1.0 TODO list and is not a 1.0 release blocker. The existing read-only source snapshots remain the 1.0 preservation behavior. Manual playback/MOV/HDR verification is a separate remaining check.
