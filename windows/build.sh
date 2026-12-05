#!/bin/zsh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
mkdir -p "${ROOT}/build"
cd "${ROOT}/windows"
GOOS=windows GOARCH=amd64 CGO_ENABLED=0 go build -ldflags="-H=windowsgui -s -w" -o "${ROOT}/build/chromabridge-win.exe" .
echo "Built: ${ROOT}/build/chromabridge-win.exe"
ls -lh "${ROOT}/build/chromabridge-win.exe"
