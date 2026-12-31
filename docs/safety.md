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
- If a copy fails or you press Ctrl-C, the unfinished copy goes into `Lightproof Review` in the
  destination. After a crash or power cut, the next preview lists what was left.
- With `--move-sources`, sources move only if every copy and check succeeded. They go into
  `Lightproof Review` beside the source folder, or inside it if it is the top of a drive.
- Copies keep the modification date, but not Finder tags or other extended attributes.
- There is no undo or log yet.

No tool replaces a backup. Keep one.

[Home](index.md)
