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

**Goal:** Improve how Moover extracts a media identity from noisy filenames and turns confirmed metadata into a useful output filename. The `ParseVideoFilename` experiments on the Desktop are a starting point for the expanded parser.

- [x] Trace the current anime-specific and bundled Perl filename parsing paths and their use in metadata search.
- [x] Isolate filename interpretation into a dedicated parser component, separate from metadata lookup and file handling.
- [ ] Compare the existing Perl parser with the `ParseVideoFilename` experiments and decide which result fields to retain, including title, year, season, episode, episode title, and useful release details.
- [ ] Expand filename normalization and parsing to handle common noise, alternate episode notations, folders, and poor or misleading names.
- [ ] Use parent folder names and other available file context as additional candidates when the basename is incomplete.
- [ ] Return structured candidates and an indication of ambiguity rather than silently treating a weak parse as confirmed.
- [ ] Build suggested output filenames from confirmed metadata, with consistent title, year, and TV episode formatting.
- [ ] Add representative parser fixtures, including ambiguous names such as the 4K77 Star Wars releases.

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
- [x] Review queue behavior for duplicate files, files already being processed, and unsupported inputs.
- [x] Update the relevant menus and labels so the default workflow is clear.

**Acceptance:** Opening one or several supported media files starts the queue workflow. It does not create separate track-editor windows unless the user explicitly chooses the detailed editor.

### Stage 2 — Make queue metadata status visible

**Goal:** Let the user quickly see what is known, what is missing, and what needs review for each queued file.

- [ ] Add queue columns or an equivalent compact display for:
  - [ ] Media type: TV show, Movie, Home Video, and any other supported media types.
  - [ ] Season and episode numbers for TV episodes.
  - [ ] Artwork status.
  - [ ] Identification or metadata review status, including uncertainty.
- [ ] Define and implement the readiness rules that drive the queue name color: green for ready, yellow for minor issues, and red when conversion cannot proceed.
- [ ] Make missing values easy to distinguish from values that are present.
- [ ] Keep secondary fields such as show, movie, and episode descriptions available without letting them crowd the primary queue view.
- [ ] Define how long titles and missing values appear at narrow window sizes.
- [ ] Allow the user to inspect or edit metadata from the queue without requiring a track-editor window for routine corrections.

**Acceptance:** A user can scan the queue and identify the media type, episode identifiers where applicable, artwork status, and items needing attention.

### Stage 3 — Improve media identification and matching

**Goal:** Find the correct identity more often when filenames are incomplete, noisy, or misleading.

- [ ] Inventory the current filename parsing and online metadata search behavior.
- [ ] Identify additional useful context available to the app, such as parent folder names, existing file metadata, sidecar data, or related queued files.
- [ ] Try a controlled set of filename cleanup and variation strategies before deciding that no match is available.
- [ ] Search appropriate online sources with the candidate title and relevant episode or release context.
- [ ] Present plausible candidates with enough context for the user to choose between them.
- [ ] Track match confidence or another clear indication of certainty.
- [ ] Define how the app handles no results, conflicting sources, and multiple similarly named candidates.
- [ ] Avoid writing a guess into the output as if it were confirmed.

**Example motivating this stage:** The downloaded 4K77 Star Wars releases were named with variations of “4k77”. Subler did not find the film metadata, and the resulting files went to the TV app as Home Videos with no useful metadata. Moover should search more thoroughly, then stop and ask for clarification if it still cannot identify the film confidently.

**Acceptance:** Poor filenames trigger additional identification work or a clear review request. An unresolved file is not silently finalized with a misleading media type.

### Stage 4 — Guard save and TV-app handoff

**Goal:** Make the final result safe and predictable, especially when identification is incomplete.

- [ ] Map metadata completeness and match certainty to clear queue states.
- [ ] Decide which missing or uncertain fields should block a save or TV-app handoff, and which should only show a notice.
- [ ] Require a deliberate user choice before finalizing an unresolved item as Home Video.
- [ ] Make the intended media type visible before handoff.
- [ ] Preserve a clear path to correct metadata and retry without re-adding the file.
- [ ] Review batch behavior so one ambiguous item does not become an unnoticed bad result.

**Acceptance:** The user can see the intended media type and unresolved fields before handoff. Ambiguous identification cannot silently produce a misleading result.

### Stage 5 — Align automation and supporting interfaces

**Goal:** Make secondary interfaces describe and support the queue-first, metadata-focused workflow.

- [ ] Review AppleScript commands and terminology for queue-first behavior.
- [ ] Decide how scripts should report missing or ambiguous metadata and whether they can request user review.
- [ ] Update relevant menus, dialogs, preferences, and help text as the new workflow takes shape.
- [ ] Keep detailed track-editing commands available where they remain useful.
- [ ] Document behavior changes that affect existing automation.

**Acceptance:** Automation behavior and app language match the new workflow and do not imply that uncertain metadata is confirmed.

## Independent backlog

Add spontaneous or currently unclassified ideas here. Move an item into a stage when it clearly contributes to that stage; leave it here if it is unrelated or needs more context.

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
