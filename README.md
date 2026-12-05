<div align="center">

<img src="assets/logo.png" width="112" height="112" alt="ChromaBridge Logo" />

# ChromaBridge

**Turn your Windows PC monitor into a razor-sharp, true `YUV 4:4:4` extended display for Apple Silicon Mac — with 1-second switching back to native Windows.**

[![CI](https://github.com/xx2689/chromabridge/actions/workflows/ci.yml/badge.svg)](https://github.com/xx2689/chromabridge/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/xx2689/chromabridge?color=blue)](https://github.com/xx2689/chromabridge/releases/latest)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)
[![macOS](https://img.shields.io/badge/macOS-Apple%20Silicon-black?logo=apple)](macos/)
[![Windows](https://img.shields.io/badge/Windows-10%2F11%20x64-0078D6?logo=windows)](windows/)

**English** · [简体中文](docs/README.zh-CN.md) · [Architecture](docs/ARCHITECTURE.md) · [AI Auto-Deploy](docs/AGENT_DEPLOY.md)

</div>

---

## Overview

Many developers keep both an **Apple Silicon MacBook** (where base M-series models natively drive only one external hardware monitor) and a **Windows desktop** on the same desk. Most of the day is spent on macOS, leaving the Windows monitor idle—yet you still need to jump back to native Windows for debugging or Windows-only workflows.

**ChromaBridge** bridges that monitor over your existing local network with zero extra cables or dongles:

- **True `YUV 4:4:4` text fidelity** — Direct Apple Silicon `VideoToolbox` hardware `HEVC_Main444_AutoLevel` (`yuv444p`, Rec. 709) encoding for crisp 1:1 code and UI rendering.
- **Near-zero idle overhead** — Event-driven zero-copy `CGDisplayStream` (`IOSurface`) capture sends frames only when pixels or the cursor actually change (`0.0%` Mac CPU, `0.06%` Windows CPU, and `~0.05 Mbps` LAN bandwidth while reading static code).
- **1-second mode switching** — Switch seamlessly between a Mac extended display (`chromabridge mac`) and your native Windows desktop (`chromabridge win`), with optional automatic [Deskflow](https://github.com/deskflow/deskflow) pause/resume.

---

## Highlights

- **Native `~200 KB` macOS Sender, Zero Dependencies** — Pure Swift using Apple's `CGVirtualDisplay`, `CGDisplayStream`, `IOSurface`, and `VideoToolbox`. No third-party runtime, no WebUI, no pairing PINs, and no resident background daemon when turned off.
- **Full Chroma (`4:4:4`) End-to-End** — Preserves full per-pixel chroma resolution (`1920×1080` chroma on a `1920×1080` display, rather than quarter-resolution `4:2:0` chroma), keeping syntax highlighting, thin fonts, and dark themes crisp.
- **Smooth, Low-Latency Pipeline** — Zero B-frames (`AllowFrameReordering=false`), zero-drop VSync capture (`minimumFrameTime=0`), `PrioritizeEncodingSpeedOverQuality`, HEVC AUD immediate parser flush, single-pass D3D11 rendering (`--gpu-dumb-mode=yes`), and VSync flip-model frame pacing (`d3d11-sync-interval=1`).
- **Smart Windows Decoder Selection** — Automatically picks the fastest, most reliable 4:4:4 decoder (`nvdec` on NVIDIA GPUs, or 4-thread zero-frame-delay HEVC WPP slice CPU decoding at `~2.5 ms/frame` on Intel/AMD/generic GPUs), with manual override via `--decoder` (including Intel oneVPL `qsv`).
- **AI-Agent Deploy Ready** — Ships with a structured [AI Auto-Deploy Runbook](docs/AGENT_DEPLOY.md) so Claude Code, Codex, Antigravity, Cursor, or Gemini CLI can deploy and verify both machines automatically.

---

## Comparison

ChromaBridge is purpose-built for a narrow workflow: **using a LAN Windows PC monitor as a crisp coding/office extended display for an Apple Silicon Mac**. Every architecture makes different trade-offs—here is an objective comparison across common solutions:

| Capability | **ChromaBridge** | Sunshine + Moonlight *(macOS host)* | DisplayLink Dock | VNC / Deskreen / Browser-based |
| --- | --- | --- | --- | --- |
| **Primary Focus** | Dedicated Mac → Windows coding/office display | General-purpose game & remote streaming | Hardware multi-monitor expansion | Cross-platform screen viewing |
| **Chroma Subsampling (1080p)** | **Native `YUV 4:4:4`** (`HEVC RExt`, HW) | `YUV 4:2:0` on macOS host *(1)* | Native RGB over USB | Varies (RGB or lossy WebRTC/JPEG) |
| **Static Screen Overhead** | **Event-driven (`0.0%` Mac / `0.06%` Win CPU, `~0.05 Mbps`)** | Continuous frame streaming | Continuous USB/CPU driver | Moderate–high polling/encoding |
| **Extra Hardware / Cables** | **None** (uses existing LAN) | None | Dock (USD 50–200) + cables | None |
| **Mac Footprint & Setup** | **~200 KB native Swift**, zero deps, no pairing | Virtual display app + Sunshine + WebUI pairing | Kernel/System Extension driver | Host app + browser/client |
| **1-Second Switch to Native Windows** | **Built-in CLI (`chromabridge mac/win`)** + Deskflow hook | Manual disconnect / scripting | Unplug cable or switch monitor input | Close/minimize browser window |
| **Audio / Gamepad / HDR / WAN** | Not included *(display-only by design)* | **Full support** | Audio via dock (no WAN) | Varies |
| **Windows / Linux Host Support** | macOS Apple Silicon host only | **Windows, Linux & macOS hosts** | **Cross-platform** | **Cross-platform** |

*(1) Based on testing Sunshine `v2026.914` on Apple Silicon macOS, where both `videotoolbox` and software encoders currently negotiate `4:2:0`. If you need full game streaming, HDR, audio, or WAN access, Sunshine + Moonlight is an excellent choice.*

---

## Measured Performance

Measured on **MacBook Pro (Apple M1, 8-core, 16 GB)** → 5 GHz LAN → **Windows 11 Pro (16 logical cores, Intel UHD Graphics 730, `1920×1080 @ 75 Hz`, true `HEVC 4:4:4`)**:

| Component | Static Coding / Reading *(90% of workday)* | 75 Hz Continuous Large-Window Drag | Parked / Windows Mode (`⌘⌥⇧W`) |
| --- | --- | --- | --- |
| **Mac Sender** (`ChromaBridgeSender`) | **`0.0%` CPU** · `32 MB` RAM | **`~1.5%` CPU** · `33 MB` RAM · **`6.0 ms`** HW encode | **`0.0%` CPU** *(windows preserved)* |
| **Mac Menu Bar** (`ChromaBridge`) | **`0.0–0.1%` CPU** · `39 MB` RAM | **`0.0%` CPU** · `39 MB` RAM | **`0.0%` CPU** · `39 MB` RAM |
| **Windows Receiver** (`mpv` + supervisor) | **`0.06%` CPU** · `108 MB` RAM | **`~5.0%` CPU** (`2.5 ms` decode) · **`9.8%` iGPU** (`3.0 ms` 1-pass render) | **Exited (`0%` CPU · `0 MB`)** |
| **LAN Bandwidth** | **`~0.05 Mbps`** (~6 KB/s) | **`8–12 Mbps`** (~1% of gigabit LAN) | **`0 Mbps`** |

- **Verified bitstream (`ffprobe`)**: `hevc (Rext)`, `pix_fmt=yuv444p`, `1920×1080 @ 75 Hz`, `has_b_frames=0`, `bt709`, `HW=1`, `~0.08 s` first-frame start.
- **Per-stage active pipeline**: `6.0 ms` M1 HW 4:4:4 encode → `~4 ms` LAN → `2.5 ms` 4-thread WPP decode → `3.0 ms` single-pass D3D11 VSync present.

---

## Quick Start

### Option 1 — Download Prebuilt Apps (1 Mac App + 1 Windows Exe)

Grab the two files from [GitHub Releases](https://github.com/xx2689/chromabridge/releases/latest):

1. **macOS**: Download **`ChromaBridge-macos-arm64.zip`**, unzip, and open **`ChromaBridge.app`** (includes menu bar switcher, global hotkey `⌘⌥⇧W`, embedded HEVC 4:4:4 sender, and CLI).
2. **Windows**: Download **`ChromaBridge-windows-amd64.exe`** and run:
   ```powershell
   .\ChromaBridge-windows-amd64.exe --host <MAC_LAN_IP>
   ```
   *(On first run, it automatically downloads and unpacks portable `mpv` beside itself.)*

### Option 2 — Auto-Deploy with an AI Coding Agent (1-Click SSH Setup)

If you use **Claude Code, Codex, Antigravity, Cursor, or Gemini CLI**, paste this prompt:

> Read `https://github.com/xx2689/chromabridge/blob/main/docs/AGENT_DEPLOY.md` and deploy ChromaBridge across my Mac and LAN Windows PC (`<user>@<win-ip>`). Auto-detect the Windows monitor resolution, verify true `4:4:4` streaming, and test `chromabridge mac / win` switching.

### Option 3 — Install / Build from Source

#### 1. macOS (Apple Silicon, macOS 12+)

Requires Xcode Command Line Tools (`swiftc`).

```bash
git clone https://github.com/xx2689/chromabridge.git
cd chromabridge
./scripts/install-mac.sh

# Verify Apple Silicon hardware HEVC 4:4:4 support & network
chromabridge doctor
```

#### 2. Windows (Windows 10/11 x64)

- **Via SSH from macOS** (recommended for 1-click remote switching; requires Go on macOS to cross-compile):
  ```bash
  ./scripts/deploy-via-ssh.sh <user>@<windows-ip>
  chromabridge init --win-ssh <user>@<windows-ip> --width 1920 --height 1080 --fps 60
  ```
- **Or directly on Windows** (Administrator PowerShell):
  ```powershell
  irm https://raw.githubusercontent.com/xx2689/chromabridge/main/scripts/install-win.ps1 | iex
  ```

```bash
make build-macos    # Produces unified build/ChromaBridge.app (macOS arm64)
make build-windows  # Produces build/chromabridge-win.exe (Windows amd64, CGO_ENABLED=0)
make test           # Shell syntax check + Go vet
```

---

## Daily Usage & Hotkeys

### macOS Menu Bar & Global Hotkey (No Terminal Needed)

Launch the lightweight native menu bar switcher (`0%` idle CPU, no Accessibility permission required):

```bash
chromabridge menu
```

- **Global hotkey `⌘ + ⌥ + ⇧ + W`** — Toggle seamlessly between Mac 4:4:4 extended display and native Windows desktop from any app.
- Click the menu bar display icon to check live status, switch modes, or stop all processes.

### Windows Local Hotkeys

When seated at the Windows keyboard, you can also control the fullscreen receiver directly:

| Shortcut | Action |
| --- | --- |
| **`Alt + F4`** or **`Ctrl + Alt + Q`** | Cleanly exit receiver back to native Windows desktop *(no auto-reconnect)* |
| **`Ctrl + Alt + F`** | Toggle borderless fullscreen ↔ windowed mode |
| **`Ctrl + Alt + M`** | Minimize to Windows taskbar without disconnecting |
| **`Win + D`** / **`Alt + Tab`** | Temporarily reveal Windows desktop |

*(Unexpected network drops or Mac restarts still auto-reconnect automatically.)*

### CLI Reference

```bash
chromabridge mac      # Switch Windows monitor into Mac 4:4:4 extended display
chromabridge win      # Restore native Windows desktop in ~1s (+ resume Deskflow)
chromabridge toggle   # Toggle between Mac display mode and Windows mode
chromabridge menu     # Launch native macOS menu bar switcher (⌘⌥⇧W)
chromabridge status   # Inspect Mac sender, Windows receiver, and Deskflow state
chromabridge off      # Stop all processes cleanly (zero background daemons)
chromabridge doctor   # Probe VideoToolbox HEVC 4:4:4 hardware support & SSH
```

> **First-run notes**:
> 1. macOS requires **Screen Recording** permission once (**System Settings → Privacy & Security → Screen & System Audio Recording**).
> 2. Arrange `ChromaBridge 4:4:4` to the left/right of your existing monitors in **System Settings → Displays** once; macOS remembers its position via its stable virtual display ID.

### Direct Mode (Without SSH)

```bash
# macOS
/Applications/ChromaBridge.app/Contents/Helpers/ChromaBridgeSender \
  --width 1920 --height 1080 --fps 60 --bitrate 20

# Windows (replace with your Mac's LAN IPv4)
.\ChromaBridge-windows-amd64.exe --host 192.168.1.20
```

---

## How It Works

```text
┌─────────────────────────────────────────────────────────────────────────┐
│ macOS (Apple Silicon) — ChromaBridgeSender (~200 KB Native Swift)       │
│                                                                         │
│  CGVirtualDisplay (1920×1080@60Hz, sRGB / BT.709)                       │
│        │  Event-driven dirty rects (0 fps when static)                  │
│        ▼                                                                │
│  CGDisplayStream ──▶ Zero-Copy IOSurface ──▶ CVPixelBuffer (32BGRA)     │
│        │  HEVC_Main444_AutoLevel (HW=1, PrioritizeSpeed, 0 B-frames)    │
│        ▼                                                                │
│  VideoToolbox ──▶ Annex-B (VPS/SPS/PPS + Frame + AUD Immediate Flush)   │
│        │  TCP_NODELAY + NET_SERVICE_TYPE_VI (:48100, 512 KB buffer)     │
└────────┼────────────────────────────────────────────────────────────────┘
         │  Local Network (~3 ms RTT)
         ▼
┌─────────────────────────────────────────────────────────────────────────┐
│ Windows 10/11 x64 — chromabridge-win.exe (Go) + Portable mpv (D3D11)    │
│                                                                         │
│  Auto Decoder Selection:                                                │
│    • NVIDIA ──▶ nvdec (HW 4:4:4)                                        │
│    • Others ──▶ 4-thread HEVC WPP slice CPU (~2.5 ms/frame, 0-delay)    │
│    • Intel  ──▶ optional --decoder=qsv (oneVPL HW 4:4:4)                │
│        │  Single-pass D3D11 (--gpu-dumb-mode=yes, VSync sync-interval=1)│
│        ▼                                                                │
│  Borderless Fullscreen 1:1 Pixel-Exact Display (Keep-Awake + Reconnect) │
└─────────────────────────────────────────────────────────────────────────┘
```

For deeper technical notes (including pixel formats, AUD flushing, and Intel Vulkan Video driver quirks), see [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

---

## Requirements & Compatibility

| Component | Requirement |
| --- | --- |
| **macOS Sender** | Apple Silicon (M-series), macOS 12+, Xcode Command Line Tools (`swiftc`) |
| **Windows Receiver** | Windows 10 / 11 (x64) with Direct3D 11 GPU (Intel / NVIDIA / AMD) |
| **Network** | Same LAN (5 GHz Wi-Fi or Ethernet; ~1–20 Mbps depending on motion) |

**Windows Decoder Matrix (`--decoder`):**

| Mode | Target GPU | Notes |
| --- | --- | --- |
| `auto` *(default)* | Any | Auto-selects `nvdec` (NVIDIA) or 4-thread WPP slice `cpu` (`~2.5 ms/frame`, zero driver quirks) |
| `cpu` | Any / Intel / AMD | 4-thread zero-frame-delay HEVC WPP slice decoding (~1% CPU at 60–75 Hz, 0% idle) |
| `qsv` | Intel iGPU / Arc | Hardware HEVC 4:4:4 via oneVPL (`async_depth=1`), avoids Intel Windows Vulkan 4:4:4 driver issues |
| `nvdec` | NVIDIA RTX 20+ | Hardware HEVC 4:4:4 decode |

### Smoothness & Wi-Fi Tips

- **Match Refresh Rate**: Set `STREAM_FPS` in `~/.config/chromabridge/config.env` to match your Windows monitor's native refresh rate (e.g., `60` or `75`) to prevent 5:4 pulldown judder when dragging windows.
- **macOS Wi-Fi `awdl0` Periodic Spikes**: On macOS over Wi-Fi, Apple's peer-to-peer radio (`awdl0` for AirDrop/Handoff) periodically hops off-channel for ~90 ms every ~530 ms if your 5 GHz router is not on channel **149** or **44**, causing rhythmic stutters during rapid window drags. Run `chromabridge doctor` to detect this automatically. Fixes:
  1. Set your 5 GHz router to **Channel 149** (or **44**) — keeps AirDrop/Handoff active with zero off-channel hops.
  2. Use a **USB-C to Gigabit Ethernet** adapter on the Mac — eliminates Wi-Fi radio contention completely.
  3. Or test temporarily in macOS Terminal: `sudo ifconfig awdl0 down` (restore anytime with `sudo ifconfig awdl0 up`).

---

## Security Model

ChromaBridge streams raw desktop frames over TCP on a **trusted local network** (home/office LAN or private Tailscale/WireGuard overlay). It does not encrypt or authenticate the video stream. Do not expose TCP port `48100` to untrusted networks; use `--bind <LAN_OR_VPN_IP>` on macOS to restrict listening to a specific interface. See [SECURITY.md](SECURITY.md) for details.

---

## Acknowledgements

ChromaBridge builds directly on the shoulders of excellent open-source projects and native OS frameworks:

- [mpv](https://mpv.io/) & [shinchiro/mpv-winbuild-cmake](https://github.com/shinchiro/mpv-winbuild-cmake) — ultra-low-latency Windows playback and D3D11/oneVPL integration
- [FFmpeg](https://ffmpeg.org/) & [libplacebo](https://code.videolan.org/videolan/libplacebo) — HEVC RExt 4:4:4 decoding and pixel-exact GPU rendering
- [Deskflow](https://github.com/deskflow/deskflow) — seamless cross-machine mouse & keyboard sharing when working in native Windows mode

---

## Contributing & License

Contributions, bug reports, and GPU test reports are welcome! See [CONTRIBUTING.md](CONTRIBUTING.md) and [CHANGELOG.md](CHANGELOG.md).

Licensed under the [MIT License](LICENSE).
