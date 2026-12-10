# Security

## Model

- The Mac listens on TCP port 48100 while its display is on (active or paused), and also on 48101 when it offers two displays. It does not listen at all once the display is turned off or the app is quit.
- A PC must prove it holds the Mac's pairing code before any video is sent, and the stream is encrypted with AES-256-GCM. Details and limits: [docs/PROTOCOL.md](docs/PROTOCOL.md).
- The pairing code is the whole secret. Treat it like a password. If it may have leaked, choose **New Pairing Code…** in the Mac's menu and enter the new code on your PCs.
- ScreenLend is meant for a home or office LAN. Do not forward ports 48100 or 48101 to the internet.
- The protocol is built from standard primitives but has not been independently reviewed.
- On Windows the receiver downloads mpv from `shinchiro/mpv-winbuild-cmake` on first use, without pinning a hash.

## Reporting a problem

Please report security issues privately through GitHub Security Advisories on this repository, not in a public issue.
