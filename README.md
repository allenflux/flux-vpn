# FluxVPN

High-performance, dual-mode encrypted personal VPN engineered for **Linux VPS (Docker Compose)** and **macOS (Native SwiftUI + `utun` Daemon)**.

## Architecture

```
┌─────────────────────────────────────────┐        ┌──────────────────────────────────────────┐
│            macOS Client                 │        │         VPS Server (Docker Host)         │
│                                         │        │                                          │
│  FluxVPN.app (SwiftUI + MenuBarExtra)   │        │  flux-server (Go, Multi-Queue TUN)       │
│        │  Unix IPC (/var/run/flux-vpnd) │        │   ├─ SO_REUSEPORT Multi-Core UDP :4433   │
│        ▼                                │        │   ├─ TLS 1.3 TCP Fallback       :4433    │
│  flux-vpnd (Root LaunchDaemon, utun)    │◄──────►│   ├─ Linux TUN (flux0, 10.99.0.1/24)     │
│   ├─ Zero-Copy utun Packet Pipeline     │  UDP   │   ├─ Dedicated iptables FLUXVPN chains   │
│   ├─ Auto Failover: UDP ──► TLS 1.3     │  or    │   ├─ BBR + FQ + 16MB Socket Buffers      │
│   ├─ Crash-Safe Route/DNS/IPv6 Guard    │ TLS1.3 │   └─ Health Check (127.0.0.1:9900)       │
│   └─ Wi-Fi Roaming & Auto-Reconnect     │        │                                          │
└─────────────────────────────────────────┘        └──────────────────────────────────────────┘
```

## Security & Cryptography (`FluxProto v1`)

- **1-RTT Mutual-Authenticated Key Exchange (Noise-IK inspired)**:
  - Ephemeral + static **X25519** (`ee`, `es`, `se`, `ss`) + **256-bit PSK** via **HKDF-SHA256**.
  - Provides **Perfect Forward Secrecy**, **KCI resistance**, and **post-quantum symmetric defense-in-depth**.
  - Encrypted client identity + strictly monotonic per-peer handshake timestamps prevent handshake replay.
- **Active-Probe Resistance**: Unauthenticated UDP packets are silently dropped with zero response.
- **Data-Plane AEAD**:
  - **AES-256-GCM** (default, hardware-accelerated via Apple Silicon ARMv8 Crypto & x86_64 VAES/AES-NI — **>2.5 GB/s per core, 0 allocs/op**)
  - **ChaCha20-Poly1305** (RFC 8439, selectable in client Settings)
  - Full 16-byte wire header bound as AEAD AAD; 64-bit monotonic counter with **2048-packet RFC 6479 sliding-window anti-replay**.
- **Hitless Automatic Rekeying**: Rotates session keys every 10 minutes or $2^{28}$ packets using dual cipher slots so in-flight packets are never dropped.
- **TLS 1.3 Fallback Channel**: Enforces `TLS 1.3` with cryptographic **SHA-256 SPKI certificate pinning** + FluxVPN mutual handshake, using single-layer TLS 1.3 encryption (zero redundant double encryption) when UDP is blocked or throttled.

## Stability & Performance Features

- **Zero-Allocation Hot Path**: `sync.Pool` aligned packet buffers, in-place macOS `utun` 4-byte PI headroom, in-place AEAD nonce slicing (`0 B/op, 0 allocs/op`).
- **Multi-Core Server Pipeline**: Linux `IFF_MULTI_QUEUE` TUN + `SO_REUSEPORT` multi-socket UDP workers + lock-free RCU session routing table (`atomic.Pointer`).
- **TCP MSS Clamping**: Zero-allocation RFC 1624 incremental-checksum MSS clamping (`MTU - 40 = 1340`) on both client and server plus iptables `TCPMSS`.
- **Dead Peer Detection & Auto-Reconnect**: 5-second encrypted keepalives with live RTT measurement, proactive Wi-Fi gateway change detection, and crash-safe route/DNS/IPv6 recovery (`/var/run/flux-vpnd-recovery.json`).

## Server Deployment (Docker Compose)

On any Linux VPS with `/dev/net/tun` and Docker Compose:

```bash
git clone https://github.com/allenflux/flux-vpn.git /opt/flux-vpn
cd /opt/flux-vpn
chmod +x deploy/scripts/init-server.sh
sudo ./deploy/scripts/init-server.sh <YOUR_VPS_PUBLIC_IP>
```

What `init-server.sh` does:
1. Applies high-performance kernel tuning (`deploy/sysctl-tuning.conf`: BBR, FQ, 16MB socket buffers, IPv4 forwarding).
2. Builds the lightweight Alpine image (`deploy/Dockerfile`, ~16MB).
3. Generates unique X25519 keys, 256-bit PSK, Ed25519 TLS 1.3 certificate + SPKI pin, and `deploy/config/client-profile.json`.
4. Starts `flux-vpn-server` via `docker compose up -d` with `network_mode: host`, `NET_ADMIN`, `/dev/net/tun`, and healthchecks.

### Server Operations

```bash
cd /opt/flux-vpn/deploy
docker compose ps
docker compose logs -f
curl -s http://127.0.0.1:9900/healthz
```

## macOS Client Build & Installation

Requirements: macOS (Apple Silicon), Go 1.24+, Xcode.

```bash
chmod +x scripts/build-macos-app.sh
./scripts/build-macos-app.sh --install
open /Applications/FluxVPN.app
```

First-time setup inside **FluxVPN.app**:
1. Go to **Settings → Import JSON** and import `client-profile.json` from your VPS (stored locally at `~/Library/Application Support/FluxVPN/profile.json` with `0600` permissions).
2. Click **Install Now** once to install the embedded `flux-vpnd` LaunchDaemon (standard macOS admin password prompt).
3. Click the **Power** button (or use the Menu Bar shield icon) for instant 1-click encrypted VPN connections.

## Repository Layout

- `core/` — Shared Go VPN protocol, crypto, TUN drivers, UDP/TLS transports, `flux-server`, `flux-vpnd`, `flux-keygen`.
- `deploy/` — `Dockerfile`, `docker-compose.yml`, `.env.example`, `sysctl-tuning.conf`, and `scripts/init-server.sh`.
- `flux-vpn/` — Native macOS SwiftUI client application & MenuBarExtra.
- `scripts/` — macOS release build & install script.

## Testing & Benchmarks

```bash
cd core
go test -v -race ./...
go test -bench=. -benchmem ./pkg/proto
```
