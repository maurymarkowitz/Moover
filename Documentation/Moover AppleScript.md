# Moover AppleScript automation

Use Moover's queue commands for unattended batches. Configure the output location, metadata, subtitle, chapter, and TV handoff preferences in Moover before running a script. Scripts use those preferences and operate on the whole queue, including any files already queued.

Open Moover's dictionary in Script Editor through **File → Open Dictionary** for command names and parameters. Existing command names and event codes are preserved.

## Add files and wait for processing

```applescript
tell application "Moover"
    add to queue {POSIX file "/Users/you/Movies/Example.mkv"}
    set runReport to start queue and wait
end tell
return runReport
```

Replace the example path with existing  media files. A single file reference or a list is accepted. Folders are expanded recursively for supported media, ignoring hidden entries. Files already queued are not added again. An empty folder or duplicate-only input may add nothing.

The entire argument is validated before insertion. Missing or empty arguments, malformed file references, non-file URLs, unsupported file types, and missing or unreadable paths produce scripting errors. Use file references such as `POSIX file`, rather than plain path strings. Errors can be handled normally:

```applescript
try
    tell application "Moover"
        add to queue {POSIX file "/Users/you/Movies/Example.mkv"}
        set runReport to start queue and wait
    end tell
    return runReport
on error errorMessage number errorNumber
    return "Moover error " & errorNumber & ": " & errorMessage
end try
```

If automatic start is enabled, a scripting insertion can start an unattended run immediately. `start queue and wait` joins an active run; it does not start a second worker. Joining an interactive run makes its remaining processing unattended, but does not dismiss a dialog that was already open.

## Unattended behavior

Script-started runs wait for required enabled/configured lookups, then process files without Moover's queue review or error dialogs.

- Uncertain metadata, Home Video or missing video type, and overwrite conflicts cause that file to be skipped. Existing files are left unchanged.
- Skipped items remain **ready** in the queue for later interactive correction and retry. There is no separate skipped item status.
- Processing failures are recorded and counted without a modal error alert.
- TV handoff failures are nonfatal and counted in the result instead of showing the end-of-run handoff dialog. Unattended handoff does not request new TV automation permission; unavailable consent is reported as a handoff failure.
- An ordinary interactive run retains its normal confirmation dialogs.

Authorize the application controlling Moover in macOS when setting up automation. A script's first attempt to control an app may require macOS consent independently of Moover's queue dialogs. Configure any desired TV automation permission interactively before unattended use.

## Completion report

`start queue and wait` returns text, for example:

```text
Completed: 8; Failed: 1; Skipped: 2; Cancelled: 0; Stopped: no; TV handoff failures: 1
```

| Field | Meaning |
| --- | --- |
| Completed | Items that finished processing in this run. |
| Failed | Items whose processing failed. |
| Skipped | Items declined automatically by the unattended policy, or explicitly skipped during an initially interactive portion of the run. |
| Cancelled | Items actively being processed when cancellation took effect. |
| Stopped | Whether Stop was requested for the run. |
| TV handoff failures | Saved files that could not be added to the TV app; these can also count as completed. |

Counts describe the run, not the current total queue. Items left unprocessed after Stop do not count as skipped. A run finishing does not mean every queued file succeeded. The text report contains counts, not a per-file error list; inspect retained rows and the application log for individual problems.

When no ready work remains, the result begins `No ready items.` followed by zero counts. Stopping a deferred start returns zero counts with `Stopped: yes`. A stop during processing returns after the worker finishes cancellation.

**Compatibility:** The waiting command previously returned the literal `Completed`. Scripts comparing against that string must use the new report. The dictionary now explicitly declares a text result.

## Start without waiting and poll

```applescript
tell application "Moover"
    start queue
    repeat
        set queueState to get queue status
        if queueState is not running and queueState is not waiting for lookups then exit repeat
        delay 1
    end repeat
    return queueState
end tell
```

`start queue` returns without a completion report. Use the waiting command when counts are required. Polling reflects the queue's current state rather than a particular run's history.

| Status | Value | Meaning |
| --- | --- | --- |
| idle | 0 | No run has started, and no requested start is waiting. |
| running | 1 | A worker is processing, including while it finishes cancellation. |
| completed | 2 | The worker finished normally; failures or skips may still have occurred. |
| waiting for lookups | 3 | A requested start is deferred until required startup lookups finish. Background lookups without a requested start do not produce this status. |
| stopped | 4 | A deferred start was cancelled, or a stopped worker has finished. |

Values 0–2 remain compatible with existing scripts. The new statuses are `waiting for lookups` and `stopped`; update polling loops that assumed only three possibilities. Starting a new run clears stopped state.

`stop queue` requests cancellation and returns immediately. Poll until the status stops being `running` to wait for the active worker. `remove completed items from queue` removes completed rows only, leaving skipped/failed/cancelled rows and all media files intact.

## Inspect queued items

```applescript
tell application "Moover"
    set queuedSources to sourcePath of every queue item
    return queuedSources
end tell
```

The read-only `queue item` collection exposes `id`, `name`, `status`, `sourcePath`, and `destinationPath`. IDs identify rows; paths are filesystem path strings. Item states are ready, editing, working, completed, failed, and cancelled. A ready item may be newly queued or retained after being skipped.

## Document and track-editing commands

These commands remain available for workflows that deliberately edit an open document. Optional `into` or `doc` parameters select a document; without one, commands use the frontmost document. They are separate from adding files to the queue.

| Command | Purpose |
| --- | --- |
| import file | Import tracks into an open document. |
| fetch metadata | Begin fetching and applying metadata to an open document. |
| fetch metadata candidates | Return display strings from a metadata search without applying them. |
| fetch and set metadata candidate | Search again and apply a 1-based result index. |
| organize alternate groups | Organize the document's track groups. |
| clear track names | Clear document track names. |
| prettify audio track names | Generate readable audio track names. |
| fix audio fallbacks | Update audio fallback settings. |
| save as | Begin a protected save to the given file; may show overwrite confirmation. |
| send to queue | Queue the working document with the given destination, then close its window. |
| close document | Close the document without prompting for unsaved edits. |

Metadata and track edits do not save automatically. The legacy fetch/apply and save-as commands start asynchronous operations and do not provide the queue's completion report; do not assume a following script statement waits for those operations. Candidate strings are descriptions, not stable result identifiers, and applying an index performs a new search whose order can change.

Use queue commands for unattended save/processing. The queue's automatic-skip policy does not make every legacy document command dialog-free. Protected saves build and validate a temporary full result before replacing existing output, so even an in-place edit needs temporary space for a full copy.
