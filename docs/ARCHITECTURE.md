# ChromaBridge Architecture

This document summarizes the key engineering decisions behind ChromaBridge's end-to-end `YUV 4:4:4` pipeline and smooth frame pacing.

## 1. macOS Virtual Display (`macos/VirtualDisplay.swift`)

- Uses CoreGraphics `CGVirtualDisplay` with stable `vendorID`, `productID`, and `serialNum` so macOS persists the display's spatial arrangement across restarts.
- Configures standard sRGB / ITU-R BT.709 color primaries and a physical size matching typical 24-inch 16:9 monitors (`527mm × 296mm`).
- Supports both native `1×` (`--hidpi 0`, 1:1 physical pixels) and `2×` HiDPI (`--hidpi 1`) modes at the target monitor's exact refresh rate (e.g., `60 Hz` or `75 Hz`).
- Supports hot-switch display parking (`SIGUSR1` / `SIGUSR2`): moves the virtual display diagonally off the bottom-left corner of the main display and pauses capture (`0%` CPU) while preserving all open macOS windows intact.

## 2. Event-Driven Zero-Copy Capture (`macos/Capture.swift`)

- Uses `CGDisplayStream` with `kCVPixelFormatType_32BGRA`, `minimumFrameTime = 0.0`, `queueDepth = 4`, and `showCursor = true`.
- Setting `minimumFrameTime = 0.0` avoids rejecting compositor VSync callbacks that arrive `<0.5 ms` early due to OS timer jitter; the virtual display's own refresh rate paces WindowServer cleanly.
- Inspects `CGDisplayStreamUpdate` (`dirtyRects` / `movedRects`): when nothing on the virtual display changes, zero frames are encoded or transmitted (`0.0%` CPU idle).
- Wraps each `IOSurface` directly into a `CVPixelBuffer` via `CVPixelBufferCreateWithIOSurface` (zero RAM copy) and manages `IOSurfaceIncrementUseCount` / `IOSurfaceDecrementUseCount` safely across async hardware encoding.
- `macos/main.swift` asserts `ProcessInfo.beginActivity(options: [.userInitiated, .latencyCritical])` to prevent macOS App Nap or background throttling during active streaming.

## 3. Hardware HEVC RExt 4:4:4 Encoding (`macos/Encoder.swift`)

- Requests hardware acceleration (`RequireHardwareAcceleratedVideoEncoder = true`) with `kCMVideoCodecType_HEVC` and `ProfileLevel = HEVC_Main444_AutoLevel`.
- Verified bitstream characteristics: `general_profile_idc = 4` (HEVC Format Range Extensions), `chroma_format_idc = 3` (`yuv444p`), `has_b_frames = 0`, `bt709`.
- Low-latency configuration:
  - `RealTime = true`
  - `AllowFrameReordering = false` (no B-frames)
  - `PrioritizeEncodingSpeedOverQuality = true` (measured ~`6.0 ms` median / `8.3 ms` p95 on Apple M1 at 1080p 4:4:4)
  - `MaxKeyFrameInterval = fps * 10` (lossless LAN TCP requires no frequent I-frame recovery; IDR is forced immediately on new client connections or dropped frames)
- **AUD Immediate Flush**: Appends an HEVC Access Unit Delimiter (`00 00 00 01 46 01 50`) to the end of each encoded Annex-B frame so `libavformat`'s elementary `hevc` parser flushes Frame *N* immediately without waiting for Frame *N+1* to arrive.

## 4. Transport, QoS & Backpressure (`macos/Server.swift`)

- Single-client POSIX TCP server with `TCP_NODELAY`, `SO_NOSIGPIPE`, `SO_NET_SERVICE_TYPE = NET_SERVICE_TYPE_VI` (WMM Interactive Video QoS), and `SO_SNDBUF = 512 KB`.
- Dedicated serial send queue prevents network stalls from blocking capture or encoding.
- If `pendingPackets >= 4`, non-keyframes are dropped and a fresh IDR is requested—preventing unbounded latency accumulation on transient Wi-Fi jitter.
- On client connect, immediately encodes an IDR plus two rapid follow-up frames (30 ms / 70 ms) so decoder probing finishes in ~80–300 ms even on a completely static desktop.

## 5. Windows Receiver, Decoder & Single-Pass VSync Rendering (`windows/main.go`, `windows/decoder.go`)

- Lightweight Go supervisor (`CGO_ENABLED=0`, `-H=windowsgui`) handles first-run portable `mpv` bootstrap, display keep-awake (`SetThreadExecutionState`), automatic reconnect, and local clean-exit hotkeys (`Alt+F4` / `Ctrl+Alt+Q` → `mpv quit 42`).
- **GPU-aware `--decoder auto`**:
  - **NVIDIA GPUs**: selects `--hwdec=nvdec --vd-lavc-threads=1 --gpu-api=d3d11`.
  - **Intel, AMD & generic GPUs**: defaults to `--hwdec=no --vd-lavc-threads=4 --vd-lavc-o=thread_type=slice --gpu-api=d3d11`. Passing `--vd-lavc-threads=4` *after* `--profile=low-latency` prevents the profile from forcing single-threaded decode; HEVC Wavefront Parallel Processing (WPP) achieves `~2.5 ms/frame` with zero frame-reordering delay (`~1.8×` faster than Intel `hevc_qsv` system-memory transfer, ~1% CPU at 60–75 Hz, `0%` idle, and immune to GPU 4:4:4 driver quirks).
  - **Explicit `--decoder=qsv`**: still available for Intel oneVPL hardware 4:4:4 (`async_depth=1`), avoiding Intel Windows Vulkan Video drivers that currently output all-zero YUV (solid green) on HEVC RExt 4:4:4.
- **Single-Pass GPU + VSync Frame Pacing**:
  - Uses `--vo=gpu --gpu-dumb-mode=yes --dither-depth=no --swapchain-depth=2 --d3d11-sync-interval=1`.
  - `--gpu-dumb-mode=yes` collapses `mpv`'s default 5-pass 16-bit FBO cinema pipeline (`~5.4 ms`) into a single YUV444→RGB shader pass (`~3.0 ms`, `-44%`).
  - `--d3d11-sync-interval=1` aligns DXGI flip-model presentation to the monitor's physical VBlank, eliminating the double-hold/frame-discard judder caused by unsynchronized `sync-interval=0` under ±2 ms Wi-Fi arrival jitter.

## 6. Frame Pacing & macOS Wi-Fi (`awdl0`) Engineering Notes

- **Refresh Rate Matching**: Matching the Mac virtual display refresh rate (`STREAM_FPS`) to the Windows monitor's native refresh rate (e.g., `75 Hz` → `75 Hz`) eliminates 5:4 pulldown judder when dragging large windows.
- **macOS `awdl0` Off-Channel Scanning**: On macOS over 5 GHz Wi-Fi, when AirDrop/Handoff (`awdl0`) is active on a non-social channel (any channel other than `149` or `44`), the Mac's single Wi-Fi radio hops off-channel for `~90 ms` roughly every `~530 ms`, freezing network traffic twice per second regardless of encoder or player tuning. `chromabridge doctor` detects this automatically via gateway ping + `awdl0` state inspection.
