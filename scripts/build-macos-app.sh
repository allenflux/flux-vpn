#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CORE_DIR="${ROOT_DIR}/core"
RES_DIR="${ROOT_DIR}/flux-vpn/Resources"
DERIVED_DIR="$(mktemp -d /tmp/flux-vpn-build.XXXXXX)"
INSTALL_APP="/Applications/FluxVPN.app"
LSREG="/System/Library/Frameworks/CoreServices.framework/Versions/Current/Frameworks/LaunchServices.framework/Versions/Current/Support/lsregister"
VERSION="1.0.0"

DO_INSTALL=false
DO_DMG=false
ADHOC_SIGN=false
EMBED_PROFILE=""

while [ $# -gt 0 ]; do
  case "$1" in
    --install)
      DO_INSTALL=true
      ;;
    --dmg)
      DO_DMG=true
      ADHOC_SIGN=true
      ;;
    --adhoc)
      ADHOC_SIGN=true
      ;;
    --embed-profile)
      shift
      EMBED_PROFILE="${1:-}"
      if [ -z "${EMBED_PROFILE}" ] || [ ! -f "${EMBED_PROFILE}" ]; then
        echo "error: --embed-profile requires an existing JSON file path" >&2
        exit 1
      fi
      ;;
    *)
      echo "Usage: $0 [--install] [--dmg] [--adhoc] [--embed-profile /path/to/profile.json]" >&2
      exit 1
      ;;
  esac
  shift
done

cleanup() {
  rm -f "${RES_DIR}/default-profile.json"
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

if [ -n "${EMBED_PROFILE}" ]; then
  echo "[*] Embedding default profile into app bundle (will NOT touch git)"
  cp "${EMBED_PROFILE}" "${RES_DIR}/default-profile.json"
fi

echo "[2/4] Building FluxVPN.app (Release, macOS 14.0+)..."
cd "${ROOT_DIR}"
XCODE_SIGN_ARGS=()
if [ "${ADHOC_SIGN}" = true ]; then
  # Ad-hoc signing for distributable GitHub Releases: avoids embedding personal Apple ID email/name
  XCODE_SIGN_ARGS=(
    CODE_SIGN_STYLE=Manual
    CODE_SIGN_IDENTITY="-"
    DEVELOPMENT_TEAM=""
  )
fi

xcodebuild \
  -project "${ROOT_DIR}/flux-vpn.xcodeproj" \
  -scheme flux-vpn \
  -configuration Release \
  -derivedDataPath "${DERIVED_DIR}" \
  ${XCODE_SIGN_ARGS[@]+"${XCODE_SIGN_ARGS[@]}"} \
  build | tail -n 20

BUILT_APP="${DERIVED_DIR}/Build/Products/Release/flux-vpn.app"
if [ ! -d "${BUILT_APP}" ]; then
  echo "error: built app not found at ${BUILT_APP}" >&2
  exit 1
fi

echo "[3/4] Verifying embedded daemon and AppIcon..."
ls -lh "${BUILT_APP}/Contents/Resources/flux-vpnd"
ls -lh "${BUILT_APP}/Contents/Resources/AppIcon.icns" || true

if [ "${DO_INSTALL}" = true ]; then
  echo "[4/4] Installing to ${INSTALL_APP}..."
  osascript -e 'tell application "FluxVPN" to quit' 2>/dev/null || true
  sleep 0.5
  rm -rf "${INSTALL_APP}"
  cp -R "${BUILT_APP}" "${INSTALL_APP}"
  if [ -x "${LSREG}" ]; then
    "${LSREG}" -f -R -trusted "${INSTALL_APP}" 2>/dev/null || true
  fi
  echo "[+] Installed: ${INSTALL_APP}"
fi

if [ "${DO_DMG}" = true ]; then
  OUT_DIR="${ROOT_DIR}/dist"
  mkdir -p "${OUT_DIR}"
  DMG_STAGE="$(mktemp -d /tmp/flux-vpn-dmg.XXXXXX)"
  DMG_PATH="${OUT_DIR}/FluxVPN-v${VERSION}-macOS-arm64.dmg"
  cp -R "${BUILT_APP}" "${DMG_STAGE}/FluxVPN.app"
  ln -s /Applications "${DMG_STAGE}/Applications"
  rm -f "${DMG_PATH}"
  echo "[4/4] Creating distributable DMG: ${DMG_PATH}..."
  hdiutil create -volname "FluxVPN" -srcfolder "${DMG_STAGE}" -ov -format UDZO "${DMG_PATH}" >/dev/null
  rm -rf "${DMG_STAGE}"
  ls -lh "${DMG_PATH}"
  echo "[+] DMG ready: ${DMG_PATH}"
fi

if [ "${DO_INSTALL}" = false ] && [ "${DO_DMG}" = false ]; then
  OUT_DIR="${ROOT_DIR}/dist"
  mkdir -p "${OUT_DIR}"
  rm -rf "${OUT_DIR}/FluxVPN.app"
  cp -R "${BUILT_APP}" "${OUT_DIR}/FluxVPN.app"
  echo "[4/4] Build complete: ${OUT_DIR}/FluxVPN.app"
fi
