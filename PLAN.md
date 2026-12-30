# Lightproof plan

## Decisions
- Swift: core engine, CLI, SwiftUI app on top, small Lightroom Classic (Lua) plug-in.
- ExifTool does the metadata work.
- GPL-3.0-or-later with an attribution term (see NOTICE.md).
- Docs: Markdown in /docs, GitHub Pages built-in Jekyll, deployed from main.
- Rename and move files BEFORE Lightroom import: the plug-in SDK cannot rename, move or delete photos.

## Features (all in first release)
- Import and sort: cards and lab downloads; keep RAW, JPEG and XMP together.
  Digital: YYYY/YYYY-MM-DD_event/  Film: Film/YYYY/date_stock_camera/  (configurable)
- Film scan EXIF: roll sheet sets camera, lens, stock, ISO, lab, shoot date; writes to working copies;
  keep frame order by stepping the timestamp.
- Lightroom: hierarchical keywords, collections, color labels; preview; back up catalog first.
- Cleanup: duplicates by checksum, backup verification; report only, review folder on request.
- Proprietary RAW gets an XMP sidecar, never rewritten. JPEG and TIFF carry metadata in the file.

## Build order
1. Core engine and CLI: scan, plan, copy, verify, undo.
2. Film roll sheets and EXIF writing.
3. Duplicate finder and backup verification.
4. SwiftUI app.
5. Lightroom plug-in, tested on a throwaway catalog.
6. Signing (Developer ID), notarizing, docs, release.

## Open questions
- New imports only, or also reorganize the existing catalog?
- Do the folder layouts match current habits?
- Where do originals and backups live?
- Oldest macOS version to support?
