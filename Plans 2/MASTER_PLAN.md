# Moover Master Plan

## Purpose

Moover will keep Subler's media-processing backend while reshaping the app around a simpler, metadata-first workflow. The primary job is to identify each media file accurately, find and apply the right metadata, and help the user avoid saving a poorly identified file with misleading metadata or the wrong media type.

The track editor remains available for detailed work such as adding subtitles or removing unwanted audio tracks, but it should no longer be the default destination when opening media.

## Product goals

- Make the queue the normal starting point for working with one or many files.
- Make missing and uncertain metadata visible before the user saves or sends a file to the TV app.
- Search harder for a correct identity when filenames are poor: inspect other available context, try reasonable filename variations, and consult online metadata sources.
- Ask the user to resolve ambiguous matches. Do not silently treat an uncertain match as settled.
- Keep detailed track editing available when it is needed, without making it the main workflow.
- Update related automation and language, including AppleScript, to fit the queue and metadata-first workflow.

## Filename parsing and output naming

**Goal:** Improve how Moover extracts a media identity from noisy filenames and turns confirmed metadata into a useful output filename. The original Desktop experiments have been superseded by the Swift parser and GuessIt comparison/porting work.

**Review (2026-12-04):** Reconciled against the active parser coordinator, Swift parsers, context collection, output-name action, and comparison artifacts. Checked items describe existing capability, not a claim that every GuessIt rule or ambiguous filename is solved.

- [x] Trace the current anime-specific and bundled Perl filename parsing paths and their use in metadata search.
- [x] Isolate filename interpretation into a dedicated parser component, separate from metadata lookup and file handling.
- [x] Compare parser behavior and retain structured identity/release fields. The comparison tools/reports and GuessIt port plan supersede the original experiment comparison. `ParsedMediaMetadata` retains title, year, season, episode, episode title, collector/confidence, and optional release properties. The bundled Perl implementations are deprecated in the active lookup path.
- [x] Expand filename normalization and parsing for common noise, alternate episode notations, paths, and misleading names. The active coordinator uses RulesBasedFilenameParser and SublerRegexParser; further upstream parity work remains in the GuessIt port plan.
- [x] Use parent folder names and available file context. RulesBasedFilenameParser derives series/movie titles and seasons from directory components; optional Apple Intelligence adds parent folder, sibling media filenames, and nearby text-document evidence when local identification is not confident.
- [x] Return structured ranked candidates with high/medium/low confidence and source provenance. Filename-echo results are downgraded; lookup mismatches are separately reviewed/skipped before queue writing. Deferred caveat: confidence is not a persisted explicit confirmation, and weak parses with no eligible lookup candidate can still finish without `needsReview`.
- [ ] Complete the expanded output filename formatting workflow in `Plans/Output Filename Formatting Plan.md`.
  - Existing baseline: MP42File.formattedFileName uses separate movie/TV metadata-token formats; QueueSetOutputFilenameAction applies the formatted basename before writing and preserves the output extension. Defaults use movie Name or TV Show plus season/episode.
  - Remaining: the planned structured filename-part inputs, technical/release details, configurable episode-number styles, explicit missing-title/confirmation rules, omission of empty optional groups/separators, and representative previews. These should not be treated as completed just because basic naming exists.
- [x] Add an initial maintained parser regression suite in `Tests`, using Swift Testing against actual local parsers and ranking without network/AI calls. Includes ambiguous 4K77 releases, folder context, numbered/Unicode titles, and alternate episode notation.
  - Verified 18 cases: 14 passed and four explicit known-issue cases (two 4K77 names, Leonard Part 6 truncation, and generic TV-folder title substitution). Those parser defects remain open; known-issue annotations are not fixes. Tests/README.md documents running/extending the suite.

**Next actionable work:** Use the initial regression suite to protect subsequent parser fixes and output-naming changes; expand coverage as defects are found. Keep full GuessIt parity work tracked in its dedicated plan.

**Acceptance:** Filename parsing is independently maintainable, retains useful evidence from varied naming styles, and does not turn an uncertain guess into confirmed metadata or a misleading output name.

## Principles

1. **Queue first.** Opening media should collect it in the queue rather than opening a separate editor window for each file.
2. **Make uncertainty clear.** A weak or ambiguous match needs review; it must not be presented as confirmed metadata.
3. **Protect the result.** Do not silently save or send unidentified media with a misleading type such as Home Video.
4. **Show the important fields first.** Media type, episode identifiers, and artwork matter more to the primary workflow than long descriptions.
5. **Keep advanced editing accessible.** Track-level changes remain possible through an intentional action.
6. **Sort new work into the plan.** When adding an idea, place it in the matching stage if it advances an existing objective. Keep genuinely unrelated ideas in the independent backlog until they are ready to be prioritized.

## Staged plan

### Stage 1 — Make opening media queue-first

**Goal:** Change the default open action so files are added to the queue instead of opening individual track-editor windows.

- [x] Trace the current open-file flow for Finder opens, drag-and-drop, and other supported open actions.
- [x] Route opened files into the queue by default, including when multiple files are opened together.
- [x] Ensure repeated opens add items to the same queue rather than creating one editor per file.
- [x] Keep an explicit way to open a queued item in the detailed track editor.
- [ ] Preserve a queued item when it is opened with **Edit**; cancelling or closing the editor without applying changes should return to the queue with the item and its settings unchanged.
  - Current behavior: closing the full editor without saving retains the queue item and restores its status; successful editor save removes it from the queue.
  - Deferred caveat: the metadata popup and full track editor share the queue item's working `MP42File` (completed items open the saved output separately). Full Edit runs pre-actions that can change the destination filename; closing without saving clears the working file and can discard previously staged metadata edits. Keeping the item works, but restoring its complete pre-Edit state still needs review.
  - Decision: record this limitation and move on; do not block subsequent work on editor-state isolation.
- [x] Review queue behavior for duplicate files, files already being processed, and unsupported inputs.
- [x] Update the relevant menus and labels so the default workflow is clear.

**Acceptance:** Opening one or several supported media files starts the queue workflow. It does not create separate track-editor windows unless the user explicitly chooses the detailed editor.

### Stage 2 — Make queue metadata status visible

**Status:** Complete for now, as reviewed with the user.

**Goal:** Let the user quickly see what is known, what is missing, and what needs review for each queued file.

- [x] Add queue columns or an equivalent compact display for:
  - [x] Media type: TV show, Movie, Home Video, and any other supported media types.
  - [x] Season and episode numbers for TV episodes.
  - [x] Artwork status.
  - [x] Identification or metadata review status, including uncertainty.
- [x] Define and implement the readiness rules that drive the queue name color: green for ready, yellow for minor issues, and red when conversion cannot proceed.
- [x] Make missing values easy to distinguish from values that are present.
- [x] Keep secondary fields such as show, movie, and episode descriptions available without letting them crowd the primary queue view.
- [x] Define how long titles and missing values appear at narrow window sizes.
- [x] Allow the user to inspect or edit metadata from the queue without requiring a track-editor window for routine corrections.

**Acceptance:** A user can scan the queue and identify the media type, episode identifiers where applicable, artwork status, and items needing attention.

### Stage 3 — Improve media identification and matching

**Status:** Complete for now, as reviewed with the user.

**Goal:** Find the correct identity more often when filenames are incomplete, noisy, or misleading.

- [x] Inventory the current filename parsing and online metadata search behavior.
- [x] Identify additional useful context available to the app, such as parent folder names, existing file metadata, sidecar data, or related queued files.
- [x] Try a controlled set of filename cleanup and variation strategies before deciding that no match is available.
- [x] Search appropriate online sources with the candidate title and relevant episode or release context.
- [x] Present plausible candidates with enough context for the user to choose between them.
- [x] Track match confidence or another clear indication of certainty.
- [x] Define how the app handles no results, conflicting sources, and multiple similarly named candidates.
- [x] Avoid writing a guess into the output as if it were confirmed.

**Example motivating this stage:** The downloaded 4K77 Star Wars releases were named with variations of “4k77”. Subler did not find the film metadata, and the resulting files went to the TV app as Home Videos with no useful metadata. Moover should search more thoroughly, then stop and ask for clarification if it still cannot identify the film confidently.

**Acceptance:** Poor filenames trigger additional identification work or a clear review request. An unresolved file is not silently finalized with a misleading media type.

### Stage 4 — Guard save and TV-app handoff

**Goal:** Make the final result safe and predictable, especially when identification is incomplete.

- [x] Wait for required startup identification, metadata/artwork, subtitle search/download/import, and enabled chapter lookups before processing. Disabled or unconfigured lookups do not hold the queue; requested automatic starts resume after completion. Processing reuses completed metadata/chapter lookup work.
- [x] Map metadata completeness and match certainty to clear queue states; handling uncertain matches is accepted as complete for now.
  - Revisit `needsReview`: it reports mismatches through the D indicator and tooltip and now requires per-file Continue/Skip confirmation during queue processing. Validation remains transient rather than persisted, and approval is not recorded beyond the current processing attempt. Weak parses with no confident lookup candidate can also finish as `.complete`. Review these behaviors again before considering stricter uncertainty safeguards.
- [x] Decide which missing or uncertain fields should block a save or TV-app handoff, and which should only show a notice. Accepted as complete for now: uncertain metadata and Home Video require per-file Continue/Skip confirmation during queue processing.
  - TV handoff failures are nonfatal and collected into one notice at the end of the run. Name up to three failed files, use “Several files” for larger partial failures, and always use “All files” when every attempted handoff failed. Saved files remain available for manual addition. Protecting existing output remains a separate review item.
- [x] Require a deliberate user choice before finalizing an item as Home Video. Before writing a video with Home Video or no media type, offer Continue or Skip This File. Skipping leaves the source unchanged and the item ready for a later run while processing the remaining queue.
- [x] Make the intended media type visible before handoff through the Type column.
- [x] Preserve a clear path to correct metadata and retry without re-adding the file. Skipped items remain queued and can be edited and retried.
- [x] Handle ambiguous batch items with a per-file Continue/Skip dialog showing the exact lookup mismatch or missing match. Continue processes the current metadata; Skip leaves the source unchanged and continues the batch. Combine Home Video consequences into the same dialog when applicable.

**Acceptance:** The user can see the intended media type and unresolved fields before handoff. Ambiguous identification cannot silently produce a misleading result.

#### Protect existing output — implemented

- [x] Queue processing asks before overwriting a different existing destination; declining prevents the write.
- [x] Preserve an existing destination until the replacement is fully written and validated. Queue, document, and AppleScript saves use `ProtectedMediaSave` to stage beside the destination, validate, and replace with a recovery backup retained until reopening succeeds.
- [x] Protect in-place edits against failed or cancelled writes. Write an archived working copy, leaving the original model and disk contents intact until commit; staging requires space for a full copy.
- [x] Apply overwrite confirmation and staged writing to AppleScript `save as`.
- [x] Compare resolved paths and filesystem identities, including symlinks/hard links and case aliases. Preserve symlinks by replacing their target; replacing one hard-link path leaves other links intact.
- [x] Verify with disposable fixtures: overwrite refusal, cancellation, missing-source write failure, destination changes and newly appearing files, successful replacement, repeat saves, subtitle import, new-file import, linked paths, and temporary-file cleanup.

The destination fingerprint is checked again before commit to reject files that appeared or changed during writing. Optimization continues to use its existing temporary-file replacement path. Original MP42Framework sources are unchanged.

### Stage 5 — Align automation and supporting interfaces

**Goal:** Make secondary interfaces describe and support the queue-first, metadata-focused workflow.

- [x] Review AppleScript commands and terminology for queue-first behavior.
  - Existing queue commands use the normal insertion/start paths, including startup lookup waits and per-file review dialogs. Document and track-editing commands remain available.
  - Fixed: `start queue and wait` suspends before starting, resumes asynchronously for no ready work or a stopped deferred start, and joins an active run. Run identifiers keep replies tied to the correct run. Stopping a deferred start also cancels any scheduled automatic start.
  - Fixed: waiting commands return text counts for Completed, Failed, Skipped, Cancelled, Stopped (yes/no), and TV handoff failures. Empty work is explicitly reported. Verified mixed-batch and stopped-run counts with disposable queues. Queue status now adds waiting for lookups and stopped while preserving idle/running/completed values. Lookup waiting means a requested start is deferred; an active worker remains running until stopping completes. Script-started runs suppress review dialogs.
  - Fixed: queue item object specifiers and Cocoa insertion/removal selectors use `queueItems`, matching the dictionary/app accessor. `add to queue` validates single files, folders, and lists before insertion and returns explicit scripting errors for malformed/empty arguments, missing/unreadable paths, and unsupported file types. Verified reference key/ID, valid inputs, and nine invalid input cases.
- [x] Script-started queue runs are unattended: automatically skip uncertain metadata, Home Video, and overwrite conflicts, retain skipped items for later review, and report their count. Suppress per-file failure alerts and the end-of-run TV handoff alert; handoff failures remain in the script result. Do not request new TV automation consent. Script-triggered automatic starts follow this policy too; ordinary interactive runs retain dialogs.
- [x] Review the supporting scripting terminology/help for the queue-first workflow. Dictionary descriptions distinguish unattended queue commands from legacy document operations; README and manual link the automation guide.
- [x] Keep detailed track-editing commands available. Reviewed and documented the existing document, metadata, group/name, and audio-fallback commands without changing their names or event codes.
- [x] Document behavior changes that affect existing automation in `Documentation/AppleScript.md`: unattended policy, counted text replies, new statuses, argument errors, read-only queue items, and asynchronous document-command limitations. Existing scripts comparing the old literal “Completed” reply must adapt. All four guide examples compile against the current built app dictionary.

**Acceptance:** Automation behavior and app language match the new workflow and do not imply that uncertain metadata is confirmed.

## Release priority 1 — Local subtitle discovery with online completion

**Implementation progress (2026-12-05):** Extended the existing sidecar action recursively for SRT/ASS/SSA and paired IDX/SUB, and moved its preparation ahead of online subtitle lookup. Retained embedded/local coverage now limits online searches to missing selected languages. Text tracks (including text-to-tx3g conversion) show blue checks; bitmap-only OCR shows green checks; successful online additions show green plus, or blue plus when retained text subtitles are also present. Help text identifies formats, languages, conversion, preservation, and remaining gaps. VobSub originals are retained alongside OCR copies when no text version exists. **PGS limitation:** the current MP4 writer cannot preserve PGS unchanged; OCR to tx3g is supported, and help text explicitly states that originals cannot be copied. No original framework sources were changed. Normalized local identity matching and per-language ranking now have regression coverage, including differently named Hitchhiker and White Christmas examples. Restored-download editor rows and cancellation/settings-refresh handling now have regression coverage. Settings refresh preserves valid selections and serializes working-file updates behind in-flight imports; Stop/removal invalidates work and cancels provider requests/downloads.

**Goal:** Find matching subtitle files beside each queued media file or in its subfolders, automatically select/import the appropriate tracks according to the user's subtitle preferences, and use online lookup to fill any remaining selected languages.

- [x] Review the existing local sidecar subtitle action and working-file import pipeline before extending them. Reuse shared selection, language normalization, removal-policy, and track-naming behavior rather than creating a second independent subtitle system.
- [ ] Search the media file's own folder and subfolders for supported subtitle files. Define recursion, hidden/package-folder exclusions, sandbox access, and handling of unreadable folders without searching unrelated parent directories.
- [x] Match subtitles to the particular movie or TV episode using normalized filename identity, explicit season/episode markers (including Part N of M versus Episode N), year, language tags, and available queue/embedded TV metadata. Ignore folder names, punctuation, language suffixes, and technical release suffixes. Reject explicit conflicts and skip unlabeled identities or competing years/seasons that cannot be resolved. Rank matching tracks per requested language, choosing one text track (SRT preferred on equal identity scores) and one bitmap counterpart.
- [x] Automatically select the best appropriate local tracks for the user's selected languages and import them into the queue item's working MP42File before disk save. Respect subtitle removal/retention preferences and avoid duplicate imports during refresh, editing, retry, or archive restoration.
- [x] Preserve existing subtitle tracks for selected languages. If a selected language is already present in the file and is being retained, do not replace it or add another track for that language from local discovery or online lookup.
- [x] Determine selected-language coverage after accounting for retained embedded tracks, imported local tracks, and removal settings. A track scheduled for removal must not satisfy language coverage.
- [x] If retained/local text subtitles satisfy the requested languages, show a **blue checkmark** and skip online replacement searches. Bitmap-only sources requiring OCR show a green checkmark.
- [x] If the user selected multiple languages and only some are available locally, still run the configured online lookup for the missing selected languages. Preserve successful local selections while searching/downloading the remainder.
- [x] Show a **blue plus** when retained embedded/local text subtitles are supplemented with online additions for missing languages; download-only or bitmap-only additions remain green plus.
- [x] Define partial-result presentation when some languages remain unavailable or online lookup fails/is unconfigured. Preserve usable local tracks and identify covered/missing languages in the editor and help text; do not show a successful online addition merely because a search was attempted.
- [x] Update subtitle editor rows and tooltips to show embedded, local, online, and unavailable language outcomes consistently. Keep the summary icon consistent with the actual tracks in the working file.
- [x] Integrate discovery and any required online completion with queue readiness, cancellation, and unattended AppleScript processing. Do not allow processing to race required scanning/import work or apply stale results after metadata/settings changes.
- [x] Add regression coverage for mixed folders, multiple episodes, nested subtitle directories, language variants, complete/partial local coverage, online completion, duplicate prevention, removal settings, and the blue checkmark/blue plus transitions.

**Cancellation/refresh verification (2026-12-06):** Stop, removal, retry, identity changes, and settings changes invalidate old lookup generations. Cancellation reaches all four providers' HTTP search requests and async downloads; local scanning checks cancellation and guards its final model commit. Refresh waits for active imports/startup preparation, retains valid downloaded/local selections, drops deselected staged languages, and discovers newly selected local languages. Required refresh/download work participates in queue readiness and unattended start waiting. Imports invalidated after they begin are rolled back before refresh proceeds. The Start/Stop toolbar offers Stop while subtitle work is active. Regression suite: 68 cases, 64 passed and four existing expected parser failures.

**Remaining release verification:** Real sandbox access to nested folders, live-provider Stop/settings-change batches, and full OCR/saved-output checks remain manual validation items. The recursive scanner already skips hidden/package/symlink paths, ignores unreadable descendants, and stays below the media directory; the folder-access checklist item remains open until sandbox behavior is verified.

**Acceptance:** Existing retained subtitle tracks for selected languages take precedence and are not replaced or duplicated. Matching local subtitle files are automatically selected and added for missing selected languages according to user preferences. Successful retained/local text coverage shows a blue checkmark; bitmap-only OCR shows green. Missing selected languages still receive an online lookup; successful additions alongside retained text show blue plus, and download-only/bitmap-only additions show green plus. Wrong-file subtitles and duplicate tracks are not silently attached, and unavailable languages do not discard successful local results.

## Release priority 2 — General custom metadata and standard-field coverage

**Goal:** Refactor custom metadata so arbitrary iTunes freeform (`----`) items can be added ad hoc through a general collection, without adding a dedicated property or variable for each field. Minimize changes to MP42Foundation.

- [ ] Before 1.0, examine whether queue setup reads the episode name from embedded file metadata. When present, populate the episode name in the Name combo immediately, without waiting for the online information lookup; preserve the underlying series/season/episode lookup values.
- [ ] Before 1.0, review Subler’s original metadata parser against Moover’s `MetadataParser.swift` for potentially duplicated logic. Identify overlap and reuse or consolidate the existing implementation where appropriate, preserving behavior and regression coverage.
- [x] Inventory existing custom metadata properties, their readers/writers, queue/editor storage, and persistence paths. Identify which can be replaced by collection entries without changing behavior.
- [x] Compare lightweight representations: a dictionary of small value objects, a dictionary of tuples, and an ordered collection keyed by namespace/name. Account for type, text/binary values, repeated values, language, and file-level versus track-level scope before choosing the simplest adequate model.
- [x] Present implementation alternatives ordered by impact on MP42Foundation before selecting an approach:
  - **App-side adapter/additions:** use the existing generic metadata representation and read/write facilities wherever they suffice; keep the collection and convenience APIs in Moover.
  - **Minimal generic bridge:** if the public framework APIs cannot represent or persist arbitrary freeform items, add only a reusable generic read/write or enumeration bridge, with no field-specific properties.
  - **Framework collection:** if round-trip preservation cannot be achieved with an adapter/bridge, expose a generic collection in MP42Foundation and migrate existing custom fields to it. Document why the smaller alternatives are insufficient.
- [ ] Define stable namespace/name keys and lossless value handling; preserve unknown items and avoid collisions, duplicate writes, or silently converting binary data into text. Provide a migration path for existing Moover custom metadata.
- [ ] Review Apple/iTunes/QuickTime metadata and Matroska (MKV) tags and track properties. Build a source-to-destination inventory of commonly used descriptive, release, technical, language, accessibility, and identifier fields.
- [ ] Identify standard QuickTime/MP4 atoms that are currently missed or left unfilled despite available source data. Populate every applicable standard field with a valid, semantically equivalent value; use freeform items for data without an appropriate standard representation.
- [ ] Distinguish writable descriptive metadata from structural/codec facts. Do not invent missing values or rewrite technical atoms merely to make the inventory look complete.
- [ ] Verify reading, editing, saving, queue archiving/restoration, and MP4/MKV-import round trips, including unknown freeform items, repeated values, Unicode, and binary values.
- [x] Add `----:com.moover:ORIGINAL_HASH` for the original file's OpenSubtitles movie hash. Reuse the existing cached queue hash; preserve valid embedded original values through editing/remux/save/reopen and use them for future subtitle checks, falling back to calculating the current file's hash only when unavailable/invalid. Keep provenance and any required original size consistent. Verify persistence, queue restoration and outgoing lookup requests. Hash embedding/reuse and UI-load query handling are implemented; see completion notes below. **Preservation is mandatory:** an existing ORIGINAL_HASH entry must never be overwritten by a newly calculated hash, across saves or recodes. Populate only when absent. Preserve invalid/unrecognized stored entries too; validation/fallback for lookup is separate from storage. Test with different stored and calculated hashes.
- [ ] Reconcile implementation decisions with `Plans/Technical and Release Metadata Read Write Plan.md` and the output filename formatting plan so the same values and provenance are reused.

**Acceptance:** Adding a new arbitrary `----` field requires a collection entry rather than new field-specific code. Existing/unknown custom data survives round trips. The mapping review documents standard fields populated, unavailable data, and unsupported mappings. The chosen implementation explains and minimizes any MP42Foundation changes.

**Review (2026-12-06):** [Custom Metadata Review](Custom%20Metadata%20Review.md) records the inventory, three implementation alternatives, proposed ordered raw-value collection, mapping gaps and verification sequence. Recommended: minimal generic framework persistence with Moover convenience APIs in additions; a zero-framework-change staged-file adapter is also described. The subsequent generic implementation selects the minimal framework approach. Generic MP4/import/copy/archive/undo/protected-save tests now pass; detailed field mapping, MKV tag ingestion and official QuickTime user-data support remain open. The original review itself made no framework changes.

**Field scope (2026-12-06):** [Moover Metadata Field Inventory](Moover%20Metadata%20Field%20Inventory.md) tracks the 17 requested source/release/encoding/identifier fields, official Apple mappings, Apple freeform verification, MKV/other conventions, proposed `com.moover` fallbacks and existing implementation status. Prefer semantically correct official Apple fields; add framework handling where needed. Preserve existing namespaces for unknown originals and compatibility keys. Generic persistence is implemented; official QuickTime `©src`/`©fmt` support is also implemented. Filename release assignment and requested MKV tag/identifier mappings are implemented; field-specific UI and broader mapping audits remain open.

**Generic implementation (2026-12-06):** MP42Metadata now owns an ordered `freeformItems` collection of immutable namespace/name items and raw typed values. Unknown file-level `----` atoms preserve repeated occurrences, multiple/empty data lists, byte payloads, type-set identifiers and locale fields. Copy/merge, secure archives (including queue/protected-save copies), explicit removal and undo are covered. AVFoundation imports carry these values into new outputs. Existing known iTunes fields retain their semantic writers; unknown iTunMOVI dictionary members are preserved through remux. Clear Metadata removes custom entries. Moover text conveniences default to `com.moover`; nil removes a key and empty text is retained. Unsupported value writes fail the save rather than replacing existing output. Validation: build succeeds; 76 tests, 72 pass and four existing expected parser failures. Field-specific extraction, a general custom-field editor UI and the MKV tag bridge remain open. Official `©src`/`©fmt` support is covered by the follow-up below.

**Official source/format implementation (2026-12-06):** Added editable Original Source/Original Format items, direct moov/udta `©src`/`©fmt` read/write, AVF source import, copy/archive/undo and full clearing. Raw language records survive unchanged saves; edits preserve other translations. A bounded helper appends a changed moov without moving encoded samples, because the bundled library has no public user-data creation API. Limits and remaining legacy-script handling are documented in the field inventory. Build succeeds; 79 tests: 75 pass and four existing expected parser failures. Next: original filename and release-field extraction/assignment through the agreed mappings, followed by MKV tags.

**Release-field assignment (2026-12-06):** Original filename and existing rules-parser release evidence now populate the working file during queue preparation. Uses preserved original filename after output renaming; existing standard/custom values win. A single source fills official ©src; ambiguous source hints and edition/group/provider/revision/remux/hardcoded-subtitle evidence use the agreed com.moover keys with JSON provenance/schema. Unknown flags stay absent. Prepared-file identity and archived seed state prevent normal repeat prepares/restoration from undoing manual removals; explicit Clear Metadata reseeds. Field-specific UI, original-format inference, encoding-settings extraction, release-status semantics and MKV ingestion remain open. Build/test validation: 83 cases, 79 passed, four existing expected parser failures. Next: assigned/custom MKV tags and identifiers.

## Release priority 3 — Modular, multi-page settings

**Goal:** Replace the overly complex settings system with one page/tab for each major kind of data, while allowing each page to appear independently in a dialog.

- [ ] Inventory existing settings, defaults, storage, observers, and duplicate configuration UIs. Group them by responsibility and identify obsolete or overlapping controls.
- [ ] Propose the page structure around major data areas, including show/movie information and subtitles, with artwork, chapters, output naming, and processing/general settings grouped where appropriate.
- [ ] Define a small shared settings model and persistence boundary. Keep stored values, editing state, validation, and view layout separate; avoid adding more scattered preference reads and writes.
- [ ] Build each page as a reusable component that can be hosted both in the main multi-page settings window and alone in a dialog, using the same controls, validation, and behavior.
- [ ] Define Apply/Cancel and immediate-change behavior consistently. A standalone dialog must edit only its own settings and must not reset unrelated pages.
- [ ] Preserve existing user selections, provider credentials in user preferences, language ordering, and lookup/removal policies during migration. Define and test first-run defaults without resetting established preferences.
- [ ] Replace duplicated queue/editor setup screens with the reusable pages and verify how applied changes refresh pending queue work and status indicators.
- [ ] Verify page navigation, standalone presentation, keyboard/accessibility behavior, resizing, persistence, cancellation, and migration from existing preferences.

**Acceptance:** Settings are understandable by data area; every page can be displayed on its own without copying the UI or logic. Existing preferences migrate intact, and changes have clear, consistent effects on queued items.

## Release priority 4 — Lookup concurrency and UI responsiveness

**Goal:** Review threading across online lookups and choose the simplest execution model that keeps the UI interactive and respects service limits. Fast responses alone do not settle how slow, stalled, or cancelled requests should behave.

- [ ] Trace metadata, artwork, subtitles, and chapter work from queue construction through completion. Record where networking, decoding, file access, waits/semaphores, and UI updates run, including overlapping searches and downloads.
- [ ] Measure representative single-file and batch behavior, including slow responses and timeouts, before choosing a design. Review existing priority-inversion concerns and main-thread blocking as part of that investigation.
- [ ] Compare the user's proposed service-wide worker/serial execution, per-service-per-row work, and no-extra-thread approaches. Distinguish a literal thread from an async task or serial executor; do not assume each request needs its own thread.
- [ ] Evaluate async URLSession/task-based networking with bounded concurrent work as an alternative to dedicated threads. Compare latency, complexity, memory use, UI responsiveness, ordering, and cancellation across the options.
- [ ] Review per-provider rate limits, credentials/session sharing, pagination, retries, backoff, caching, and duplicate requests. Decide which operations must be serialized and which may overlap, with explicit per-service and overall concurrency limits if needed.
- [ ] Define request/resource timeouts and cancellation separately from scheduling. A timeout limits request duration; it does not by itself keep synchronous work off the UI thread. Include delayed and nonresponsive services in validation.
- [ ] Preserve queue readiness rules: wait only for enabled/configured required lookups, support deferred starts and unattended runs, and reject stale results after an item or its search inputs change.
- [ ] Keep UI updates on the main actor, isolate shared mutable state, and avoid semaphore waits or synchronous dispatch cycles that can stall the UI or deadlock cancellation.
- [ ] Present the measured tradeoffs and recommended execution policy before implementing a broad concurrency refactor. Reuse existing working code where it already meets the policy.
- [ ] Validate mixed-provider batches, provider failures, timeout/retry exhaustion, Stop, item removal, repeated edits, and clean shutdown; document concurrency limits and service-specific exceptions.

**Acceptance:** Lookup activity remains responsive under slow/failing services, concurrency is bounded and justified, cancellation works, and stale responses cannot overwrite newer selections. The selected design answers whether serialization is per service, per item, or unnecessary without introducing a thread for every request by default.

## Release priority 5 — Help text and state explanations

**Goal:** Review every help-text entry so users can understand the many possible file, lookup, editing, and processing states and know what action to take.

- [ ] Inventory tooltips, column-header help, status messages, dialogs, settings explanations, and editor help. Map each entry to the conditions that actually select it.
- [ ] Build a state-to-message matrix covering startup/not checked, scanning/searching/downloading/importing, disabled/unconfigured, existing data, new data, partial results, no matches, ambiguous matches, unsupported formats, errors, cancellation, skipped items, and completed processing.
- [ ] Include interactions with preferences: retaining/removing existing data, selected languages, local/embedded/online subtitles, incomplete language coverage, and optional or unavailable providers. Explain what will be kept, added, converted, or cleared rather than merely saying that data exists.
- [ ] Audit icon/color explanations alongside the messages, including none, blue checkmark, green plus, the planned mixed local/online blue plus, warnings, and errors. Ensure each explanation reflects the actual working-file contents and planned save behavior.
- [ ] Distinguish successful file saving from TV handoff outcomes, and interactive review from unattended skipping/reporting. Keep per-file and end-of-run messages consistent.
- [ ] Use concise, plain wording with a consistent order: current state, planned change or specific problem, then an available action where useful. Remove obsolete wording, contradictory instructions, redundant phrases, and unintended line breaks.
- [ ] Check coverage of state combinations and transitions so stale or generic help cannot imply success, preservation, or completion incorrectly. Reuse common message construction where it reduces inconsistencies without obscuring meaningful differences.
- [ ] Review localization, pluralization, filenames/language/provider names, accessibility descriptions, and text fit. Include the separate status-header abbreviation review in each supported language.
- [ ] Verify representative messages for each state and key combinations against the actual UI and maintain the state/message inventory as behaviors change.

**Acceptance:** Every supported state and important combination has accurate help text. Users can distinguish existing data from pending additions/removals, understand partial outcomes, and see the appropriate next action without relying on icon color alone.

## Post-1.0 TODO

- [ ] Check out [XEM](https://github.com/NMe84/xem).
- [ ] Revisit whether both `MKV_TAGS` (parsed JSON snapshot) and `MKV_TAGS_EBML` (raw tag payloads) are needed; confirm their consumers and remove redundant storage if appropriate.
- [ ] Preserve/rewrite unknown QuickTime `mdta` and `ilst` fields in their native output locations so other applications can read them. Include camera/lens, location, vendor and future Apple keys; retain types, localization, repeated values and indexed-key relationships without overriding edited standard fields. **Deferred by user decision (2026-12-06); not a 1.0 release blocker.** Version 1.0 retains the existing read-only source snapshots in Moover freeforms.

## Independent backlog

Add spontaneous or currently unclassified ideas here. Move an item into a stage when it clearly contributes to that stage; leave it here if it is unrelated or needs more context.

- [ ] Check available space on the destination drive before and during saves, accounting for temporary working copies and expected output size. Warn the user when space is low and prevent or stop saving safely when there is insufficient space; preserve the source and any existing output.

- [ ] Review the queue status headers (Con, Vid, Aud, Inf, Art, Sub, Cha) in every supported language. Check that localized abbreviations are understandable and fit fully at the shared compact column width; adjust translations or sizing where needed.

- [ ] Add future ideas here.

## Decisions and open questions

Record decisions here as they are made so implementation tasks have a clear basis.

- **Open:** Which metadata sources and file context should be checked during identification?
- **Open:** What confidence or ambiguity rules should trigger a user prompt?
- **Open:** Which missing fields block saving or TV-app handoff, and which remain warnings?
- **Open:** Should the queue support inline editing for all primary metadata fields or open a focused metadata panel?
- **Open:** How should batch processing proceed when some files are clear matches and others need review?

## Plan maintenance

- Keep Stage 1 first; it establishes the queue as the normal entry point.
- Add work to an existing stage when it advances that stage's goal.
- Use the Independent backlog for unrelated ideas, then review it for priority and placement periodically.
- When a new task changes the order, scope, or acceptance criteria of a stage, update this document before treating the task as committed work.


**MKV tags and identifiers (2026-12-06):** Requested assigned/custom tags, scope-aware identifiers, repeated/localized credits and source preservation are implemented. Readable records use com.moover:MKV_TAGS; complete ordered Tag payloads use com.moover:MKV_TAGS_EBML, including fields the parser cannot interpret. TVDB series/episode/movie IDs stay separate; conflicting IDs are not promoted to lookup keys. Validation: 89 tests, 85 passed, four existing expected parser failures. See the field inventory for limits. Next: ORIGINAL_HASH capture/preservation and future-lookup reuse; existing embedded MKV hash text already passes through unchanged.


**Original subtitle hash (2026-12-06): complete.** Queue setup/preparation stores cached source hashes only for absent ORIGINAL_HASH entries. Existing values survive clear/save/remux and queue restoration; valid originals are preferred by subsequent lookups, invalid originals remain unchanged with a separate lookup fallback. Preserved original filenames are used in lookup requests. Tests: 91 total, 87 passed, four existing expected parser failures. See the inventory for source-size and recoding-test limits.


**UI load/query verification (2026-12-06):** Early embedded-query construction now recognizes a valid ORIGINAL_HASH even without catalog IDs and carries ORIGINAL_FILENAME. Queue hash caching reads embedded metadata before calculating, including calls made before a working MP42File exists. The original filename is cached/archived for that early path. Tests assert zero calculator calls for stored valid hashes and verify the exact OpenSubtitles moviehash and original-filename query parameters without network requests. Full suite: 92 tests, 88 passed, four existing expected parser failures.


**Metadata editor and sets (2026-12-06): complete.** Custom fields are visible/editable in the existing document/queue editor and Settings → Sets; arbitrary namespace/name fields can be added and repeated values retained. Saved sets include custom typed values and share editor/queue application semantics. Original hash remains read-only/protected and source-only identity/snapshot entries are excluded from reusable sets. Settings Done saves immediately; first-run set storage and failure handling are fixed. Validation: 95 tests, 91 passed, four expected parser failures. Remaining metadata work: broader standard-field/source mapping audit, registry/migration reconciliation and representative external-media verification.


**Standard metadata audit (2026-12-06):** [Coverage audit](Standard%20Metadata%20Coverage%20Audit.md) records standard reader/writer/import paths, tested groups and remaining format-specific gaps. Fixed missing account-kind writing, compilation removal, duplicate podcast precedence and missing iTunes U read/editor registration; AVF imports pcst. Supplied descriptive/TV/sort/store fields now have generated new-output and metadata-only round trips. Suite: 98 tests, 94 passed, four expected parser failures. Remaining: dedicated MOV/mdta date/author semantics and unknown key preservation; track-level and representative-media checks. The broader metadata audit stays open until those are resolved or explicitly scoped out.


**QuickTime import audit (2026-12-06):** Fixed mdta Author/Artist mapping and separated creation timestamps into CREATION_DATE instead of Release Date, including a legacy-udta fallback. Complete file-level meta/other udta atoms now survive import/archive/remux as ordered read-only QT_MOOV_META/QT_UDTA_META/QT_UDTA_ITEMS binary source snapshots. Snapshots are not copied into reusable sets or recursively recaptured; explicit clear removes them. Native rewriting of unknown mdta/ilst keys remains out of scope for this preservation bridge. See the standard coverage audit for the 64 MiB reader limit, semantics and external-app visibility. Tests: 100 total, 96 passed, four existing expected parser failures. Remaining audit work is track-level/representative external media validation with native unknown-key rewriting deferred to post-1.0.


**Track metadata audit (2026-12-06):** [Track preservation audit](Track%20Metadata%20Preservation%20Audit.md) records fixes and scope. MKV enabled/default selection now works; modern accessibility/original/commentary flags are read and retained as appropriate standard/custom track characteristics. Alternate-group normalization respects source-disabled/non-default subtitle choices. Presence-aware mastering import retains supplied zero values, and partial content-light descriptors survive. Real generated H.264 samples remain identical through metadata-only save/archive/remux with color/HDR descriptors. Suite: 104 tests, 100 passed, four existing expected parser failures. Remaining: representative external-media/playback verification, dynamic HDR/forced-association edge cases with native unknown QuickTime-key rewriting deferred to post-1.0.


**Representative media validation (2026-12-06):** [Results](Representative%20Media%20Validation.md) cover five real MP4/M4V/MKV inputs, all remuxed to temporary outputs. Expanded track comparisons found/fixed missing AAC mono/stereo layout tags on reopen. Final preservation: 5/5 pass, all source SHA-256 values unchanged, 3/3 applicable MP4/M4V compressed-video digests identical. Driver/report retained for reuse. Automated suite: 105 tests, 101 passed, four existing expected failures. Playback stays open because standalone decoding also fails on unmodified originals; no real MOV/HDR samples were available in this corpus. These remaining checks are not marked complete.


**Settings and subtitle source controls (2026-12-06):** General's launch/window controls removed from the UI while retaining stored preferences; new installs do not show the open panel. Added Subtitles, Chapters and Accounts tabs; ChaptersDB.com is the fresh-install chapter provider. Subtitle languages are global and appear above independent local-file and VobSub OCR switches. Optional indented “And keep the VobSub” retains originals used for OCR; disabling OCR permits online text fallback. Local search only scans for missing text languages, shares its preference with the existing queue shortcut, and preference changes remove staged sidecars/OCR copies while preserving originals. Queue archives retain reversible VobSub staging and accept old subtitle policies. Validation: 113 tests, 109 passed, four existing expected parser failures. Actual OCR output/playback is not exercised by these model tests.

**Subtitle removal controls (2026-12-06):** Removal options now follow the online lookup group. “Remove all VobSub” is independent of online lookup and overrides keeping originals; its checkbox disables “And keep the VobSub.” Removal runs after OCR staging, preserving generated tx3g and existing text tracks, and is reversible across queue archives. Validation: 116 tests, 112 passed, four existing expected failures.

**Metadata settings tab (2026-12-06):** Added Metadata immediately after General, separate from Fields. Moved Apple Intelligence and fetch/provider/language/artwork controls out of General/queue pop-up. Added independent original hash/filename additions, enabled by default for existing behavior, plus Remove existing metadata at the bottom. Identity additions only fill absent entries; captured existing values (including empty/binary data) survive clear and queue archives even with additions disabled. Fetch preferences read the shared defaults so an existing queue controller does not overwrite new tab edits. Validation: 122 tests, 118 passed, four existing expected failures.
