# Lightproof plan

## Decisions
- Swift: core engine, CLI, SwiftUI app on top, small Lightroom Classic (Lua) plug-in.
- macOS 15 or later.
- ExifTool does the metadata work. Releases bundle a pinned, checksum-verified copy, with its license
  notice, inside the app; the CLI ships in the app and uses the same copy. Lightproof looks only for
  that copy, then /usr/local/bin/exiftool (official installer, for development and the MVP).
  It never downloads or installs anything.
- GPL-3.0-or-later with an attribution term (see NOTICE.md).
- Docs: Markdown in /docs, GitHub Pages built-in Jekyll, deployed from main.
- Build and test on a Mac and on GitHub Actions macOS runners.
- Branch from `develop`, one small PR per issue; `develop` merges to `main` by PR.
- Bundle ID `com.clarionhoover.lightproof`. Distribute outside the App Store, signed with
  Developer ID Application and notarized (Developer ID Installer only if shipping a .pkg).
- Rename and move files BEFORE Lightroom import: the plug-in SDK cannot rename, move or delete photos.

## MVP
CLI and SwiftUI app with import and sort, and film scan EXIF. New imports only.
Duplicates, backup verification, the Lightroom plug-in and release signing come later.
Tracked in the MVP milestone on GitHub.

## Safety rules in detail
- **Sources:** import copies by default. Moving is an option: only after a copy is verified, the source
  file goes into a review folder on the same drive. Sources are never deleted, rewritten or renamed.
- **Copy and verify:** copy to a temporary name, verify SHA-256, write any metadata
  to that temporary copy and log its new checksum, then give it the final name without overwriting.
- **Existing names:** an identical file (same SHA-256) is skipped. A different file with the same name
  is left alone and the new copy gets a numbered suffix, shown in the preview.
- **Interrupted runs:** unverified partial copies are reported and moved to the review folder. Sources
  are not moved unless their copy was verified.
- **Undo:** created files go to a review folder (default) or the macOS Trash, as the user chooses, and
  moved sources return to their old place. Files changed since the run, or whose old place is taken,
  are left where they are and reported.

## Features
- Import and sort: cards and lab downloads; keep RAW, JPEG and XMP together.
  Digital: YYYY/YYYY-MM-DD_event/  Film: Film/YYYY/date_stock_camera/  (defaults, configurable)
- Film scan EXIF: roll sheet sets camera, lens, stock, ISO, lab, shoot date; writes to working copies;
  keep frame order by stepping the timestamp.
- Lightroom: hierarchical keywords, collections, color labels; preview; back up catalog first.
- Cleanup: duplicates by checksum, backup verification; report only, review folder on request.
- Proprietary RAW gets an XMP sidecar, never rewritten. JPEG and TIFF carry metadata in the file.

## Build order
1. Core engine and CLI: scan, plan, copy, verify, undo.
2. Film roll sheets and EXIF writing.
3. SwiftUI app. (MVP ends here.)
4. Duplicate finder and backup verification.
5. Lightroom plug-in, tested on a throwaway catalog.
6. Signing, notarizing, docs, release.

## Open questions
- After the MVP: also reorganize the existing Lightroom catalog?
- Where do originals and backups live?
