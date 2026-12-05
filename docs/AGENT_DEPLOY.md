# AI Agent Auto-Deploy Runbook (`docs/AGENT_DEPLOY.md`)

> Designed for coding agents (**Claude Code**, **Codex**, **Antigravity**, **Cursor**, **Gemini CLI**, etc.).
> Follow this runbook end-to-end to deploy **ChromaBridge** on a user's Apple Silicon Mac + Windows PC over LAN/SSH and verify true **1080p/1440p/4K HEVC 4:4:4** display output.

---

## 0. Required Inputs (Collect Before Starting)

Ask the user ONLY for what cannot be auto-detected:
1. **Windows SSH target** (optional for 1-click switching): `<user>@<win-ip>` (e.g. `Administrator@192.168.1.50` or Tailscale IP). If the user has no SSH to Windows, deploy Mac locally and give the single PowerShell command for Windows.
2. **Target Windows monitor resolution & refresh rate**: Auto-detect via SSH (`Win32_VideoController`) if SSH is available; otherwise ask (default `1920x1080@60`).
3. **Optional Deskflow integration**: Auto-detect `/Applications/Deskflow.app` on Mac.

---

## 1. Preflight Checks (Mac)

Run on macOS:

```bash
uname -m                                  # Must be arm64 (Apple Silicon)
sw_vers                                   # macOS 12+ required
which swiftc go                           # swiftc required for Mac build; go required only for cross-compiling Windows exe
```

If `swiftc` is missing, prompt user to run `xcode-select --install`.

---

## 2. Clone & Install on Mac

```bash
git clone https://github.com/xx2689/chromabridge.git
cd chromabridge
./scripts/install-mac.sh
chromabridge doctor
```

**Expected `chromabridge doctor` output**:
- `HEVC_Main444_AutoLevel: profile=0 prepare=0 -> OK (Hardware Supported)`
- `Mac LAN IPv4: <valid RFC1918 IPv4>`

If `HEVC_Main444_AutoLevel` fails, stop and report that this Mac does not support hardware HEVC 4:4:4 encoding.

---

## 3. Auto-Detect Windows Display & Deploy Windows Receiver

### Path A: Windows reachable via SSH (Recommended)

1. Detect native Windows resolution, refresh rate, and GPU vendor:
   ```bash
   ssh <WIN_SSH> 'powershell -NoProfile -Command "Get-CimInstance Win32_VideoController | Select-Object Name,CurrentHorizontalResolution,CurrentVerticalResolution,CurrentRefreshRate"'
   ```
   Record `<W>` (`CurrentHorizontalResolution`), `<H>` (`CurrentVerticalResolution`), and `<FPS>` (`CurrentRefreshRate`, e.g. `60` or `75` — matching the monitor's native refresh rate prevents pulldown judder).

2. Deploy Windows receiver + portable `mpv` + interactive Console Session Scheduled Task:
   - If Mac has `go`:
     ```bash
     ./scripts/deploy-via-ssh.sh <WIN_SSH>
     ```
   - If Mac does NOT have `go`, download prebuilt `ChromaBridge-windows-amd64.exe` directly on Windows:
     ```bash
     ssh <WIN_SSH> 'powershell -NoProfile -Command "New-Item -ItemType Directory -Force C:\ProgramData\ChromaBridge | Out-Null; curl.exe -L -sS --fail -o C:\ProgramData\ChromaBridge\install-win.ps1 https://raw.githubusercontent.com/xx2689/chromabridge/main/scripts/install-win.ps1; powershell -ExecutionPolicy Bypass -File C:\ProgramData\ChromaBridge\install-win.ps1"'
     ```

3. Initialize Mac CLI config (matching `<FPS>` to the Windows monitor):
   ```bash
   chromabridge init --win-ssh <WIN_SSH> --width <W> --height <H> --fps <FPS> --bitrate 20
   ```

### Path B: No SSH to Windows (Manual Windows Side)

1. Initialize Mac CLI without SSH:
   ```bash
   chromabridge init --win-ssh "" --width 1920 --height 1080 --fps 60 --bitrate 20
   ```
2. Instruct the user to run this one-liner in an Administrator PowerShell on Windows:
   ```powershell
   irm https://raw.githubusercontent.com/xx2689/chromabridge/main/scripts/install-win.ps1 | iex
   ```
   Then start receiver manually:
   ```powershell
   C:\ProgramData\ChromaBridge\chromabridge-win.exe --host <MAC_LAN_IP>
   ```

---

## 4. Launch & Verify End-to-End (Mandatory Verification Checklist)

1. Start Mac extended display mode:
   ```bash
   chromabridge mac
   ```
   - **If exit code is `2` (`SCREEN_CAPTURE_ACCESS=0`)**: macOS Screen Recording permission is required. Tell the user to toggle ON their terminal / `ChromaBridgeSender` in **System Settings → Privacy & Security → Screen & System Audio Recording**, then re-run `chromabridge mac`.

2. Verify Mac sender log (`~/.cache/chromabridge/sender.log`):
   - `SCREEN_CAPTURE_ACCESS=1`
   - `ENCODER=HEVC_Main444_AutoLevel HW=1`
   - `CAPTURE=CGDisplayStream(EventDrivenZeroCopy) READY=1`
   - `[capture] first zero-copy IOSurface frame: <W>x<H>`
   - `[server] client connected from <WIN_LAN_IP>`
   - `[stats] ... dropped=0`

3. Verify Windows receiver log (`C:\ProgramData\ChromaBridge\mpv.log`):
   - Confirm `VO: [gpu] <W>x<H> yuv444p` (4-thread WPP slice CPU default) OR `d3d11` (NVDEC) / `vuyx` (`--decoder=qsv`)
   - Confirm `Requesting 4 threads for decoding.` (when using default `cpu` mode), `gpu-dumb-mode = yes`, and `d3d11-sync-interval = 1`
   - Confirm `Video display: (0, 0) <W>x<H> -> (0, 0) <W>x<H>` (1:1 pixel exact, zero borders)
   - **Critical Intel GPU guard**: NEVER force `--hwdec=vulkan` on Intel Windows GPUs, as Intel's Windows Vulkan Video driver outputs all-zero YUV (solid green screen) for HEVC RExt 4:4:4. Default `auto` mode uses 4-thread slice CPU decoding (`~2.5 ms/frame`) on Intel/AMD GPUs and `nvdec` on NVIDIA.
   - **Wi-Fi smoothness check**: Run `chromabridge doctor` on Mac and inspect item `6. Wi-Fi / macOS AWDL jitter check`; if `awdl0` causes `>45 ms` periodic gateway spikes, advise setting the 5 GHz router to channel `149`/`44`, using USB-C Ethernet, or testing `sudo ifconfig awdl0 down`.

4. Verify switching back & forth:
   ```bash
   chromabridge status
   ```
   Remind the user:
   - `chromabridge mac` → Mac extended display (4:4:4)
   - `chromabridge win` → Native Windows desktop (+ resumes Deskflow if installed)
   - `chromabridge off` → Stop all processes cleanly (zero background overhead)
   - Arrange the new `ChromaBridge 4:4:4` monitor position once in **macOS System Settings → Displays** (macOS remembers its position permanently via stable virtual EDID IDs).
