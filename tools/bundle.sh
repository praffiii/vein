#!/bin/sh
# Builds vein and packs it as build/vein.app, and build/vein.zip to share, with its icons, the script that runs its
# player and the licenses of what Blood builds in. macOS only lets an app with a reason string be found on the local
# network, which connecting an account needs.
set -eu
cd "$(dirname "$0")/.."
app=build/vein.app
version=$(sed -n 's/^    version: "\(.*\)"$/\1/p' package.blood)
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/licenses/blood"
cp mac/player.sh mac/logo.svg "$app/Contents/Resources/"
cp LICENSE "$app/Contents/Resources/licenses/"
blood=$(dirname "$(realpath "$(command -v blood)")")
cp "$blood/LICENSE" "$blood/THIRD-PARTY-NOTICES.md" "$blood/UNICODE-LICENSE.txt" "$app/Contents/Resources/licenses/blood/"
icons=build/vein.iconset
mkdir -p "$icons"
for size in 16 32 128 256 512; do
    sips -s format png -z $size $size mac/icon.svg --out "$icons/icon_${size}x$size.png" >/dev/null
    sips -s format png -z $((size * 2)) $((size * 2)) mac/icon.svg --out "$icons/icon_${size}x$size@2x.png" >/dev/null
done
iconutil -c icns "$icons" -o "$app/Contents/Resources/vein.icns"
blood build vein.main -o "$app/Contents/MacOS/vein"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>local.vein</string>
    <key>CFBundleName</key><string>vein</string>
    <key>CFBundleExecutable</key><string>vein</string>
    <key>CFBundleIconFile</key><string>vein</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$version</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>26.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSLocalNetworkUsageDescription</key><string>Spotify finds vein on your network when you connect your account.</string>
    <key>NSBonjourServices</key><array><string>_spotify-connect._tcp</string></array>
</dict>
</plist>
PLIST
codesign --force --sign - "$app"
ditto -c -k --keepParent "$app" build/vein.zip
echo "$app"
