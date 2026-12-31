# Contributing to Lightproof

Ideas and bug reports are welcome in [GitHub issues](https://github.com/randyhoover/lightproof/issues).
Report security problems privately, as described in [SECURITY.md](SECURITY.md).
Everyone taking part follows the [Code of Conduct](CODE_OF_CONDUCT.md).

## Making a change
1. Pick or open an issue, so the work is agreed before you start.
2. Branch from `develop`, for example `fix/2-gitignore` or `docs/17-repo-docs`.
3. Keep the pull request small: one issue where possible.
4. Open it against `develop` and link the issue. `main` is updated from `develop`.

GitHub only closes linked issues automatically on merges to `main`, so a maintainer closes them
after merging to `develop`.

## Build and test
You need macOS 15 or later and Xcode with Swift 6 or later. There are no third-party dependencies;
ask in an issue before adding one.

```sh
swift build
swift test
swift run lightproof --help
scripts/make-app.sh   # builds .build/Lightproof.app
```

Tests that run ExifTool use `/usr/local/bin/exiftool`, or the script named in
`LIGHTPROOF_TEST_EXIFTOOL`, and are skipped if there is neither.

New behavior needs tests, using made-up files only.

## Safety rules
Changes must keep these true:
- Preview first; nothing changes until Apply.
- Copy, then verify with SHA-256. Never format a card.
- Never overwrite or delete. Log every change for undo.
- Require ExifTool 13.50 or later at a fixed path.
- Pass process arguments as a list, never through a shell; use full paths.
- Never write to the Lightroom catalog file.
- No network access, accounts or telemetry.

## Keep private data out
- Never commit real photos, GPS data, serial numbers, personal paths or signing keys.
- Strip all metadata from images added under `docs/images/`, for example with
  `exiftool -all= image.jpg`.

## License
Contributions are accepted under the project's license: GPL-3.0-or-later with the attribution term
in [NOTICE.md](NOTICE.md).
