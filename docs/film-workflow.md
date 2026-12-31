---
title: Film workflow
---

_In development._

1. Put one roll's scans from the lab in a folder and leave those originals alone.
2. Write a roll sheet for it, as JSON or CSV.
3. Preview: `lightproof plan <scans> <destination> --roll roll.json`
4. Apply: the same with `apply`. The scans are copied and verified, then the
   roll sheet is written into the copies.

## Roll sheet
The file name must end in `.json` or `.csv`. It describes one roll.

| Field | Needed | Value |
| --- | --- | --- |
| `camera_make` | no | For example `Nikon` |
| `camera_model` | yes | For example `F3` |
| `lens` | no | For example `Nikkor 50mm f/1.4` |
| `stock` | yes | For example `Portra 400` |
| `iso` | yes | Whole number from 1 to 65535: the speed the film was shot at |
| `lab` | no | Who developed or scanned it |
| `shoot_date` | yes | `YYYY-MM-DD` |

JSON is one object. `iso` is a number and everything else is text:

```json
{
  "camera_make": "Nikon",
  "camera_model": "F3",
  "lens": "Nikkor 50mm f/1.4",
  "stock": "Portra 400",
  "iso": 400,
  "lab": "Example Lab",
  "shoot_date": "2024-05-06"
}
```

CSV is UTF-8 with commas: a header row of field names, in any order, and one row for the roll.
Put a value in double quotes if it has a comma or a quote in it, and double any quote inside.
A spreadsheet may rewrite dates when it saves, so check that `shoot_date` is still `YYYY-MM-DD`.

```csv
camera_make,camera_model,lens,stock,iso,lab,shoot_date
Nikon,F3,Nikkor 50mm f/1.4,Portra 400,400,Example Lab,2024-05-06
```

Lightproof refuses a sheet with unknown fields, missing or badly written values, control
characters, or text longer than 120 bytes. The camera and stock go into folder names, so they
cannot start with a dot or contain a slash or colon.

## What is written
Only new copies are written to. The scans, and files already in the destination, stay as they are.

- Camera make and model, lens, ISO and the date taken. With no `camera_make`, the scanner's maker
  is removed from the copy. With no `lens`, any lens entry stays. `CreateDate` is not changed.
- The keywords `Film: <stock>` and `Lab: <lab>`, beside any others.
- A caption such as `Film: Portra 400 (ISO 400). Lab: Example Lab.`, only if the scan has none.

JPEG, TIFF, HEIC and DNG carry this in the file. Other RAW files are not rewritten: it goes into an
XMP sidecar, which is created if needed. A scan that ExifTool cannot read is copied unchanged.

A tagged copy differs from its scan, so importing the same roll again adds numbered copies.

## Folders and names
The default is `Film/YYYY/date_stock_camera/`, for example `Film/2024/2024-05-06_Portra 400_Nikon F3/`.
Change it with `--layout`, using `{year}`, `{month}`, `{day}`, `{date}`, `{stock}`, `{camera}` and
`{event}`. Files keep the lab's names; a number is added only if a name is taken.

## Frame order
Frames are ordered by file name, with numbers compared as numbers, so `2` comes before `10`.
The first is timed at 12:00:00 on the shoot date and each one after it a second later.

[Home](index.md)
