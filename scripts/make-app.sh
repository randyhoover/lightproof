#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Builds .build/Lightproof.app, signed only to run on this Mac. Release signing comes later.
set -eu

root=$(cd "$(/usr/bin/dirname "$0")/.." && pwd)
app="$root/.build/Lightproof.app"

/usr/bin/xcrun swift build --package-path "$root" -c release --product LightproofApp
built=$(/usr/bin/xcrun swift build --package-path "$root" -c release --show-bin-path)

# Only ever our own earlier build output.
/bin/rm -rf "$app"
/bin/mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
/bin/cp "$built/LightproofApp" "$app/Contents/MacOS/Lightproof"
/bin/cp "$root/scripts/Info.plist" "$app/Contents/Info.plist"
/bin/cp "$root/LICENSE" "$root/NOTICE.md" "$app/Contents/Resources/"
/usr/bin/codesign --force --sign - "$app"

echo "Built $app"
