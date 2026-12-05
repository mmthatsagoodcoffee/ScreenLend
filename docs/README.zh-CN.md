<div align="center">

<img src="../assets/logo.png" width="112" height="112" alt="ChromaBridge Logo" />

# ChromaBridge

**把你桌上的 Windows 显示器变成 Apple Silicon Mac 的真 `YUV 4:4:4` 扩展副屏——零额外硬件、文字锐度清晰、1 秒切回原生 Windows 桌面。**

[![CI](https://github.com/xx2689/chromabridge/actions/workflows/ci.yml/badge.svg)](https://github.com/xx2689/chromabridge/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/xx2689/chromabridge?color=blue)](https://github.com/xx2689/chromabridge/releases/latest)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](../LICENSE)
[![macOS](https://img.shields.io/badge/macOS-Apple%20Silicon-black?logo=apple)](../macos/)
[![Windows](https://img.shields.io/badge/Windows-10%2F11%20x64-0078D6?logo=windows)](../windows/)

[English](../README.md) · **简体中文** · [架构说明](ARCHITECTURE.md) · [AI 自动部署](AGENT_DEPLOY.md)

</div>

---

## 简介

很多开发者桌面上同时放着一台 **Apple Silicon MacBook**（基础款 M 系列机型原生仅支持外接 1 块物理显示器）和一台 **Windows 台式机/办公机**。大多数时间主力在 macOS 上写代码办公，旁边的 Windows 显示器往往闲置，但偶尔又需要随时切回原生 Windows 做调试或运行 Windows 专属工具。

**ChromaBridge** 复用你现有的局域网，在不增加拓展坞或额外线材的前提下，把 Windows 显示器变成 Mac 的扩展副屏：

- **原生真 `YUV 4:4:4` 全色度清晰度** — 直接调用 Apple Silicon `VideoToolbox` 硬件 `HEVC_Main444_AutoLevel`（`yuv444p`，Rec. 709）编码，保持点对点 `1:1` 像素色度，代码、细体字和深色主题清晰锐利。
- **静屏近乎零损耗** — 采用事件驱动零拷贝 `CGDisplayStream`（`IOSurface`），仅在画面或鼠标实际变化时才编码发帧（阅读静态文档/代码时 Mac CPU `0.0%`、Windows CPU `0.06%`、局域网带宽仅 `~0.05 Mbps`）。
- **1 秒无缝切换** — 一条命令在 Mac 扩展副屏（`chromabridge mac`）与 Windows 原生桌面（`chromabridge win`）之间切换，并可选自动联动暂停/恢复 [Deskflow](https://github.com/deskflow/deskflow)。

---

## 核心特点

- **约 200 KB 原生 Swift 服务端，零第三方依赖**：直接基于 Apple `CGVirtualDisplay`、`CGDisplayStream`、`IOSurface` 与 `VideoToolbox` 构建，免 WebUI、免配对 PIN，关闭后零后台常驻。
- **端到端全色度 `4:4:4`**：避免 4:2:0 色度二次抽样，确保 `1920×1080` 显示器每个像素都拥有完整的色度信息。
- **低延迟丝滑稳帧管线**：禁用 B 帧（`AllowFrameReordering=false`）、零误丢帧 VSync 采集（`minimumFrameTime=0`）、每帧末尾附带 HEVC AUD 立即冲刷、Windows 单 Pass D3D11 渲染（`--gpu-dumb-mode=yes`）与 VSync 帧节奏对齐（`d3d11-sync-interval=1`）。
- **Windows 自适应极速解码**：默认 `--decoder auto` 自动选择最优解码器（NVIDIA 走 `nvdec`，Intel/AMD 及其他主机默认走 4 线程 HEVC WPP slice 零帧延迟解码，约 `2.5 ms/帧` 且免疫驱动色偏；亦支持 `--decoder=qsv` 手动指定 Intel oneVPL 硬解）。
- **支持 AI Agent 全自动部署**：内置结构化 [AI 自动部署手册](AGENT_DEPLOY.md)，可直接交给 Claude Code / Codex / Antigravity / Cursor / Gemini CLI 完成双端自动安装与验证。

---

## 方案横向对比

ChromaBridge 刻意聚焦在一个高频细分场景：**把局域网内的 Windows 显示器变成 Apple Silicon Mac 的高清编码/办公扩展副屏**。不同方案各有取舍，以下是客观的横向能力对比：

| 对比维度 | **ChromaBridge** | Sunshine + Moonlight *(macOS 主机)* | DisplayLink 拓展坞 | VNC / Deskreen / 浏览器方案 |
| --- | --- | --- | --- | --- |
| **核心定位** | Mac → Windows 专职办公/写代码副屏 | 通用游戏串流与远程桌面 | 硬件多屏扩展 | 跨平台屏幕查看/投屏 |
| **色度格式（1080p）** | **原生 `YUV 4:4:4`**（`HEVC RExt` 硬编） | macOS 主机端当前协商为 `4:2:0` *(1)* | USB 原生 RGB | 视协议而定（RGB 或有损 WebRTC/JPEG） |
| **静屏办公开销** | **事件驱动（Mac `0.0%` / Win `0.06%` CPU，`~0.05 Mbps`）** | 持续推流 | 持续 USB/CPU 驱动编码 | 中高轮询/编码开销 |
| **硬件成本与接线** | **0 元、零额外线材**（复用局域网） | 0 元 | 需买拓展坞（¥300–¥1200）+ 线材 | 0 元 |
| **Mac 端体积与部署** | **~200 KB 原生 Swift**、零依赖、免配对 | 需虚拟屏软件 + Sunshine + WebUI 配对 | 需常驻系统驱动 | 客户端 / 浏览器 |
| **1 秒切回原生 Windows** | **内置一键 CLI（`chromabridge mac/win`）** + 联动 Deskflow | 需手动断开或自写脚本 | 需拔线或手动切显示器信号源 | 手动关/切窗口 |
| **音频 / 手柄 / HDR / 跨公网** | 不包含（专注纯显示） | **全面支持** | 支持音频（仅本地） | 部分支持 |
| **主机端平台覆盖** | 仅 Apple Silicon macOS | **Windows / Linux / macOS 全平台** | **全平台** | **全平台** |

*(1) 基于 Apple Silicon macOS 实测 Sunshine `v2026.914`（硬件 `videotoolbox` 与软编当前均协商为 `4:2:0`）。如果你的核心需求是游戏串流、音频回传、HDR 或跨公网远程访问，Sunshine + Moonlight 是非常优秀的通用方案。*

---

## 实测数据

测试环境：**MacBook Pro (Apple M1 8 核 16 GB)** → 5 GHz 局域网 → **Windows 11 Pro（16 线程，Intel UHD Graphics 730，`1920×1080 @ 75 Hz`，真 `HEVC 4:4:4`）**：

| 组件 | 静屏办公 / 读代码 *（日常 90% 时间）* | 75 Hz 连续高速拖大窗 | 切回 Windows 停泊态（`⌘⌥⇧W`） |
| --- | --- | --- | --- |
| **Mac 服务端**（`ChromaBridgeSender`） | **`0.0%` CPU** · `32 MB` 内存 | **`~1.5%` CPU** · `33 MB` 内存 · **`6.0 ms`** 硬编 | **`0.0%` CPU** *（保留全部窗口）* |
| **Mac 菜单栏**（`ChromaBridge`） | **`0.0–0.1%` CPU** · `39 MB` 内存 | **`0.0%` CPU** · `39 MB` 内存 | **`0.0%` CPU** · `39 MB` 内存 |
| **Windows 接收端**（`mpv` + 守护进程） | **`0.06%` CPU** · `108 MB` 内存 | **`~5.0%` CPU**（解码 `2.5 ms`）· **核显 `9.8%`**（单 Pass 渲染 `3.0 ms`） | **已退出（`0%` CPU · `0 MB`）** |
| **局域网带宽** | **`~0.05 Mbps`**（约 6 KB/s） | **`8–12 Mbps`**（占千兆内网 ~1%） | **`0 Mbps`** |

- **码流核验（`ffprobe`）**：`hevc (Rext)`、`pix_fmt=yuv444p`、`1920×1080 @ 75 Hz`、`has_b_frames=0`、`bt709`、`HW=1`，首帧出图约 `0.08 s`。
- **全链路单帧耗时拆解**：M1 硬件 4:4:4 编码 `6.0 ms` → 局域网传输 `~4 ms` → 4 线程 WPP 解码 `2.5 ms` → 单 Pass D3D11 VSync 渲染 `3.0 ms`。

---

## 快速开始

### 方式一：直接下载预编译安装包（1 个 Mac 应用 + 1 个 Windows 程序）

前往 [GitHub Releases](https://github.com/xx2689/chromabridge/releases/latest) 只下两个文件即可：
1. **Mac 端**：下载 **`ChromaBridge-macos-arm64.zip`**，解压后打开唯一的 **`ChromaBridge.app`**（已内置菜单栏开关、全局快捷键 `⌘⌥⇧W`、硬件 4:4:4 服务端与 CLI）。
2. **Windows 端**：下载 **`ChromaBridge-windows-amd64.exe`**，直接运行：
   ```powershell
   .\ChromaBridge-windows-amd64.exe --host <Mac局域网IP>
   ```
   *(首次运行会自动在同级目录下载并解压便携版 `mpv`，免手动安装。)*

### 方式二：AI Agent 全自动部署（带一键 SSH 切换）

将下面这段话直接发给 **Claude Code / Codex / Antigravity / Cursor / Gemini CLI**：

> 请阅读 `https://github.com/xx2689/chromabridge/blob/main/docs/AGENT_DEPLOY.md`，帮我把 ChromaBridge 自动部署到当前的 Mac 和局域网 Windows 电脑（SSH：`<用户名>@<Windows内网IP>`），自动适配显示器分辨率，验证真 `4:4:4` 画面和 `chromabridge mac / win` 一键切换。

### 方式三：源码脚本一键安装

**1. Mac 端（Apple Silicon, macOS 12+，需已装 Command Line Tools）：**
```bash
git clone https://github.com/xx2689/chromabridge.git
cd chromabridge
./scripts/install-mac.sh
chromabridge doctor
```

**2. Windows 端（Windows 10/11 x64）：**
- **通过 SSH 从 Mac 一键远程部署**（推荐，需 Mac 已装 Go）：
  ```bash
  ./scripts/deploy-via-ssh.sh <user>@<windows-ip>
  chromabridge init --win-ssh <user>@<windows-ip> --width 1920 --height 1080 --fps 60
  ```
- **或直接在 Windows 管理员 PowerShell 中运行**：
  ```powershell
  irm https://raw.githubusercontent.com/xx2689/chromabridge/main/scripts/install-win.ps1 | iex
  ```

### 日常切换与快捷键

**Mac 端菜单栏开关 + 全局快捷键（无需开终端）**：
```bash
chromabridge menu
```
- 全局快捷键 **`⌘ + ⌥ + ⇧ + W`**：在任意应用下 1 秒来回切换「Mac 扩展副屏 ↔ Windows 原生桌面」（无需申请辅助功能权限）。
- 点击顶部菜单栏显示器图标即可查看实时状态、切换模式或全部关闭。

**Windows 端本地快捷键**：
- **`Alt + F4`** 或 **`Ctrl + Alt + Q`**：主动退出接收端并回到原生 Windows 桌面（**不会**自动重连）
- **`Ctrl + Alt + F`**：切换无边框全屏 / 窗口模式
- **`Ctrl + Alt + M`**：最小化到任务栏但不中断连接
- *(网络闪断或 Mac 端重启仍会自动重连。)*

**CLI 命令**：
```bash
chromabridge mac      # 切为 Mac 真 4:4:4 扩展副屏
chromabridge win      # 1 秒切回 Windows 原生桌面（自动恢复 Deskflow）
chromabridge toggle   # 一键反转模式
chromabridge menu     # 启动 Mac 原生菜单栏开关（⌘⌥⇧W）
chromabridge status   # 查看双端与 Deskflow 实时状态
chromabridge off      # 彻底关闭（零常驻后台）
chromabridge doctor   # 检查 VideoToolbox 4:4:4 硬件能力与 SSH 连通性
```

---

## 丝滑拖窗与 Wi-Fi 优化建议

- **匹配显示器刷新率**：在 `~/.config/chromabridge/config.env` 中将 `STREAM_FPS` 设为与 Windows 显示器一致的刷新率（如 `60` 或 `75`），避免 60fps 映射到 75Hz 屏幕产生拍频卡顿。
- **macOS Wi-Fi `awdl0` 周期性断流排查**：macOS 无线网卡在非 149/44 信道上开启隔空投送/接力（`awdl0`）时，可能每隔 ~530ms 离道扫描约 ~90ms，导致拖动大窗口时每秒卡顿 2 次。运行 `chromabridge doctor` 可自动检测该问题；根治方法任选其一：
  1. 将路由器 5GHz 信道设为 **149**（或 **44**），与 AWDL 社交信道一致（无需关闭隔空投送）；
  2. Mac 接 **USB-C 千兆有线网卡**（彻底绕开 Wi-Fi 射频竞争）；
  3. 或临时终端执行 `sudo ifconfig awdl0 down` 验证（随时可用 `sudo ifconfig awdl0 up` 恢复）。

---

## 安全说明与致谢

- **安全边界**：ChromaBridge 面向可信局域网（家庭/办公室内网或 Tailscale/WireGuard 专网）设计，视频流不加密、不鉴权，请勿将 `48100` 端口暴露至公网；可通过 `--bind <指定网卡IP>` 限定监听地址。详见 [SECURITY.md](../SECURITY.md)。
- **开源致谢**：感谢 [mpv](https://mpv.io/)、[shinchiro/mpv-winbuild-cmake](https://github.com/shinchiro/mpv-winbuild-cmake)、[FFmpeg](https://ffmpeg.org/)、[libplacebo](https://code.videolan.org/videolan/libplacebo) 与 [Deskflow](https://github.com/deskflow/deskflow) 社区提供的优秀底层组件。
- **许可协议**：[MIT License](../LICENSE)。
