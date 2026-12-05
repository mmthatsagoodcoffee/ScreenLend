# Changelog

All notable changes to ChromaBridge will be documented in this file.

## [0.1.0] - 2026-12-05

### Added
- **Unified macOS App (`ChromaBridge.app`)**:
  - Virtual display creation (`CGVirtualDisplay`) with persistent virtual EDID and BT.709 color primaries
  - Event-driven zero-copy capture (`CGDisplayStream` + `IOSurface`, `0.0%` CPU & `~0.14 Mbps` idle)
  - Hardware HEVC RExt 4:4:4 encoding (`VideoToolbox`, `HEVC_Main444_AutoLevel`, zero B-frames, `MaxFrameDelayCount=1`, AUD immediate flush)
  - Hot-switch display parking (`SIGUSR1` / `SIGUSR2`) that preserves macOS windows when switching to Windows
  - Native menu bar switcher with global toggle hotkey (`Cmd + Option + Shift + W`), live `Language / 语言` switcher (`Auto / English / 简体中文`), custom app icon, and bundled CLI
- **Self-Bootstrapping Windows Receiver (`ChromaBridge-windows-amd64.exe`)**:
  - Automatic first-run portable `mpv` download & extraction
  - Auto GPU decoder selection (`hevc_qsv` via Intel oneVPL on Intel GPUs, `nvdec` on NVIDIA, slice-threaded CPU fallback elsewhere)
  - Topmost borderless fullscreen (`--ontop --focus-on=all`), keep-awake, auto-reconnect, and local hotkeys (`Alt+F4` / `Ctrl+Alt+Q` clean exit, `Ctrl+Alt+F` fullscreen toggle, `Ctrl+Alt+M` minimize)
- **CLI, Installers & AI Auto-Deploy**:
  - `chromabridge {init|mac|win|toggle|menu|off|status|doctor}` with optional automatic Deskflow pause/resume
  - One-line installers (`scripts/install-mac.sh`, `scripts/install-win.ps1`, `scripts/deploy-via-ssh.sh`) and AI agent runbook (`docs/AGENT_DEPLOY.md`)
