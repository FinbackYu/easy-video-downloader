#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

CONFIG="${1:-release}"
APP_PATH="${EVD_APP_OUTPUT_PATH:-$ROOT/build/Easy Video Downloader.app}"

echo "Building Swift package ($CONFIG)..."
swift build -c "$CONFIG"
BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"

if [ ! -f "$ROOT/Resources/AppIcon.icns" ]; then
  echo "Generating app icon..."
  TMP_ICON_DIR="$(mktemp -d)"
  swift "$ROOT/scripts/generate-icon.swift" "$TMP_ICON_DIR/icon-1024.png"
  ICONSET="$TMP_ICON_DIR/AppIcon.iconset"
  mkdir -p "$ICONSET"
  for spec in "16:16x16" "32:16x16@2x" "32:32x32" "64:32x32@2x" "128:128x128" "256:128x128@2x" "256:256x256" "512:256x256@2x" "512:512x512" "1024:512x512@2x"; do
    px="${spec%%:*}"
    name="${spec#*:}"
    sips -z "$px" "$px" "$TMP_ICON_DIR/icon-1024.png" --out "$ICONSET/icon_${name}.png" >/dev/null
  done
  mkdir -p "$ROOT/Resources"
  iconutil -c icns "$ICONSET" -o "$ROOT/Resources/AppIcon.icns"
  rm -rf "$TMP_ICON_DIR"
fi

echo "Assembling $APP_PATH"
rm -rf "$APP_PATH"
mkdir -p "$APP_PATH/Contents/MacOS" "$APP_PATH/Contents/Resources"
cp "$BIN_DIR/EasyVideoDownloader" "$APP_PATH/Contents/MacOS/EasyVideoDownloader"
cp "$ROOT/Resources/AppIcon.icns" "$APP_PATH/Contents/Resources/AppIcon.icns"

cat > "$APP_PATH/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>zh_CN</string>
  <key>CFBundleDisplayName</key>
  <string>Easy Video Downloader</string>
  <key>CFBundleExecutable</key>
  <string>EasyVideoDownloader</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>local.easyvideodownloader.macos</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>Easy Video Downloader</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>1.0.0</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>LSApplicationCategoryType</key>
  <string>public.app-category.utilities</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSSupportsAutomaticTermination</key>
  <false/>
</dict>
</plist>
PLIST

plutil -lint "$APP_PATH/Contents/Info.plist" >/dev/null
codesign --force --sign - --timestamp=none "$APP_PATH"
codesign --verify --deep --strict --verbose=2 "$APP_PATH"

echo "Done: $APP_PATH"
du -sh "$APP_PATH"
