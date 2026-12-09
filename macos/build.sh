#!/bin/zsh
# Builds build/ScreenLend.app (Apple Silicon, macOS 14+). Needs only Xcode Command Line Tools.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="${ROOT}/macos"
OUT="${ROOT}/build"
APP="${OUT}/ScreenLend.app"
VERSION="${SCREENLEND_VERSION:-0.1.0}"

rm -rf "${APP}"
mkdir -p "${APP}/Contents/MacOS" "${APP}/Contents/Helpers" "${APP}/Contents/Resources"

cat > "${APP}/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key>
  <string>ScreenLend</string>
  <key>CFBundleIdentifier</key>
  <string>io.github.screenlend.app</string>
  <key>CFBundleName</key>
  <string>ScreenLend</string>
  <key>CFBundleDisplayName</key>
  <string>ScreenLend</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>${VERSION}</string>
  <key>CFBundleVersion</key>
  <string>${VERSION}</string>
  <key>CFBundleIconFile</key>
  <string>ScreenLend</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>LSUIElement</key>
  <true/>
</dict>
</plist>
PLIST

# 1. Sender helper: virtual display, capture, HEVC 4:4:4 hardware encode, encrypted stream server
swiftc -O \
  -target arm64-apple-macos14.0 \
  -import-objc-header "${SRC}/BridgeHeader.h" \
  -framework Foundation \
  -framework CoreGraphics \
  -framework CoreVideo \
  -framework CoreMedia \
  -framework VideoToolbox \
  -framework IOSurface \
  "${SRC}/VirtualDisplay.swift" \
  "${SRC}/Encoder.swift" \
  "${SRC}/Capture.swift" \
  "${SRC}/Crypto.swift" \
  "${SRC}/Server.swift" \
  "${SRC}/main.swift" \
  -o "${APP}/Contents/Helpers/ScreenLendSender"

# 2. Menu bar app
swiftc -O \
  -target arm64-apple-macos14.0 \
  -framework Cocoa \
  -framework Carbon \
  "${SRC}/Crypto.swift" \
  "${SRC}/MenuBar.swift" \
  -o "${APP}/Contents/MacOS/ScreenLend"

# 3. App icon from the PNGs in assets/icon
ICONSET="${OUT}/ScreenLend.iconset"
rm -rf "${ICONSET}"
mkdir -p "${ICONSET}"
I="${ROOT}/assets/icon"
cp "${I}/icon-16.png"   "${ICONSET}/icon_16x16.png"
cp "${I}/icon-32.png"   "${ICONSET}/icon_16x16@2x.png"
cp "${I}/icon-32.png"   "${ICONSET}/icon_32x32.png"
cp "${I}/icon-64.png"   "${ICONSET}/icon_32x32@2x.png"
cp "${I}/icon-128.png"  "${ICONSET}/icon_128x128.png"
cp "${I}/icon-256.png"  "${ICONSET}/icon_128x128@2x.png"
cp "${I}/icon-256.png"  "${ICONSET}/icon_256x256.png"
cp "${I}/icon-512.png"  "${ICONSET}/icon_256x256@2x.png"
cp "${I}/icon-512.png"  "${ICONSET}/icon_512x512.png"
cp "${I}/icon-1024.png" "${ICONSET}/icon_512x512@2x.png"
iconutil -c icns "${ICONSET}" -o "${APP}/Contents/Resources/ScreenLend.icns"
rm -rf "${ICONSET}"

# Ad-hoc signature: enough to run locally, not notarized.
codesign --force --deep --sign - "${APP}" >/dev/null 2>&1 || true
echo "Built ${APP}"
ls -lh "${APP}/Contents/MacOS/ScreenLend" "${APP}/Contents/Helpers/ScreenLendSender"
