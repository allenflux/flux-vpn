#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CORE_DIR="${ROOT_DIR}/core"
RES_DIR="${ROOT_DIR}/flux-vpn/Resources"
DERIVED_DIR="${ROOT_DIR}/build"
INSTALL_APP="/Applications/FluxVPN.app"

echo "[1/4] Building macOS utun daemon (flux-vpnd)..."
mkdir -p "${RES_DIR}"
cd "${CORE_DIR}"
GOOS=darwin GOARCH=arm64 CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o "${RES_DIR}/flux-vpnd" ./cmd/flux-vpnd
chmod 755 "${RES_DIR}/flux-vpnd"

echo "[2/4] Building FluxVPN.app (Release)..."
cd "${ROOT_DIR}"
xcodebuild \
  -project "${ROOT_DIR}/flux-vpn.xcodeproj" \
  -scheme flux-vpn \
  -configuration Release \
  -derivedDataPath "${DERIVED_DIR}" \
  build | tail -n 20

BUILT_APP="${DERIVED_DIR}/Build/Products/Release/flux-vpn.app"
if [ ! -d "${BUILT_APP}" ]; then
  echo "error: built app not found at ${BUILT_APP}" >&2
  exit 1
fi

echo "[3/4] Verifying embedded flux-vpnd binary..."
ls -lh "${BUILT_APP}/Contents/Resources/flux-vpnd"

if [ "${1:-}" = "--install" ]; then
  echo "[4/4] Installing to ${INSTALL_APP}..."
  rm -rf "${INSTALL_APP}"
  cp -R "${BUILT_APP}" "${INSTALL_APP}"
  echo "[+] Installed: ${INSTALL_APP}"
else
  echo "[4/4] Build complete: ${BUILT_APP}"
  echo "      Run with --install to copy directly to ${INSTALL_APP}"
fi
