# Track metadata preservation audit

Implementation and generated-media validation, 2026-12-06.

| Property/path | Result |
| --- | --- |
| MKV BCP 47 language versus legacy language | Explicit BCP 47 variants win. pt-BR, sr-Latn and zh-Hant survive source import, secure archive and actual MP4 output. Tests inspect mdia/elng directly; existing writer also writes its ISO mdhd language. Legacy fra imports as fr |
| MKV enabled/default selection | Fixed audio/subtitle code that assigned enabled through a nil newTrack variable. Selection is resolved after all tracks exist: first enabled default/forced candidate wins; audio can fall back to first source-enabled track; non-default unforced subtitles stay unselected. Source enabled/default values remain custom track characteristics because MP4 enabled state is not the same representation as Matroska default eligibility |
| Alternate-group normalization | Does not automatically re-enable tracks carrying a source disabled marker or non-default unforced MKV subtitle marker. Existing user-enabled choices still take precedence |
| Forced subtitles | Whole-track forced state and public.subtitles.forced-only survive archive/new output/reopen. Partial sample-level forced subtitles and cross-track forced associations need broader external fixtures |
| Hearing-impaired subtitles | Parser now reads the modern flag; source characteristic is retained and spoken-dialog accessibility characteristic is populated for subtitles. No additional music/sound-effects characteristic is inferred |
| Audio description | Visual-impaired flag is retained and maps to describes-video for audio. Synthetic AAC import/archive fixture verifies the mapping; it does not validate encoded audio quality |
| Text descriptions/commentary/original | Text descriptions and commentary retain Moover custom track characteristics. Text descriptions are not mislabeled as audible video description. Original-language flag maps to original-content |
| Color descriptors | Existing MP4 path preserves tested primaries/transfer/matrix/full-range values through metadata-only save and remux. No broad color-value inference or codec rewriting was added |
| HDR mastering metadata | Parser records which values were supplied, so zero coordinates/minimum luminance are no longer mistaken for absence. All primary/white-point coordinates and both luminance values must be present before marking the model complete |
| Content-light metadata | MKV import and MP4 writer retain a nonzero MaxCLL when MaxFALL is zero (and vice versa), instead of discarding the whole descriptor. Both zero still uses existing removal behavior |
| Video compressed samples | A generated H.264 fixture carries synthetic container descriptors through metadata-only save, secure archive and new-output remux. Encoded sample bytes remain identical. This proves structural metadata persistence, not HDR picture rendering or recoding fidelity |

## Sources and representation

The [Matroska track element definitions](https://www.matroska.org/technical/elements.html) distinguish enabled, default-selection eligibility and forced-subtitle behavior, plus hearing/visual/text-description/original/commentary flags. The parser now exposes 0x55AB through 0x55AF. Apple separately documents [spoken-dialog transcription](https://developer.apple.com/documentation/avfoundation/avmediacharacteristic/transcribesspokendialogforaccessibility), [audible video description](https://developer.apple.com/documentation/avfoundation/avmediacharacteristic/describesvideoforaccessibility) and [original content](https://developer.apple.com/documentation/avfoundation/avmediacharacteristic/isoriginalcontent). These are not interchangeable characteristics.

Source markers use com.moover.matroska.enabled.yes/no, default.yes/no and named positive flags (hearing-impaired, visual-impaired, text-descriptions, commentary). They are track media characteristics, not file-level metadata or guessed codec facts. Other applications may ignore custom characteristics. The existing track-tag editor preserves unknown characteristics.

## Validation and remaining scope

Full suite: **104 tests, 100 passed, four existing expected parser failures**, zero unexpected failures. Fixtures cover MKV subtitle selection/language/accessibility with actual MP4 output, direct elng inspection, audio-description import/archive, zero-valued MKV mastering metadata, partial content-light data and generated H.264 sample-byte preservation.

Remaining release verification uses representative external MOV/MKV/MP4 files: real HDR10/HLG/Dolby Vision (including enhancement layers and dynamic metadata), partial forced subtitles/associations, accessibility playback in target players, camera orientation/aperture/pixel aspect ratio and additional audio layouts. Unspecified/identity color-matrix edge cases are not comprehensively tested by these fixtures. No real source files were modified during this pass. Native unknown QuickTime-key rewriting remains separate from the implemented raw source snapshots.


## Representative source follow-up — 2026-12-06

[External-media results](Representative%20Media%20Validation.md) now cover five real inputs with no final track mismatches or changed source bytes. Fixed the AAC reader to recognize explicit mono/stereo layouts after remux. MP4/M4V compressed-video bytes match in all three applicable cases. This does not mark playback/MOV/HDR verification complete; see the report for decoder failures on originals and outputs. Automated suite: 105 tests, 101 passed, four existing expected failures.


**Release scope decision — 2026-12-06:** Native rewriting/preservation of unknown QuickTime mdta/ilst fields is deferred to the master plan’s Post-1.0 TODO list and is not a 1.0 release blocker. The existing read-only source snapshots remain the 1.0 preservation behavior. Manual playback/MOV/HDR verification is a separate remaining check.
