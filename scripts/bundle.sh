#!/usr/bin/env bash
# Builds a release Dalnok.app bundle in dist/.
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --product Dalnok
swift build -c release --product dalnok-scan
swift build -c release --product dalnok-plughost
APP=dist/Dalnok.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Dalnok "$APP/Contents/MacOS/Dalnok"
cp .build/release/dalnok-scan "$APP/Contents/MacOS/dalnok-scan" # plugin scanner (ADR-0009)
cp .build/release/dalnok-plughost "$APP/Contents/MacOS/dalnok-plughost" # out-of-process plug-in host (ADR-0014)
# Theme typefaces (SIL OFL), from the SwiftPM resource bundle; Fonts.swift registers them at launch.
FONTS=$(find .build/release/Dalnok_Dalnok.bundle -type d -name Fonts | head -1)
cp -R "$FONTS" "$APP/Contents/Resources/Fonts"
# The looks offered at first launch (captures of the generated demo project; regenerated with the README stills).
LOOKS=$(find .build/release/Dalnok_Dalnok.bundle -type d -name Looks | head -1)
cp -R "$LOOKS" "$APP/Contents/Resources/Looks"
# App icon: an Icon Composer document (layered, so macOS renders Liquid Glass, dark, clear and tinted variants).
# actool writes Assets.car (CFBundleIconName) plus AppIcon.icns for systems before macOS 26.
xcrun actool app/macos/Icon/AppIcon.icon --compile "$APP/Contents/Resources" --platform macosx \
  --minimum-deployment-target 14.0 --app-icon AppIcon --output-partial-info-plist /dev/null >/dev/null
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Dalnok</string>
  <key>CFBundleIdentifier</key><string>io.github.droper23.Dalnok</string>
  <key>CFBundleExecutable</key><string>Dalnok</string>
  <key>CFBundleIconName</key><string>AppIcon</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.4.0</string>
  <key>CFBundleVersion</key><string>5</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSMicrophoneUsageDescription</key><string>Dalnok records audio from your input devices.</string>
</dict></plist>
PLIST
codesign --force --sign - "$APP" >/dev/null
echo "built $APP"
# Keep /Applications/Dalnok.app current on the developer's Mac (skipped on CI or with DALNOK_NO_INSTALL=1).
# Swapped in with mv, so a copy that's already running keeps working until it's relaunched.
if [ -z "${CI:-}" ] && [ -z "${DALNOK_NO_INSTALL:-}" ]; then
  rm -rf /Applications/.Dalnok.app.new
  ditto "$APP" /Applications/.Dalnok.app.new
  rm -rf /Applications/Dalnok.app && mv /Applications/.Dalnok.app.new /Applications/Dalnok.app
  echo "installed /Applications/Dalnok.app"
fi
