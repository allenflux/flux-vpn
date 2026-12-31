#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEPLOY_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
CONFIG_DIR="${DEPLOY_DIR}/config"

PUBLIC_HOST="${1:-}"

# 1. Apply kernel tuning (BBR + 16MB socket buffers)
if [ "$(id -u)" -eq 0 ]; then
  modprobe tcp_bbr 2>/dev/null || true
  cp "${DEPLOY_DIR}/sysctl-tuning.conf" /etc/sysctl.d/99-flux-vpn.conf
  sysctl --system >/dev/null
  echo "[+] Applied kernel tuning (BBR + 16MB buffers)"
fi

# 2. Build Docker image first
cd "${DEPLOY_DIR}"
docker compose build

# 3. Generate keys & TLS cert if config does not exist yet
mkdir -p "${CONFIG_DIR}"
chmod 700 "${CONFIG_DIR}"
if [ ! -f "${CONFIG_DIR}/server-config.json" ]; then
  if [ -z "${PUBLIC_HOST}" ]; then
    PUBLIC_HOST="$(curl -4 -fsS https://ifconfig.me || hostname -I | awk '{print $1}')"
  fi
  echo "[+] Generating FluxVPN server keys and client profile for host: ${PUBLIC_HOST}"
  docker run --rm --entrypoint /usr/local/bin/flux-keygen \
    -v "${CONFIG_DIR}:/out" \
    flux-vpn-server:latest \
    -out /out -host "${PUBLIC_HOST}" -udp-port 4433 -tls-port 4433 -cipher aes256gcm
  chmod 600 "${CONFIG_DIR}/server-config.json" "${CONFIG_DIR}/tls.key" "${CONFIG_DIR}/client-profile.json"
  echo "[+] Client profile written to: ${CONFIG_DIR}/client-profile.json"
fi

# 4. Launch server via docker compose
docker compose up -d
echo "[+] FluxVPN server started. Checking health..."
sleep 2
curl -fsS http://127.0.0.1:9900/healthz && echo ""
