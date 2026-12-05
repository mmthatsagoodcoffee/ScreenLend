# Changelog

All notable changes to ChromaBridge will be documented in this file.

## [0.2.0] - 2026-12-05

### Improved (Smoothness & Frame Pacing)
- **macOS Zero-Drop Capture Cadence**: Set `CGDisplayStream.minimumFrameTime = 0` and `queueDepth = 4` so virtual display VSync callbacks are never rejected due to sub-millisecond OS timer jitter, cutting median M1 4:4:4 encode latency from `9.2ms` down to `6.0ms` (`p95 8.3ms`) while locking capture cadence to the display's exact refresh interval.
- **macOS Real-Time Priority & Network QoS**: Enabled `ProcessInfo.beginActivity(.latencyCritical)`, `kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality`, and `SO_NET_SERVICE_TYPE = NET_SERVICE_TYPE_VI` (WMM Interactive Video QoS) on the TCP stream socket.
- **Windows Single-Pass GPU + VSync Frame Pacing**: Switched `mpv` to `--vo=gpu --gpu-dumb-mode=yes --dither-depth=no --swapchain-depth=2` with `--d3d11-sync-interval=1`, reducing Intel iGPU rendering from 5 passes (`5.38ms`) to a single YUV444→RGB pass (`3.04ms`, **-44%**) and eliminating Windows DWM flip-discard judder during rapid window dragging.
- **Windows Decoder Speed**: Fixed `--profile=low-latency` overriding CPU decoder thread count (`--vd-lavc-threads=4 --vd-lavc-o=thread_type=slice` now properly enables 4-thread zero-frame-delay HEVC WPP decoding at `~2.5ms/frame`, made the default for Intel/AMD/generic GPUs while preserving `nvdec` on NVIDIA and explicit `--decoder=qsv`).
- **Built-in Wi-Fi / AWDL Jitter Diagnostics**: Added gateway ping + `awdl0` detection to `chromabridge doctor` and documented how to avoid macOS AWDL's ~530ms / 90ms Wi-Fi off-channel spikes.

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
