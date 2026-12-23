#!/bin/zsh
# Builds Bryathlon.app without Xcode: swift build + an Info.plist + an ad-hoc signature.
# macOS needs the bundle's NSBluetoothAlwaysUsageDescription to grant Bluetooth access.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release --product Bryathlon
BIN="$(swift build -c release --show-bin-path)/Bryathlon"
APP="build/Bryathlon.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Bryathlon"

# App icon: assets/AppIcon-1024.png (drawn by scripts/make-icon.swift) -> AppIcon.icns
ICONSET="build/AppIcon.iconset"
rm -rf "$ICONSET"; mkdir -p "$ICONSET"
for sz in 16 32 128 256 512; do
    sips -z $sz $sz assets/AppIcon-1024.png --out "$ICONSET/icon_${sz}x${sz}.png" >/dev/null
    sips -z $((sz * 2)) $((sz * 2)) assets/AppIcon-1024.png --out "$ICONSET/icon_${sz}x${sz}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
# Home-screen photo (optional): assets/home-background.jpg -> Resources/HomeBackground.jpg, max 2560 px wide
if [ -f assets/home-background.jpg ]; then
  sips -Z 2560 -s format jpeg assets/home-background.jpg --out "$APP/Contents/Resources/HomeBackground.jpg" >/dev/null
fi
# Lime Rock's surveyed ground, trees and aerial photo (see scripts/maps/limerock)
cp -R assets/limerock "$APP/Contents/Resources/limerock"
# Menu music, lossless so it loops without a gap (made by scripts/menu-music.swift)
cp assets/menu-music/breakaway-tight.m4a "$APP/Contents/Resources/MenuMusic.m4a"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>Bryathlon</string>
    <key>CFBundleIdentifier</key><string>local.biketrain.app</string>
    <key>CFBundleName</key><string>Bryathlon</string>
    <key>CFBundleDisplayName</key><string>Bryathlon</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.7</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSBluetoothAlwaysUsageDescription</key>
    <string>Bryathlon connects to your trainer, heart rate strap and Zwift Click over Bluetooth.</string>
</dict>
</plist>
PLIST
# Sign with the stable local certificate when it exists: macOS then sees every rebuild as the
# same app and keeps its Bluetooth/Documents permissions. Ad-hoc signing (fallback) changes each build.
IDENTITY="$(security find-identity -p codesigning 2>/dev/null | awk '/"Bryathlon Local Signing"/ {print $2; exit}')"
if [[ -n "$IDENTITY" ]]; then
    codesign --force --sign "$IDENTITY" --identifier local.biketrain.app "$APP"
else
    echo "warning: 'Bryathlon Local Signing' certificate not found; ad-hoc signing (permissions reset each build)"
    codesign --force --sign - "$APP"
fi
echo "Built $APP"
