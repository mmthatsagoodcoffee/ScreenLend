#!/bin/zsh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="${ROOT}/macos"
OUT="${ROOT}/build"
APP="${OUT}/ChromaBridge.app"
MENU_BIN="${APP}/Contents/MacOS/ChromaBridge"
SENDER_BIN="${APP}/Contents/Helpers/ChromaBridgeSender"
CLI_RES="${APP}/Contents/Resources/chromabridge"

rm -rf "${APP}"
mkdir -p "${APP}/Contents/MacOS" "${APP}/Contents/Helpers" "${APP}/Contents/Resources"

cat > "${APP}/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key>
  <string>ChromaBridge</string>
  <key>CFBundleIdentifier</key>
  <string>io.chromabridge.app</string>
  <key>CFBundleName</key>
  <string>ChromaBridge</string>
  <key>CFBundleDisplayName</key>
  <string>ChromaBridge</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>0.2.1</string>
  <key>CFBundleVersion</key>
  <string>3</string>
  <key>CFBundleIconFile</key>
  <string>ChromaBridge</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>LSUIElement</key>
  <true/>
</dict>
</plist>
PLIST

# 1. Build embedded ChromaBridgeSender helper (Virtual Display + Zero-Copy Capture + HEVC 4:4:4 HW Encoder)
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
  "${SRC}/Server.swift" \
  "${SRC}/main.swift" \
  -o "${SENDER_BIN}"

# 2. Build main ChromaBridge menu bar app (UI + Global Hotkey Cmd+Opt+Shift+W)
swiftc -O \
  -target arm64-apple-macos14.0 \
  -framework Cocoa \
  -framework Carbon \
  "${SRC}/MenuBar.swift" \
  -o "${MENU_BIN}"

# 3. Bundle CLI and App Icon inside ChromaBridge.app
cp "${ROOT}/cli/chromabridge" "${CLI_RES}"
chmod +x "${CLI_RES}"
if [[ -f "${ROOT}/assets/ChromaBridge.icns" ]]; then
  cp "${ROOT}/assets/ChromaBridge.icns" "${APP}/Contents/Resources/ChromaBridge.icns"
fi

codesign --force --deep --sign - "${APP}" >/dev/null 2>&1 || true
echo "Built unified app: ${APP}"
ls -lh "${MENU_BIN}" "${SENDER_BIN}"
