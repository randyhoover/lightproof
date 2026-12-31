# Changelog

Notable changes are listed here, in the [Keep a Changelog](https://keepachangelog.com) style.
There are no releases yet.

## Unreleased

### Added
- Project plan, documentation, license and security policy
- Contributing guide, code of conduct and authors list
- Swift package with a core library, tests and a `lightproof` command that shows help and version
- Safe ExifTool runner: fixed locations, ownership checks, version 13.50 or later
- Source scan that groups RAW, JPEG and XMP files and reads capture date and camera
- `lightproof plan` previews an import into dated folders without writing anything
- `--use-create-date` files film scans by CreateDate
- `--roll` takes a JSON or CSV roll sheet, files scans in `Film/YYYY/date_stock_camera/` and
  previews their metadata
- `apply` writes the roll sheet into the verified copies, or into XMP sidecars for proprietary RAW
- `lightproof apply` runs a previewed import: verified copies, nothing overwritten
- `--move-sources` moves sources into a review folder after every copy is verified
- Every step of a run is logged on the Mac before it is taken
- `lightproof undo` previews and undoes a run, also after a crash, using a review folder or the Trash
- Mac app that previews an import from a source and destination folder, writing nothing
- The app applies a previewed import with progress and per-file failures, can move sources, and
  previews and undoes the last run using a review folder or the Trash

### Fixed
- `.gitignore` could let private files be committed from `docs/images/`
