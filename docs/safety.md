---
title: Safety
---

These are the design rules for Lightproof. The software is still in development.

- Nothing changes until you have seen a preview and applied it.
- Copies are verified with SHA-256. Memory cards are never formatted.
- Files are never overwritten or deleted. Changes are logged so they can be undone.
- Source files are copied by default. You can choose to move them, after verification, into a review folder.
- Undo puts created files in a review folder (default) or the Trash, and leaves changed files alone.
- Proprietary RAW files are not rewritten; metadata goes in an XMP sidecar.
- No network access, accounts or telemetry.

## How `apply` works
- It shows the plan and waits for you to type `yes`. If a source file was added, removed or
  rewritten since the preview, it stops before writing anything.
- Each file is copied to a temporary name, checked with SHA-256, then given its final name. A file
  that already has that name is left alone.
- exFAT and FAT drives cannot do that last step at once. There, Lightproof first takes the name with
  an empty file, which fails if the name is in use, then puts the verified copy in its place.
- For film scans, the roll sheet is written after a copy is verified and before it gets its final
  name, so ExifTool only rewrites Lightproof's own temporary file. The new checksum is logged.
- If a copy fails or you press Ctrl-C, the unfinished copy goes into `Lightproof Review` in the
  destination. After a crash or power cut, the next preview lists what was left.
- With `--move-sources`, sources move only if every copy and check succeeded. They go into
  `Lightproof Review` beside the source folder, or inside it if it is the top of a drive.
- Copies keep the modification date, but not Finder tags or other extended attributes.

## Logs
- Each step of a run is written to a log, and flushed to the drive, before it is taken. If the log
  cannot be written, nothing more is done.
- Logs are in `~/Library/Application Support/Lightproof/Logs`, readable only by you. They hold file
  paths and checksums, and are never sent anywhere.

## How `undo` works
- `lightproof undo` picks the latest run that has something to undo, or the one you name. It shows
  what it would do and waits for you to type `yes`. This also works after a crash.
- Moved sources go back to their old place. Then the copies go into `Lightproof Review` in the
  destination, or into the Trash with `--trash`.
- A file that changed since the run is left where it is, as is a source whose old place is taken.
  Both are reported. So an XMP file you have since edited stays, even though its picture is removed.
- If a copy's source is gone or changed, the preview warns you: the copy may be the only one. Take
  care with `--trash`, since emptying the Trash loses it.
- Folders that a run created stay, as do unverified copies already set aside.

## The Mac app
- Apply works only after a preview, and carries out exactly that preview. Changing a folder, the
  event or the move option discards it.
- Undoing has its own preview, which shows where removed files will go.
- Stop, or quitting during a run, ends it after the current step. An unfinished copy is set aside,
  as with Ctrl-C.

No tool replaces a backup. Keep one.

[Home](index.md)
