#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CORE_DIR="${ROOT_DIR}/core"
RES_DIR="${ROOT_DIR}/flux-vpn/Resources"
DERIVED_DIR="$(mktemp -d /tmp/flux-vpn-build.XXXXXX)"
INSTALL_APP="/Applications/FluxVPN.app"
LSREG="/System/Library/Frameworks/CoreServices.framework/Versions/Current/Frameworks/LaunchServices.framework/Versions/Current/Support/lsregister"

cleanup() {
  # Unregister temporary build apps so Spotlight never shows duplicate entries
  if [ -x "${LSREG}" ]; then
    find "${DERIVED_DIR}" -maxdepth 5 -name "*.app" -exec "${LSREG}" -u {} \; 2>/dev/null || true
  fi
  rm -rf "${DERIVED_DIR}"
}
trap cleanup EXIT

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

echo "[3/4] Verifying embedded daemon and AppIcon..."
ls -lh "${BUILT_APP}/Contents/Resources/flux-vpnd"
ls -lh "${BUILT_APP}/Contents/Resources/AppIcon.icns" || true

if [ "${1:-}" = "--install" ]; then
  echo "[4/4] Installing to ${INSTALL_APP}..."
  osascript -e 'tell application "FluxVPN" to quit' 2>/dev/null || true
  sleep 0.5
  rm -rf "${INSTALL_APP}"
  cp -R "${BUILT_APP}" "${INSTALL_APP}"
  if [ -x "${LSREG}" ]; then
    "${LSREG}" -f -R -trusted "${INSTALL_APP}" 2>/dev/null || true
  fi
  echo "[+] Installed: ${INSTALL_APP}"
else
  OUT_DIR="${ROOT_DIR}/dist"
  mkdir -p "${OUT_DIR}"
  rm -rf "${OUT_DIR}/FluxVPN.app"
  cp -R "${BUILT_APP}" "${OUT_DIR}/FluxVPN.app"
  echo "[4/4] Build complete: ${OUT_DIR}/FluxVPN.app"
  echo "      Run with --install to install directly into ${INSTALL_APP}"
fi
