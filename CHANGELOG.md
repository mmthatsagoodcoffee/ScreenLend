# Changelog

Both apps must run the same minor version: 0.1.x and 0.2.x do not connect to each other. Pairing codes carry over between versions.

## 0.2.2

Windows only; the Mac app is unchanged from 0.2.0.

- The app keeps a small log (`%LOCALAPPDATA%\ScreenLend\screenlend.log`) of starts, exits, state changes and errors, so an unexpected stop can be explained. No pairing codes are written to it.
- An error in the panel no longer closes the app.
- The panel opens on the screen you clicked while the PC is only waiting for the Mac. It moves to another screen only when the Mac picture covers that one.

## 0.2.1

Windows only; the Mac app is unchanged from 0.2.0.

- While a monitor is lent, `Ctrl+Alt+Q` takes it back and `Ctrl+Alt+P` opens the panel, whatever has the focus. This helps when the lent monitor is the one with the taskbar.
- The panel no longer opens underneath the lent monitor's picture when another screen is available.

## 0.2.0

Update both apps together: this version changes the wire protocol.

- **Choose the PC monitor from the Mac.** The PC reports its monitors, and the Mac's menu has "Show on PC Monitor". The picture moves without dropping the connection.
- **Mirror mode.** Mac menu → Mode switches between a separate desktop and a copy of the Mac's own screen, while the display is on.
- **Stay available to the Mac.** A toggle in the Windows panel: the PC waits for the Mac from startup, on the monitor used last.
- The PC says so when the Mac runs a different protocol version, instead of waiting silently.
- The Mac handles each incoming connection on its own thread, so a stalled connection cannot delay the next one.
- Protocol v2: one key per direction and typed records. See [docs/PROTOCOL.md](docs/PROTOCOL.md).

## 0.1.1

Windows only.

- Fixed a freeze when taking the monitor back while the Mac was still streaming.

## 0.1.0

First release as ScreenLend, forked from [ChromaBridge](https://github.com/xx2689/chromabridge) 0.2.2.

- The stream is encrypted with AES-256-GCM, and both sides prove they hold a pairing code before any video is sent. ChromaBridge sent the stream unencrypted to any client that connected.
- Windows tray app with a built-in receiver, in place of the command-line receiver: click a monitor to lend it, click again to take it back. Several Macs can be paired.
- The Mac menu bar app runs the sender itself and shows the Mac's address and pairing code. The command-line tool and SSH switching are gone.
- Releases for both platforms are built by GitHub Actions.
