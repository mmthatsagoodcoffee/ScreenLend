#!/bin/zsh
# Deploy ChromaBridge Windows receiver from macOS over SSH in one command.
# Usage: ./scripts/deploy-via-ssh.sh <user>@<windows-ip> [install_dir]
set -euo pipefail

if [[ $# -lt 1 ]]; then
  echo "Usage: $0 <user>@<windows-ip> [install_dir]" >&2
  exit 1
fi

WIN_SSH="$1"
WIN_DIR="${2:-C:\\ProgramData\\ChromaBridge}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

echo "[1/3] Cross-compiling chromabridge-win.exe on macOS..."
chmod +x "${ROOT}/windows/build.sh"
"${ROOT}/windows/build.sh"

echo "[2/3] Uploading binary and installer to ${WIN_SSH}..."
ssh "${WIN_SSH}" "powershell -NoProfile -Command \"New-Item -ItemType Directory -Force -Path '${WIN_DIR}' | Out-Null; Stop-Process -Name chromabridge-win,mpv -Force -ErrorAction SilentlyContinue\""
SCP_DIR="${WIN_DIR//\\//}"
scp "${ROOT}/build/chromabridge-win.exe" "${WIN_SSH}:${SCP_DIR}/chromabridge-win.exe"
scp "${ROOT}/scripts/install-win.ps1" "${WIN_SSH}:${SCP_DIR}/install-win.ps1"

echo "[3/3] Installing portable mpv and registering interactive Console Session task..."
ssh "${WIN_SSH}" "powershell -NoProfile -ExecutionPolicy Bypass -File \"${WIN_DIR}\\install-win.ps1\" -InstallDir \"${WIN_DIR}\" -LocalExe \"${WIN_DIR}\\chromabridge-win.exe\""

echo ""
echo "Remote Windows deployment complete!"
echo "Now configure Mac CLI:"
echo "  chromabridge init --win-ssh ${WIN_SSH} --win-dir '${WIN_DIR}'"
echo "  chromabridge mac"
