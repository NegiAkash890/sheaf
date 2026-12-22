#!/bin/bash
# Writes dist/appcast.xml, the update feed, for the DMG of this version. It is signed with the EdDSA key in the owner's
# login Keychain. Upload it to the same GitHub Release as the DMG: that is where the app looks for updates.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="$(tr -d '[:space:]' < VERSION)"
DMG="dist/Sheaf-${VERSION}-arm64.dmg"
[ -f "$DMG" ] || { echo "No $DMG. Run scripts/make-dmg.sh first."; exit 1; }
TOOL=".build/artifacts/sparkle/Sparkle/bin/generate_appcast"
[ -x "$TOOL" ] || { echo "Sparkle tools missing. Run swift build once."; exit 1; }
WORK="$(mktemp -d)"
cp "$DMG" "$WORK/"
[ -f dist/release-notes.md ] && cp dist/release-notes.md "$WORK/Sheaf-${VERSION}-arm64.md"   # shown in the update window
"$TOOL" --download-url-prefix "https://github.com/NegiAkash890/sheaf/releases/download/v${VERSION}/" "$WORK"
cp "$WORK/appcast.xml" dist/appcast.xml
echo "Wrote dist/appcast.xml"
