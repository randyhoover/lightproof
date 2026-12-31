# Lightproof

Open source macOS tools for sorting photos, tagging film scans and organizing Lightroom Classic.

> **Status: in development.** There is nothing to download yet. The command line tool can preview,
> and the Mac app can preview, apply and undo an import, but both are new, so try them only on
> copies of your photos.

## Planned
First release goal ([MVP milestone](https://github.com/randyhoover/lightproof/milestone/1)), as a command line tool and a Mac app:
- Import and sort from cards and lab downloads
- Camera, lens and film stock metadata for scans

Later:
- Keywords and collections in Lightroom Classic
- Duplicate finding and backup verification

## Safety
These are the design rules: preview before any change, verified copies, no overwriting or deleting,
no network access. Details: [docs/safety.md](docs/safety.md). No tool replaces a backup.

## Requirements
- macOS 15 or later
- [ExifTool](https://exiftool.org) 13.50 or later
- Lightroom Classic, only for the planned plug-in

## Build from source
With macOS 15 or later and Xcode (Swift 6 or later):

```sh
swift build
swift test
swift run lightproof --help
swift run lightproof plan <source> <destination> --event "Event name"
swift run lightproof apply <source> <destination> --event "Event name"
swift run lightproof plan <scans> <destination> --roll roll.json   # see docs/film-workflow.md
swift run lightproof undo
```

The Mac app can preview, apply and undo an import. It has no film roll sheet form yet:

```sh
scripts/make-app.sh
open .build/Lightproof.app
```

## Documentation
<https://randyhoover.github.io/lightproof/>

## Contributing
Ideas, bug reports and pull requests are welcome. Start with [CONTRIBUTING.md](CONTRIBUTING.md) and the
[Code of Conduct](CODE_OF_CONDUCT.md). Report security problems privately, as described in
[SECURITY.md](SECURITY.md).

## License
GPL-3.0-or-later with an attribution term. See [LICENSE](LICENSE) and [NOTICE.md](NOTICE.md).
Authors are listed in [AUTHORS](AUTHORS).
