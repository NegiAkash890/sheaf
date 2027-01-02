#!/bin/bash
# Builds dist/Sheaf.app from the Swift package. No Xcode project required.
#
# Signing:
#   default            ad-hoc signature (required to run on Apple Silicon). NOT notarised:
#                      Gatekeeper will warn on first open. See docs/INSTALL.md.
#   DEVELOPER_ID=...   sign with a "Developer ID Application: ..." identity + hardened runtime.
# Updates: the feed lives on GitHub Releases (independent of any website domain) and the public
# key is read from scripts/update-key.pub once it exists. Override with SU_FEED_URL / SU_PUBLIC_ED_KEY.
# Without a key the bundle has no updater and never contacts a server.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="$(cat VERSION)"
SU_FEED_URL="${SU_FEED_URL:-https://github.com/NegiAkash890/sheaf/releases/latest/download/appcast.xml}"
[ -z "${SU_PUBLIC_ED_KEY:-}" ] && [ -f scripts/update-key.pub ] && SU_PUBLIC_ED_KEY="$(tr -d '[:space:]' < scripts/update-key.pub)"
[ -z "${SU_PUBLIC_ED_KEY:-}" ] && SU_FEED_URL=""   # no key, no updater
# The updater offers a release only when this number is higher than the installed one. 0.1.6 was build 171, made in another
# repository with a longer history, so the count here starts from 200.
BUILD="${BUILD_NUMBER:-$((200 + $(git rev-list --count HEAD 2>/dev/null || echo 1)))}"
swift build -c release --arch arm64
BIN=".build/arm64-apple-macosx/release"
APP="dist/Sheaf.app"
mkdir -p dist
[ -d "$APP" ] && mv "$APP" "dist/.old-$(date +%s).app"   # never delete; old builds are moved aside
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$BIN/Sheaf" "$APP/Contents/MacOS/Sheaf"
# The names of functions are a third of the program and only help to read a crash report. They are kept beside the app instead:
#   atos -o dist/Sheaf-<build>.symbols -l <load address> <address>
cp "$BIN/Sheaf" "dist/Sheaf-$BUILD.symbols"
strip -rSTx "$APP/Contents/MacOS/Sheaf"
if [ -d "$BIN/Sparkle.framework" ]; then
  cp -R "$BIN/Sparkle.framework" "$APP/Contents/Frameworks/"
  install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP/Contents/MacOS/Sheaf" 2>/dev/null || true
fi
ICONSET="$(mktemp -d)/Sheaf.iconset"
swift scripts/make-icon.swift "$ICONSET" && iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/Sheaf.icns"
cp LICENSE THIRD_PARTY_NOTICES.md "$APP/Contents/Resources/" 2>/dev/null || true
# The cloth, paper and wheat the screens are drawn with.
cp -R Resources/Look "$APP/Contents/Resources/Look"
# The table of words Sheaf reads with. Without it a new library would need a downloaded model again, so the build stops here.
for F in words.bin model.bin names.txt; do [ -f "Resources/Reader/$F" ] || { echo "Resources/Reader/$F is missing"; exit 1; }; done
cp -R Resources/Reader "$APP/Contents/Resources/Reader"
rm -f "$APP/Contents/Resources/Reader/known.txt" "$APP/Contents/Resources/Reader/sees.bin"     # macOS finds names and looks at pictures itself
# The sample library (invented files, already read) for "Explore Sheaf with Sample Files".
if [ -f Resources/Sample/sample.sqlite ]; then
  mkdir -p "$APP/Contents/Resources/Sample"
  cp Resources/Sample/sample.sqlite "$APP/Contents/Resources/Sample/"
  cp -R "Resources/Sample/Sample Files" "$APP/Contents/Resources/Sample/"
fi
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Sheaf</string>
  <key>CFBundleDisplayName</key><string>Sheaf</string>
  <key>CFBundleIdentifier</key><string>${BUNDLE_ID:-app.sheaf.files}</string>
  <key>CFBundleExecutable</key><string>Sheaf</string>
  <key>CFBundleIconFile</key><string>Sheaf</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${BUILD}</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSHumanReadableCopyright</key><string>Apache License 2.0</string>
  <key>SUFeedURL</key><string>${SU_FEED_URL:-}</string>
  <key>SUPublicEDKey</key><string>${SU_PUBLIC_ED_KEY:-}</string>
  <key>SUAutomaticallyUpdate</key><false/>
  <key>SUEnableAutomaticChecks</key><false/>
  <key>SUAllowsAutomaticUpdates</key><false/>
</dict></plist>
PLIST
if [ -n "${DEVELOPER_ID:-}" ]; then
  codesign --force --deep --options runtime --timestamp -s "$DEVELOPER_ID" "$APP"
  echo "Signed with Developer ID. Notarise with: xcrun notarytool submit <dmg> --keychain-profile <profile> --wait"
else
  codesign --force --deep -s - "$APP"
  echo "Ad-hoc signed (not notarised)."
fi
codesign --verify --deep "$APP" && echo "Built $APP ($VERSION, build $BUILD)"
