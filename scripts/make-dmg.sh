#!/bin/bash
# Packages dist/Sheaf.app into dist/Sheaf-<version>-arm64.dmg with a SHA-256 checksum.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="$(cat VERSION)"
[ -d dist/Sheaf.app ] || ./scripts/make-app.sh
STAGE="$(mktemp -d)"
cp -R dist/Sheaf.app "$STAGE/"
ln -s /Applications "$STAGE/Applications"
DMG="dist/Sheaf-${VERSION}-arm64.dmg"
[ -f "$DMG" ] && mv "$DMG" "dist/.old-$(date +%s).dmg"
hdiutil create -volname "Sheaf ${VERSION}" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
(cd dist && shasum -a 256 "$(basename "$DMG")" > "$(basename "$DMG").sha256" && cat "$(basename "$DMG").sha256")
echo "Created $DMG"
