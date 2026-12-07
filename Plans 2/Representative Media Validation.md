# Representative external-media validation

Performed 2026-12-06 using the built MP42Foundation and [validation driver](../Tests/Manual/ValidateExternalMedia.swift). All source media was opened read-only; output media was written under a unique temporary directory and removed afterward. Source SHA-256 digests were checked before/after each run. No source bytes changed.

| Sample | Source | Preservation result | Compressed video comparison |
| --- | --- | --- | --- |
| tetris gods | MP4; H.264/AAC | Passed | All encoded video sample bytes identical |
| Planetes DVD Trailer 5 | MKV; H.264/AAC/forced English ASS | Passed; text subtitles converted to tx3g with forced state retained | Not compared across MKV containers by this driver |
| One Step Beyond S01E01 | MKV; H.264/AAC, explicit SDR color descriptors | Passed | Not compared across MKV containers by this driver |
| Planetes E01, existing processed copy | M4V; H.264/AAC/tx3g | Passed | All encoded video sample bytes identical |
| Hitchhiker's Guide, episode 1.1 | MP4 with text/bitmap subtitles and chapters | Passed; chapter track retained | All encoded video sample bytes identical |

Checks compare included track counts, expected output formats (accounting for planned subtitle conversion), languages, enabled/forced state, characteristic tags, audio channels/layout/time scale, video coded/display dimensions, pixel aspect ratio and color/mastering presence. No tracks were skipped in these five runs. Full per-track values and decoder outcomes are in [the JSON report](External%20Media%20Validation%20Results.json).

## Issue found and fixed

The expanded audio check exposed an MP42AudioTrack reader gap: explicit AAC mono/stereo configurations reopened with a zero/unknown layout tag, even though the AAC configuration and channel count were preserved. The reader now supplies the defined mono/stereo layout for explicit AAC channel configurations 1 and 2. It does not guess surround ordering or program-config-element layouts. A generated AAC configuration fixture covers mono/stereo reads. Rerunning the external corpus after this fix gives no preservation mismatches.

The validation driver recognizes chapter tracks separately from tracks requiring audio/video recoding. Its scope is remuxing and text subtitle conversion; other audio/video recoding requires a separate check. It returns failure for preservation mismatches, changed source bytes, unsupported skipped tracks or unsupported conversions. Decoder errors are reported separately and do not count as playback passes.

## Playback and format limits

AVFoundation decoding in the standalone driver failed for original MP4/M4V files as well as the temporary outputs: video returned -11821 with underlying -12911 (VideoToolbox decoder malfunction), and audio returned -11800 with underlying -1. This run therefore verifies preservation, not audible/visible playback. Matching failures on unmodified originals do not establish output corruption, but they do not prove playback either. Manual player verification remains open.

The Downloads corpus contained no MOV files and no filename-identified HDR/HLG/Dolby Vision candidates. Actual inspected samples were SDR. Generated MOV/HDR structural fixtures remain covered by the automated suite, but real MOV, HDR rendering/dynamic metadata and broader forced/accessibility playback are still unverified.

Validation after the AAC fix: **105 automated tests, 101 passed, four existing expected parser failures**. External preservation checks: **5/5 passed**, **5/5 source hashes unchanged**, **3/3 applicable MP4/M4V video sample digests identical**. The command-line driver is intentionally outside the Xcode unit-test target and does not introduce a dependency on user media into normal tests.
