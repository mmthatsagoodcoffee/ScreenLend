# Security Policy

## Trust Model

ChromaBridge is designed strictly for **trusted local networks** (home/office LAN or private VPN/Tailscale overlays):

- The raw HEVC TCP stream on port `48100` (default) is **unencrypted and unauthenticated**.
- **Do not** expose port `48100` to the public Internet or untrusted Wi-Fi networks.
- On multi-homed Macs, restrict binding to a specific LAN or VPN interface using `--bind <IPv4>`.
- Remote switching over SSH relies on your existing OpenSSH key authentication; ChromaBridge never stores passwords.

## Reporting a Vulnerability

If you discover a security issue, please report it privately via GitHub Security Advisories on this repository rather than opening a public issue.
