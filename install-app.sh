#!/usr/bin/env bash
# One-line macOS installer for agentc.app + CLI.
#
# Usage:
#   curl -fsSL https://raw.githubusercontent.com/jimmyrogue/agentc/main/install-app.sh | bash
#   curl -fsSL https://raw.githubusercontent.com/jimmyrogue/agentc/main/install-app.sh | bash -s -- --version v0.2.0
#   ./install-app.sh --dmg dist/agentc.dmg
set -euo pipefail

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "Error: install-app.sh is only supported on macOS." >&2
  exit 1
fi

REPO="${AGENTC_REPO:-jimmyrogue/agentc}"
APP_DEST="/Applications/agentc.app"
CLI_LINK_DIR="${HOME}/.local/bin"
REQUESTED_VERSION=""
LOCAL_DMG=""
OPEN_AFTER=false

info() { printf '  \033[1;32m✔\033[0m %s\n' "$1"; }
warn() { printf '  \033[1;33m!\033[0m %s\n' "$1"; }
err()  { printf '  \033[1;31m✘\033[0m %s\n' "$1" >&2; exit 1; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    -v|--version)
      [[ $# -ge 2 ]] || err "--version requires a tag, e.g. v0.2.0"
      REQUESTED_VERSION="$2"
      shift 2
      ;;
    --version=*)
      REQUESTED_VERSION="${1#*=}"
      shift
      ;;
    --dmg)
      [[ $# -ge 2 ]] || err "--dmg requires a file path"
      LOCAL_DMG="$2"
      shift 2
      ;;
    --dmg=*)
      LOCAL_DMG="${1#*=}"
      shift
      ;;
    --open)
      OPEN_AFTER=true
      shift
      ;;
    -h|--help)
      cat <<'EOF'
agentc macOS installer

Usage:
  curl -fsSL https://raw.githubusercontent.com/jimmyrogue/agentc/main/install-app.sh | bash
  install-app.sh [--version vX.Y.Z] [--dmg path/to/agentc.dmg] [--open]
EOF
      exit 0
      ;;
    *)
      err "Unknown option: $1"
      ;;
  esac
done

TMP_DIR="$(mktemp -d)"
MOUNT_POINT=""
cleanup() {
  if [[ -n "${MOUNT_POINT}" && -d "${MOUNT_POINT}" ]]; then
    hdiutil detach "${MOUNT_POINT}" -quiet >/dev/null 2>&1 || true
  fi
  rm -rf "${TMP_DIR}"
}
trap cleanup EXIT

DMG_PATH=""
if [[ -n "${LOCAL_DMG}" ]]; then
  [[ -f "${LOCAL_DMG}" ]] || err "DMG not found: ${LOCAL_DMG}"
  DMG_PATH="${LOCAL_DMG}"
  info "Using local DMG: ${DMG_PATH}"
else
  ARCH="$(uname -m)"
  if [[ "${ARCH}" != "arm64" ]]; then
    warn "Detected ${ARCH}; official DMG builds target Apple Silicon (arm64)."
  fi

  API_URL="https://api.github.com/repos/${REPO}/releases/latest"
  if [[ -n "${REQUESTED_VERSION}" ]]; then
    case "${REQUESTED_VERSION}" in
      v*) TAG="${REQUESTED_VERSION}" ;;
      *)  TAG="v${REQUESTED_VERSION}" ;;
    esac
    API_URL="https://api.github.com/repos/${REPO}/releases/tags/${TAG}"
  fi

  info "Fetching release metadata from ${REPO}..."
  RELEASE_JSON="$(curl -fsSL "${API_URL}")" || err "Failed to fetch release from ${API_URL}"
  DMG_URL="$(printf '%s' "${RELEASE_JSON}" | grep -Eo 'https://[^"]+\.dmg' | head -n 1 || true)"
  [[ -n "${DMG_URL}" ]] || err "No .dmg asset found in release (${API_URL})."

  DMG_PATH="${TMP_DIR}/agentc.dmg"
  info "Downloading $(basename "${DMG_URL}")..."
  curl -fL --progress-bar "${DMG_URL}" -o "${DMG_PATH}"
fi

MOUNT_POINT="${TMP_DIR}/mnt"
mkdir -p "${MOUNT_POINT}"
info "Mounting disk image..."
hdiutil attach "${DMG_PATH}" -mountpoint "${MOUNT_POINT}" -nobrowse -readonly -quiet

APP_SRC="${MOUNT_POINT}/agentc.app"
[[ -d "${APP_SRC}" ]] || err "agentc.app not found inside DMG."

# Only stop the GUI app (never kill CLI `agentc run` / `agentc sh` VM sessions).
GUI_PIDS="$(ps -axo pid=,args= | awk '
  /\/Applications\/agentc\.app\/Contents\/MacOS\/agentc([[:space:]]|$)/ {
    cmd = $0
    sub(/^[[:space:]]*[0-9]+[[:space:]]+/, "", cmd)
    if (cmd ~ /agentc([[:space:]]+(-psn_[^[:space:]]+|ui([[:space:]]|$)))?$/) {
      print $1
    }
  }
')"
if [[ -n "${GUI_PIDS}" ]]; then
  info "Stopping running agentc GUI (leaving active VM sessions untouched)..."
  osascript -e 'tell application id "sb.lao.agentc" to quit' >/dev/null 2>&1 || true
  sleep 0.6
  for pid in ${GUI_PIDS}; do
    kill "${pid}" >/dev/null 2>&1 || true
  done
  sleep 0.3
fi

info "Installing to ${APP_DEST}..."
rm -rf "${APP_DEST}"
ditto "${APP_SRC}" "${APP_DEST}"
xattr -dr com.apple.quarantine "${APP_DEST}" >/dev/null 2>&1 || true

mkdir -p "${CLI_LINK_DIR}"
ln -sf "${APP_DEST}/Contents/MacOS/agentc" "${CLI_LINK_DIR}/agentc"
info "Linked CLI -> ${CLI_LINK_DIR}/agentc"

if [[ ":${PATH}:" != *":${CLI_LINK_DIR}:"* ]]; then
  warn "Add ${CLI_LINK_DIR} to your PATH to run 'agentc' from any terminal."
fi

info "Installed agentc successfully."
if [[ "${OPEN_AFTER}" == true ]]; then
  open -a "${APP_DEST}"
else
  printf '\n  Launch GUI: open -a /Applications/agentc.app\n'
fi
