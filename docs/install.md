---
title: Install
---

There is no release yet.

## Planned requirements
- macOS 15 or later
- [ExifTool](https://exiftool.org) 13.50 or later
- Lightroom Classic, only for the plug-in

Install ExifTool with the official macOS package from exiftool.org, which puts it in `/usr/local/bin`.
Lightproof does not search `PATH`, so a Homebrew copy in `/opt/homebrew` is not used. It refuses a
copy in `/usr/local/bin` that anyone other than root can change. On Intel Macs, Homebrew often makes
that folder writable by your account.

Releases will be signed and notarized, with SHA-256 checksums published beside each download.

[Home](index.md)
