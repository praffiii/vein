#!/bin/sh
# Builds vein and packs it as build/vein.app. macOS only lets an app with a bundle id and a
# reason string ask to control Spotify, so the bare binary is not enough.
set -eu
cd "$(dirname "$0")/.."
app=build/vein.app
mkdir -p "$app/Contents/MacOS"
blood build vein.main -o "$app/Contents/MacOS/vein"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>local.vein</string>
    <key>CFBundleName</key><string>vein</string>
    <key>CFBundleExecutable</key><string>vein</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>26.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSAppleEventsUsageDescription</key><string>vein shows what Spotify is playing and controls it.</string>
</dict>
</plist>
PLIST
codesign --force --sign - "$app"
echo "$app"
