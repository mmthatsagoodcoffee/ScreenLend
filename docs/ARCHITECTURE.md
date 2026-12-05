# ChromaBridge Architecture

This document summarizes the key engineering decisions behind ChromaBridge's end-to-end `YUV 4:4:4` pipeline.

## 1. macOS Virtual Display (`macos/VirtualDisplay.swift`)

- Uses CoreGraphics `CGVirtualDisplay` with stable `vendorID`, `productID`, and `serialNum` so macOS persists the display's spatial arrangement across restarts.
- Configures standard sRGB / ITU-R BT.709 color primaries and a physical size matching typical 24-inch 16:9 monitors (`527mm × 296mm`).
- Supports both native `1×` (`--hidpi 0`, 1:1 physical pixels) and `2×` HiDPI (`--hidpi 1`) modes.

## 2. Event-Driven Zero-Copy Capture (`macos/Capture.swift`)

- Uses `CGDisplayStream` with `kCVPixelFormatType_32BGRA`, `queueDepth = 2`, and `showCursor = true`.
- Inspects `CGDisplayStreamUpdate` (`dirtyRects` / `movedRects`): when nothing on the virtual display changes, zero frames are encoded or transmitted.
- Wraps each `IOSurface` directly into a `CVPixelBuffer` via `CVPixelBufferCreateWithIOSurface` (zero RAM copy) and manages `IOSurfaceIncrementUseCount` / `IOSurfaceDecrementUseCount` safely across async hardware encoding.

## 3. Hardware HEVC RExt 4:4:4 Encoding (`macos/Encoder.swift`)

- Requests hardware acceleration (`RequireHardwareAcceleratedVideoEncoder = true`) with `kCMVideoCodecType_HEVC` and `ProfileLevel = HEVC_Main444_AutoLevel`.
- Verified bitstream characteristics: `general_profile_idc = 4` (HEVC Format Range Extensions), `chroma_format_idc = 3` (`yuv444p`), `has_b_frames = 0`, `bt709`.
- Low-latency configuration:
  - `RealTime = true`
  - `AllowFrameReordering = false` (no B-frames)
  - `MaxFrameDelayCount = 1`
  - `MaxKeyFrameInterval = fps * 10` (lossless LAN TCP requires no frequent I-frame recovery; IDR is forced immediately on new client connections or dropped frames)
- **AUD Immediate Flush**: Appends an HEVC Access Unit Delimiter (`00 00 00 01 46 01 50`) to the end of each encoded Annex-B frame so `libavformat`'s elementary `hevc` parser flushes Frame *N* immediately without waiting for Frame *N+1* to arrive.

## 4. Transport & Backpressure (`macos/Server.swift`)

- Single-client POSIX TCP server (`TCP_NODELAY`, `SO_NOSIGPIPE`, `SO_SNDBUF = 512 KB`).
- Dedicated serial send queue prevents network stalls from blocking capture or encoding.
- If `pendingPackets >= 4`, non-keyframes are dropped and a fresh IDR is requested—preventing unbounded latency accumulation on transient Wi-Fi jitter.
- On client connect, immediately encodes an IDR plus two rapid follow-up frames (30 ms / 70 ms) so decoder probing finishes in ~0.3 s even on a completely static desktop.

## 5. Windows Receiver & Decoder Selection (`windows/main.go`, `windows/decoder.go`)

- Lightweight Go supervisor (`CGO_ENABLED=0`, `-H=windowsgui`) handles display keep-awake (`SetThreadExecutionState`), automatic reconnect, and launching portable `mpv` with `libplacebo` D3D11.
- **GPU-aware `--decoder auto`**:
  - **Intel GPUs**: selects `--vd=hevc_qsv --vd-lavc-o=async_depth=1 --gpu-api=d3d11`, decoding HEVC 4:4:4 in hardware (`vuyx`) while avoiding known Intel Windows Vulkan Video driver issues where HEVC 4:4:4 frames can decode to all-zero YUV (solid green).
  - **NVIDIA GPUs**: selects `--hwdec=nvdec --gpu-api=d3d11`.
  - **Other GPUs (including AMD)**: selects `--hwdec=no --vd-lavc-o=threads=4,thread_type=slice --gpu-api=d3d11` for reliable zero-frame-delay slice-threaded decoding.
- Rendering flags (`--untimed --no-cache --stream-buffer-size=4k --swapchain-depth=1 --d3d11-sync-interval=0 --video-latency-hacks=yes`) minimize presentation queuing to display each decoded frame as soon as it arrives.
