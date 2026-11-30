#!/bin/bash
# Builds "822.MOD.app" (universal: Apple Silicon + Intel) with ffmpeg inside.
# Expects ffmpeg binaries at build/ffmpeg-arm64 and build/ffmpeg-x86_64 (the workflow downloads them).
set -euo pipefail

APP_NAME="822.MOD"
BUNDLE_ID="com.passalacqua822.mod"
VERSION="${VERSION:-1.0}"
MIN_MACOS="13.0"

cd "$(dirname "$0")"
rm -rf "build/$APP_NAME.app"
mkdir -p build

for ARCH in arm64 x86_64; do
  swiftc -parse-as-library -O \
    -target "$ARCH-apple-macos$MIN_MACOS" \
    Sources/*.swift -o "build/app-$ARCH"
done

APP="build/$APP_NAME.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
lipo -create build/app-arm64 build/app-x86_64 -output "$APP/Contents/MacOS/$APP_NAME"
lipo -create build/ffmpeg-arm64 build/ffmpeg-x86_64 -output "$APP/Contents/Resources/ffmpeg"
chmod +x "$APP/Contents/MacOS/$APP_NAME" "$APP/Contents/Resources/ffmpeg"
[ -f Resources/crow.png ] && cp Resources/crow.png "$APP/Contents/Resources/crow.png"

ICON_LINE=""
if [ -f Resources/AppIcon.png ]; then
  ICONSET=build/AppIcon.iconset
  rm -rf "$ICONSET"; mkdir -p "$ICONSET"
  for S in 16 32 128 256 512; do
    sips -z $S $S Resources/AppIcon.png --out "$ICONSET/icon_${S}x${S}.png" >/dev/null
    D=$((S * 2))
    sips -z $D $D Resources/AppIcon.png --out "$ICONSET/icon_${S}x${S}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
  ICON_LINE="<key>CFBundleIconFile</key><string>AppIcon</string>"
fi

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>$APP_NAME</string>
  <key>CFBundleDisplayName</key><string>$APP_NAME</string>
  <key>CFBundleExecutable</key><string>$APP_NAME</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>$MIN_MACOS</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>CFBundleDevelopmentRegion</key><string>fr</string>
  $ICON_LINE
</dict>
</plist>
PLIST

# Ad-hoc signature (required for Apple Silicon; not an Apple notarization).
codesign --force -s - "$APP/Contents/Resources/ffmpeg"
codesign --force -s - "$APP"

(cd build && ditto -c -k --keepParent "$APP_NAME.app" "$APP_NAME.zip")
echo "OK -> build/$APP_NAME.zip"
