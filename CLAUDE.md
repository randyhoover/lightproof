# Lightproof

macOS-only, open source tools for sorting photos, tagging film scans and organizing Lightroom Classic.
Status: planning done, no code yet. Full plan: @PLAN.md

## Working with me
- Be direct and concise, and explain why.
- Ask before assuming.
- Security comes first.

## Rules that must not break
- Preview first; nothing changes until Apply.
- Copy, then verify with SHA-256. Never format a card.
- Never overwrite or delete. Log every change for undo.
- Copy by default; move sources only on request, after verification. Details in PLAN.md.
- Require ExifTool 13.50+ at a fixed path (CVE-2026-3102).
- Pass process arguments as a list, never through a shell; use full paths.
- Never write to the .lrcat file.
- No network access, accounts or telemetry.
- Never commit real photos, GPS data, serial numbers, personal paths or signing keys.
- Ask before pushing, publishing or changing repository settings.
