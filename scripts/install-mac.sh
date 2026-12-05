#!/bin/zsh
# Install unified ChromaBridge.app + chromabridge CLI on macOS (Apple Silicon).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_DEST="${HOME}/.local/share/chromabridge"
BIN_DEST="${HOME}/.local/bin"

echo "[1/3] Building unified ChromaBridge.app (native Swift, zero dependencies)..."
chmod +x "${ROOT}/macos/build.sh" "${ROOT}/cli/chromabridge"
"${ROOT}/macos/build.sh"

echo "[2/3] Installing to ${APP_DEST}/ChromaBridge.app and ${BIN_DEST}/chromabridge..."
mkdir -p "${APP_DEST}" "${BIN_DEST}"
rm -rf "${APP_DEST}/ChromaBridge.app" "${APP_DEST}/ChromaBridgeSender.app" "${APP_DEST}/ChromaBridgeMenu.app"
cp -R "${ROOT}/build/ChromaBridge.app" "${APP_DEST}/ChromaBridge.app"
cp "${ROOT}/cli/chromabridge" "${BIN_DEST}/chromabridge"
chmod +x "${BIN_DEST}/chromabridge"

if [[ -d /opt/homebrew/bin && -w /opt/homebrew/bin ]]; then
  ln -sfn "${BIN_DEST}/chromabridge" /opt/homebrew/bin/chromabridge
fi

echo "[3/3] Done!"
echo ""
echo "Next steps:"
echo "  1. Run: chromabridge doctor"
echo "  2. Configure target Windows PC (optional for 1-click SSH switching):"
echo "     chromabridge init --win-ssh <user>@<windows-ip> --width 1920 --height 1080 --fps 60"
echo "  3. Deploy Windows side via SSH: ./scripts/deploy-via-ssh.sh <user>@<windows-ip>"
echo "     Or download ChromaBridge-windows-amd64.exe from GitHub Releases directly on Windows."
echo "  4. Launch ChromaBridge in menu bar (global hotkey Cmd+Opt+Shift+W): chromabridge menu"
