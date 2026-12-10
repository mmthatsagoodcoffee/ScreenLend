<h1><img src="assets/icon/icon-64.png" width="32" height="32" alt=""> ScreenLend</h1>

[![CI](https://github.com/mmthatsagoodcoffee/ScreenLend/actions/workflows/ci.yml/badge.svg)](https://github.com/mmthatsagoodcoffee/ScreenLend/actions/workflows/ci.yml)
[![Latest release](https://img.shields.io/github/v/release/mmthatsagoodcoffee/ScreenLend)](https://github.com/mmthatsagoodcoffee/ScreenLend/releases/latest)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

Lend a Windows PC's monitor to a Mac as a sharp extended display, over your home network. One click in the Windows tray hands the monitor to the Mac; one more click takes it back.

- **Sharp text.** The Mac encodes hardware HEVC 4:4:4, so text and thin lines keep full colour resolution.
- **Encrypted and paired.** The stream is AES-256-GCM encrypted, and only a PC that holds the Mac's pairing code can connect. No VPN or account needed.
- **No cables, no dongles.** Both machines only need to be on the same network.
- **Several Macs.** Pair more than one Mac with the PC; the monitor shows whichever one has its display switched on.
- **Controlled from either side.** Click a monitor in the PC's tray panel, or choose the PC monitor from the Mac's menu.

<p align="center">
  <img src="docs/images/panel-dark.png" width="348" alt="The ScreenLend tray panel on Windows, dark: two monitors, the right one lent to a Mac">
  <img src="docs/images/panel-light.png" width="348" alt="The same panel in the light theme">
</p>
<p align="center"><sub>The tray panel on Windows. It follows the system's light or dark setting.</sub></p>

ScreenLend is a fork of [ChromaBridge](https://github.com/xx2689/chromabridge) by its contributors (MIT). It keeps ChromaBridge's capture and encode pipeline and adds the encrypted, paired connection and a Windows tray app with a built-in receiver.

## Requirements

| | |
|---|---|
| Mac (sends its display) | Apple Silicon, macOS 14 or later |
| PC (lends a monitor) | Windows 10 (1803+) or 11, 64-bit |
| Network | Same LAN; wired or 5 GHz Wi-Fi recommended |

## Install

Download both files from the [latest release](../../releases/latest).

**Mac**

1. Unzip `ScreenLend-macos-arm64.zip` and move `ScreenLend.app` to Applications.
2. Open it. The app is not notarized, so the first time use right-click → Open (or allow it in System Settings → Privacy & Security).
3. Click the display icon in the menu bar → **Start Extended Display**. macOS asks for Screen Recording permission once; allow it and start the display again. ScreenLend captures only the virtual display it creates.
4. Arrange the new "ScreenLend" display in System Settings → Displays.

**PC**

1. Run `ScreenLend-windows-x64.exe`. It lives in the tray (the `^` overflow at first; drag it onto the taskbar to keep it visible). Windows SmartScreen may warn because the file is unsigned.
2. Click the tray icon, then a monitor. The first time it asks for the Mac's **address** and **pairing code**; both are shown in the Mac's ScreenLend menu (click either to copy it).
3. On first use the PC downloads a portable copy of [mpv](https://mpv.io), which does the video decoding.

## Use

- **PC:** click the tray icon, click a monitor to lend it, click it again to take it back. While a monitor is lent, `Ctrl+Alt+Q` takes it back and `Ctrl+Alt+P` opens the panel on a monitor that is still yours, from anywhere. That helps when the lent monitor is the one with the taskbar.
- **Mac:** `⌘⌥⇧W` pauses and resumes the display without losing window positions. Quitting the app removes the display.
- **More Macs:** tray panel → **Pair another Mac**. Each Mac has its own code. Click a paired Mac to edit or remove it.
- **Two monitors:** Mac menu → Displays → **Two displays**, then click a second monitor in the PC's tray panel. The first monitor you lend shows the Mac's first display, the second its second. Click one to take only that one back.
- **Nobody at the PC:** turn on **Stay available to the Mac** in the tray panel. The PC then waits for the Mac from startup, on the monitor used last, so the display can be started and moved from the Mac alone.
- **Display size:** Mac menu → Display Size. Pick the resolution of the PC monitor.
- **Extend or mirror:** Mac menu → Mode. Extend gives the Mac a separate desktop on the PC monitor; Mirror shows the Mac's own screen there. It switches while the display is on.
- **Pick the PC monitor from the Mac:** Mac menu → Show on PC Monitor lists the connected PC's monitors; choose one to move the picture there.

There is no keyboard or mouse sharing: the Mac's own keyboard and pointer work on the lent display, as on any second monitor.

## How it works

```
Mac: virtual display -> capture (only when pixels change) -> HEVC 4:4:4 hardware encode
       -> AES-256-GCM records over TCP :48100 (a second display: its own stream on :48101)
PC:  tray app authenticates, decrypts -> mpv (GPU decode, borderless fullscreen on the chosen monitor)
     and reports its monitors back, so the Mac can choose one
```

The connection and its limits are specified in [docs/PROTOCOL.md](docs/PROTOCOL.md). Security notes are in [SECURITY.md](SECURITY.md). What changed in each version is in [CHANGELOG.md](CHANGELOG.md).

## Things to know

- **A macOS update could break it.** macOS has no public API for creating displays; ScreenLend uses the private `CGVirtualDisplay` API, as other display tools do.
- **The apps are unsigned.** Releases are built by GitHub Actions from this source, but neither app carries a paid developer signature.
- **The Mac's address can change.** If the PC stops finding the Mac, check the address in the Mac's menu, or reserve the Mac's IP in your router. The Mac's `.local` name survives address changes, but not every Windows PC can look it up; use the IP address if the name doesn't connect.
- Display only: no audio, no HDR.

## Build from source

**Mac** (Xcode Command Line Tools):

```sh
./macos/build.sh        # build/ScreenLend.app
```

**Windows** (nothing to install; uses the C# compiler that ships with Windows):

```powershell
powershell -ExecutionPolicy Bypass -File windows\build.ps1    # build\ScreenLend.exe
```

## License

MIT, see [LICENSE](LICENSE). Portions copyright the ChromaBridge contributors. mpv is downloaded separately at run time and remains under its own licence (GPL/LGPL).
