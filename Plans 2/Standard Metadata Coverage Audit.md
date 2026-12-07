# Standard metadata coverage audit

Source audit and generated-media validation, 2026-12-06. This is the current coverage record; earlier review tables describe the initial implementation. The authoritative release plan is MASTER_PLAN.md in this folder.

## Sources and meaning

Apple documents the [iTunes metadata keys](https://developer.apple.com/documentation/avfoundation/avmetadatakey#iTunes-metadata-keys), including account kind and disc compilation. [Account kind](https://developer.apple.com/documentation/avfoundation/avmetadatakey/itunesmetadatakeyaccountkind) describes the account type, not media kind. [Disc compilation](https://developer.apple.com/documentation/avfoundation/avmetadatakey/itunesmetadatakeydisccompilation) describes a compilation album. These values must be retained when supplied, not inferred from movie/episode identity.

QuickTime user-data, QuickTime mdta, iTunes ilst and media-track properties are separate stores. A mapping between equivalent meanings is valid; sharing a display label alone is insufficient. See Apple's [metadata key spaces](https://developer.apple.com/documentation/avfoundation/avmetadatakeyspace) and [QuickTime user-data atoms](https://developer.apple.com/documentation/quicktime-file-format/user_data_atoms).

## File-level coverage

| Family | Source and output path | Validation/status |
| --- | --- | --- |
| Title, subtitle, album, artist, album artist, grouping, composer, comments, genre | MP42 standard readers/writers; selected AVF and MKV mappings | Generated new MP4 and metadata-only save/reopen checks pass, including Unicode |
| Release date | Standard release-date item; selected imports | Partial year survives round trip. Recording/creation-date versus publication-date semantics still require AVF review |
| Short/long/series descriptions, keywords, category, lyrics, copyright | Existing standard writers; selected AVF/MKV maps | New MP4 and metadata-only round trips pass, including multiline lyrics |
| TV show, network, season, episode number and episode ID | Standard TV atoms; scoped MKV mappings | New/update round trips pass. Scoped movie/series/episode and conflicting ID tests remain covered |
| People and roles | Existing standard text and iTunMOVI credit writers; corrected MKV roles | Repeated cast names containing commas survive. MKV cinematographer is retained separately from art director. Broad AVF credit/localization interpretation is not exhaustively tested |
| Original source and format | Official moov/udta/©src and ©fmt, with direct localized-record preservation | Separate suite covers placement, Unicode, languages, edits, copy/archive, clearing and unchanged media samples |
| Encoding tool and encoded-by | Standard MP42/iTunes fields; AVF/MKV inputs | New/update round trips pass. No release-group-to-encoder assumption |
| Sort title/artist/album artist/album/composer/TV show | Existing standard sort atoms | All six new/update round trips pass |
| Store account, account kind, country, artist/composer/content/genre/playlist IDs, XID, purchase date, extras | Standard readers/writers; existing source maps | Supplied fixture values survive, including a 64-bit playlist ID. Account-kind writer added; zero and explicit removal verified. No account/store values are fabricated |
| Compilation | cpil | Added missing removal branch; true, false and complete atom removal verified against mp4v2 as well as MP42 reopening |
| Podcast | pcst | Removed duplicate conflicting writes. Explicit true/false wins; absent flag derives only from media kind 21. Otherwise absent. Added AVF pcst input mapping |
| iTunes U | itnu | Added missing direct read and editor registration. Explicit true/false wins; absent flag derives only from media kind 23. True/false/removal verified |
| HD class, gapless, content rating, BPM, track/disc numbers, work/movement fields | Existing standard readers/writers | Source paths reviewed; HD/content-rating/BPM included in new scalar fixtures. Specialized work/movement, track/disc and gapless edge cases remain outside this fixture expansion |
| Artwork | Existing cover-art collection and attachments | Existing implementation retained. Role selection and heterogeneous multi-image fixtures remain a separate audit item |
| IDs, arbitrary freeforms and release details | Existing compatible ID keys plus ordered typed generic freeforms | Prior suites cover MKV normalization, raw tag payloads, repeats, binary values, editor/settings sets, queue restoration, original hash/filename and protected saving |

## Fixes from this pass

The native standard reader/writer inventory had exactly one read-key with no corresponding writer reference: Account Kind. Added MP4TagsSetITunesAccountType, with absent-value removal. Compilation now clears cpil when its item is removed. Podcast and iTunes U use one explicit-over-derived policy each; the missing iTunes U reader and editor registration were added. AVF now maps pcst. The public available/writable lists include the legacy iTunes U flag so it can be inspected or explicitly cleared.

The media-kind fallback is used only when its corresponding explicit flag is absent. A false flag is meaningful and remains false even with media kind 21/23. Changing media kind does not silently override an explicit flag already in metadata.

## Remaining format-specific work

- AVFoundation currently maps selected creation/recording dates to Release Date, and one QuickTime author key to Artist. Audit those semantics with dedicated MOV/mdta fixtures before changing precedence or introducing recording-date fields.
- Unknown QuickTime mdta and camera/location/accessibility entries are not generically preserved on every import/remux path. Unknown non-freeform ilst atoms also lack a general new-output preservation bridge. Existing in-place atom retention is not proof of import/export preservation.
- Flat MKV text interpretation cannot edit nested/binary/IETF-language or textual TargetType semantics. Original Tag payloads are retained in MKV_TAGS_EBML, not interpreted as standard MP4 fields.
- Track language/accessibility, color/HDR, sample descriptions and codec facts require their own track-level fixture audit. Do not derive these structural values from filename hints.
- Generated fixtures do not replace representative external MOV/MKV media checks or full UI/localization review.

## Validation

StandardMetadataRoundTripTests adds generated media checks for supplied descriptive/TV/sort/store fields, flags and metadata-only updates. Complete suite: **98 tests, 94 passed, four existing expected parser failures, zero unexpected failures**. Builds and whitespace checks pass. No real user media or network services are modified by these tests.


## QuickTime import semantics and source preservation — 2026-12-06

Implemented the next file-level import audit step. QuickTime mdta Author now maps to Author, separately from Artist. Format-specific creation dates are no longer assigned to Release Date; they are retained as com.moover:CREATION_DATE with their source timestamp/time-zone spelling. The field is visible/editable in the custom metadata editor. Real iTunes release dates retain their existing semantic path. Generic common creation-date fallback was removed because it cannot safely establish publication/release meaning. QuickTime aliases fill missing semantic fields rather than arbitrarily overriding explicitly mapped iTunes metadata. Legacy udta ©aut/©day have a raw international-text fallback when AVFoundation omits them.

The bounded raw reader preserves ordered, complete file-level metadata atoms as binary freeforms: QT_MOOV_META contains moov/meta boxes; QT_UDTA_META contains moov/udta/meta boxes; QT_UDTA_ITEMS contains other direct udta children. Each data value includes the complete source atom header and payload. Keeping keys, one-based indexes, data types, locale fields and unknown children together avoids losing unknown indexed mdta values or opaque ilst items. Source snapshots use the existing copy/merge/undo/archive/save infrastructure. They are read-only in the editor and excluded from reusable sets. Once any source snapshot exists, rereading output does not snapshot its generated metadata again, preventing recursive growth. Explicit metadata clearing removes snapshots.

**Scope:** This is lossless source-byte preservation in Moover-owned freeforms for structurally readable metadata within the existing 64 MiB moov reader bound. Unknown fields are not promoted into active native mdta/ilst output entries, and snapshots are not replayed over edited standard fields. Other applications will see mapped standard output fields, not automatically interpret Moover's source snapshots. Native unknown-key rewriting, track/timed metadata, malformed/oversized moov structures and a general binary editor remain separate work. Complete source boxes can include artwork and increase output size; no byte-exact whole-file preservation is claimed.

QuickTimeImportMetadataTests generates MOV-branded fixtures containing QuickTime mdta keys/values, distinct Author/Artist, creation timestamps, optional iTunes release date, repeated typed/localized unknown data and an unknown binary ilst child. Tests verify semantic import, exact snapshot bytes, secure queue-working-file archives, actual remux/save/reopen, edited-author precedence, repeat-save stability, clearing and exclusion from sets. A separate legacy-udta fixture verifies date/author fallback. Complete suite: **100 tests, 96 passed, four existing expected parser failures**, zero unexpected failures.

Apple's [metadata item keys](https://developer.apple.com/documentation/quicktime-file-format/metadata_item_keys_atom) and [metadata item atoms](https://developer.apple.com/documentation/quicktime-file-format/metadata_item_atom) document the indexed key/value structure. The [QuickTime metadata key space](https://developer.apple.com/documentation/coremedia/kcmmetadatakeyspace_quicktimemetadata) uses reverse-DNS key names; the [user-data key space](https://developer.apple.com/documentation/coremedia/kcmmetadatakeyspace_quicktimeuserdata) uses four-byte codes. These are distinct from the Moover freeform namespace used for source snapshots.


## Track audit follow-up — 2026-12-06

See [Track Metadata Preservation Audit](Track%20Metadata%20Preservation%20Audit.md) for language/selection/accessibility/color/HDR coverage, fixed MKV selection and flag parsing, alternate-group behavior, zero-valued mastering data and partial content-light preservation. Generated H.264 samples remain unchanged through save/remux. 104 tests: 100 passed, four existing expected failures. Real-world playback/dynamic HDR and additional track-structure cases remain to verify.


**Release scope decision — 2026-12-06:** Native rewriting/preservation of unknown QuickTime mdta/ilst fields is deferred to the master plan’s Post-1.0 TODO list and is not a 1.0 release blocker. The existing read-only source snapshots remain the 1.0 preservation behavior. Manual playback/MOV/HDR verification is a separate remaining check.
