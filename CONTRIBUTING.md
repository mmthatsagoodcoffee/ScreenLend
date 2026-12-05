# Contributing to ChromaBridge

Thanks for your interest in contributing to **ChromaBridge**!

## Development Setup

- **macOS (Apple Silicon)**: Xcode Command Line Tools (`swiftc`)
- **Windows cross-compile**: Go 1.24+

```bash
make build   # Build both macOS sender and Windows receiver
make test    # Run zsh syntax checks and Windows go vet
make doctor  # Probe local Apple Silicon HEVC 4:4:4 hardware support
```

## Guidelines

1. **Keep dependencies minimal** — The macOS sender uses only Apple system frameworks; the Windows supervisor uses only the Go standard library (`CGO_ENABLED=0`).
2. **Preserve zero-PII / generic config** — Never hardcode IPs, usernames, or machine-specific paths; route user settings through `~/.config/chromabridge/config.env` or CLI flags.
3. **Verify on real hardware** — When modifying capture, encoder, or decoder flags, include `ffprobe` / `mpv.log` verification notes and GPU model details in your PR description.

## Pull Requests

1. Fork the repository and create a focused feature/fix branch.
2. Run `make test && make build` before opening a PR.
3. Keep commit messages concise (Conventional Commits style preferred, e.g. `feat:`, `fix:`, `docs:`).
