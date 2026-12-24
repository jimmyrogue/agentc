#!/usr/bin/env bash
# Package agentc as a standalone macOS .app bundle (dist/agentc.app) and optional .dmg.
#
# Usage:
#   ./build-app.sh [--debug] [--install] [--dmg] [--skip-build] [--sign IDENTITY] [--notarize PROFILE]
#
# Options:
#   --debug              Build debug binary instead of release
#   --install            Atomically install to /Applications/agentc.app (auto-reloads running UI without touching VMs)
#   --reload-ui          Reload (or launch) only the GUI process after --install, keeping running VMs alive
#   --no-reload-ui       Do not reload the running GUI process after --install
#   --dmg                Also create a drag-to-Applications dist/agentc.dmg
#   --skip-build         Reuse the existing ./agentc binary instead of running ./build.sh
#   --sign IDENTITY      Code-signing identity (default: "-" ad-hoc; enables Hardened Runtime if non-adhoc)
#   --notarize PROFILE   Submit signed DMG/app to Apple notarytool using the given keychain profile and staple
#   --notarize-key PATH  Submit via App Store Connect API .p8 key (requires --notarize-key-id and --notarize-issuer)
#   --notarize-key-id ID App Store Connect API Key ID for --notarize-key
#   --notarize-issuer ID App Store Connect API Issuer UUID for --notarize-key
set -euo pipefail

if [[ "$(uname -s)" != "Darwin" ]]; then
    echo "Error: build-app.sh is only supported on macOS" >&2
    exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ENTITLEMENTS="${SCRIPT_DIR}/signing/agentc.entitlements"
BUILD_FLAGS=()
INSTALL=false
RELOAD_UI="auto"
MAKE_DMG=false
SKIP_BUILD=false
SIGN_IDENTITY="-"
NOTARIZE_PROFILE=""
NOTARIZE_KEY=""
NOTARIZE_KEY_ID=""
NOTARIZE_ISSUER=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --debug)
            BUILD_FLAGS+=(--debug)
            shift
            ;;
        --install)
            INSTALL=true
            shift
            ;;
        --reload-ui)
            RELOAD_UI="true"
            shift
            ;;
        --no-reload-ui)
            RELOAD_UI="false"
            shift
            ;;
        --dmg)
            MAKE_DMG=true
            shift
            ;;
        --skip-build)
            SKIP_BUILD=true
            shift
            ;;
        --sign)
            SIGN_IDENTITY="$2"
            shift 2
            ;;
        --sign=*)
            SIGN_IDENTITY="${1#*=}"
            shift
            ;;
        --notarize)
            NOTARIZE_PROFILE="$2"
            shift 2
            ;;
        --notarize=*)
            NOTARIZE_PROFILE="${1#*=}"
            shift
            ;;
        --notarize-key)
            NOTARIZE_KEY="$2"
            shift 2
            ;;
        --notarize-key=*)
            NOTARIZE_KEY="${1#*=}"
            shift
            ;;
        --notarize-key-id)
            NOTARIZE_KEY_ID="$2"
            shift 2
            ;;
        --notarize-key-id=*)
            NOTARIZE_KEY_ID="${1#*=}"
            shift
            ;;
        --notarize-issuer)
            NOTARIZE_ISSUER="$2"
            shift 2
            ;;
        --notarize-issuer=*)
            NOTARIZE_ISSUER="${1#*=}"
            shift
            ;;
        *)
            echo "Unknown option: $1" >&2
            exit 1
            ;;
    esac
done

VERSION="${BUILD_VERSION:-$(git -C "${SCRIPT_DIR}" describe --tags --abbrev=0 --match 'v[0-9]*' 2>/dev/null || echo "0.1.0")}"
VERSION="${VERSION#v}"
SHORT_VERSION="${BUILD_SHORT_VERSION:-${VERSION%%+*}}"
GIT_SHA="${BUILD_GIT_SHA:-$(git -C "${SCRIPT_DIR}" rev-parse --short HEAD 2>/dev/null || echo "dev")}"
GIT_SHA="${GIT_SHA:0:7}"
BUILD_NUM="${BUILD_NUMBER:-$(git -C "${SCRIPT_DIR}" rev-list --count HEAD 2>/dev/null || echo "0")}"
if ! [[ "${BUILD_NUM}" =~ ^[0-9]+$ ]]; then
    BUILD_NUM="0"
fi

if [[ "${SKIP_BUILD}" == false ]]; then
    BUILD_VERSION="${VERSION}" BUILD_GIT_SHA="${GIT_SHA}" BUILD_NUMBER="${BUILD_NUM}" \
        "${SCRIPT_DIR}/build.sh" ${BUILD_FLAGS[@]+"${BUILD_FLAGS[@]}"}
fi

BINARY_SRC="${SCRIPT_DIR}/agentc"
if [[ ! -x "${BINARY_SRC}" ]]; then
    echo "Error: ${BINARY_SRC} not found or not executable" >&2
    exit 1
fi

APP_NAME="agentc"
DIST_DIR="${SCRIPT_DIR}/dist"
APP_BUNDLE="${DIST_DIR}/${APP_NAME}.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"

rm -rf "${APP_BUNDLE}"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"

cp "${BINARY_SRC}" "${MACOS_DIR}/${APP_NAME}"
chmod +x "${MACOS_DIR}/${APP_NAME}"

if [[ -d "${SCRIPT_DIR}/Sources/agentc/Resources/Onboarding" ]]; then
    cp -R "${SCRIPT_DIR}/Sources/agentc/Resources/Onboarding" "${RESOURCES_DIR}/Onboarding"
fi

cp "${SCRIPT_DIR}/scripts/devtools-account.sh" "${RESOURCES_DIR}/devtools-account.sh"

if [[ -d "${SCRIPT_DIR}/Sources/agentc/Resources/Plugins" ]]; then
    cp -R "${SCRIPT_DIR}/Sources/agentc/Resources/Plugins" "${RESOURCES_DIR}/Plugins"
fi

BOOTSTRAP_SRC="${BOOTSTRAP_BINARY:-}"
if [[ -z "${BOOTSTRAP_SRC}" ]]; then
    for candidate in \
        "${HOME}/.agentc/bin/bootstrap" \
        "/Applications/agentc.app/Contents/Resources/bootstrap"; do
        if [[ -f "${candidate}" ]]; then
            BOOTSTRAP_SRC="${candidate}"
            break
        fi
    done
fi
if [[ -n "${BOOTSTRAP_SRC}" && -f "${BOOTSTRAP_SRC}" ]]; then
    echo "Bundling Linux bootstrap binary from ${BOOTSTRAP_SRC}..."
    cp "${BOOTSTRAP_SRC}" "${RESOURCES_DIR}/bootstrap"
    chmod 0755 "${RESOURCES_DIR}/bootstrap"
else
    echo "Warning: bootstrap binary not found at ${BOOTSTRAP_SRC}; target Macs will need ~/.agentc/bin/bootstrap." >&2
fi

MIHOMO_SRC="${MIHOMO_BINARY:-}"
if [[ -z "${MIHOMO_SRC}" ]]; then
    for candidate in \
        "${HOME}/.agentc/bin/mihomo" \
        "/Applications/Clash Party.app/Contents/Resources/sidecar/mihomo" \
        "/opt/homebrew/bin/mihomo" \
        "/usr/local/bin/mihomo"; do
        if [[ -x "${candidate}" ]]; then
            MIHOMO_SRC="${candidate}"
            break
        fi
    done
fi
if [[ -n "${MIHOMO_SRC}" && -f "${MIHOMO_SRC}" ]]; then
    echo "Bundling mihomo proxy sidecar from ${MIHOMO_SRC}..."
    cp "${MIHOMO_SRC}" "${RESOURCES_DIR}/mihomo"
    chmod 0755 "${RESOURCES_DIR}/mihomo"
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT
ICONSET_DIR="${TMP_DIR}/AppIcon.iconset"
mkdir -p "${ICONSET_DIR}"

echo "Generating AppIcon.icns..."
swift - "${ICONSET_DIR}" <<'SWIFT'
import AppKit
import Foundation

let outDir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)

func renderIcon(px: Int) -> Data {
  let size = NSSize(width: px, height: px)
  let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: px,
    pixelsHigh: px,
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
  )!
  rep.size = size
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
  let rect = NSRect(origin: .zero, size: size)
  let ctx = NSGraphicsContext.current!.cgContext

  let inset = CGFloat(px) * (20.0 / 256.0)
  let box = rect.insetBy(dx: inset, dy: inset)
  let cornerRadius = box.width * 0.225
  let path = NSBezierPath(roundedRect: box, xRadius: cornerRadius, yRadius: cornerRadius)

  ctx.saveGState()
  let shadow = NSShadow()
  shadow.shadowColor = NSColor(calibratedWhite: 0, alpha: 0.28)
  shadow.shadowOffset = NSSize(width: 0, height: -CGFloat(px) * (5.0 / 256.0))
  shadow.shadowBlurRadius = CGFloat(px) * (12.0 / 256.0)
  shadow.set()
  NSColor(calibratedRed: 0.11, green: 0.11, blue: 0.13, alpha: 1).setFill()
  path.fill()
  ctx.restoreGState()

  ctx.saveGState()
  path.addClip()
  let gradient = NSGradient(
    starting: NSColor(calibratedRed: 0.165, green: 0.165, blue: 0.195, alpha: 1),
    ending: NSColor(calibratedRed: 0.085, green: 0.085, blue: 0.102, alpha: 1)
  )
  gradient?.draw(in: box, angle: -90)
  ctx.restoreGState()

  let strokeWidth = max(1.0, CGFloat(px) * (1.5 / 256.0))
  let strokeRect = box.insetBy(dx: strokeWidth / 2, dy: strokeWidth / 2)
  let strokePath = NSBezierPath(
    roundedRect: strokeRect,
    xRadius: max(1, cornerRadius - strokeWidth / 2),
    yRadius: max(1, cornerRadius - strokeWidth / 2)
  )
  NSColor(calibratedWhite: 1, alpha: 0.13).setStroke()
  strokePath.lineWidth = strokeWidth
  strokePath.stroke()

  let fontSize = CGFloat(px) * (108.0 / 256.0)
  let font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .bold)
  let attrs: [NSAttributedString.Key: Any] = [
    .font: font,
    .foregroundColor: NSColor.white,
    .kern: -CGFloat(px) * (4.0 / 256.0),
  ]
  let label = NSAttributedString(string: "ac", attributes: attrs)
  let textSize = label.size()
  let textOrigin = NSPoint(
    x: box.midX - textSize.width / 2,
    y: box.midY - textSize.height / 2 + CGFloat(px) * (2.0 / 256.0)
  )
  label.draw(at: textOrigin)
  NSGraphicsContext.restoreGraphicsState()
  return rep.representation(using: .png, properties: [:])!
}

let specs: [(String, Int)] = [
  ("icon_16x16.png", 16),
  ("icon_16x16@2x.png", 32),
  ("icon_32x32.png", 32),
  ("icon_32x32@2x.png", 64),
  ("icon_128x128.png", 128),
  ("icon_128x128@2x.png", 256),
  ("icon_256x256.png", 256),
  ("icon_256x256@2x.png", 512),
  ("icon_512x512.png", 512),
  ("icon_512x512@2x.png", 1024),
]

for (name, px) in specs {
  try renderIcon(px: px).write(to: outDir.appendingPathComponent(name))
}
SWIFT

iconutil -c icns "${ICONSET_DIR}" -o "${RESOURCES_DIR}/AppIcon.icns"

cat > "${CONTENTS_DIR}/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleDisplayName</key>
  <string>agentc</string>
  <key>CFBundleExecutable</key>
  <string>agentc</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>sb.lao.agentc</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>agentc</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>${SHORT_VERSION}</string>
  <key>CFBundleVersion</key>
  <string>${BUILD_NUM}</string>
  <key>LSMinimumSystemVersion</key>
  <string>15.0</string>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSSupportsAutomaticGraphicsSwitching</key>
  <true/>
  <key>NSDesktopFolderUsageDescription</key>
  <string>agentc needs access to your Desktop folder so mounted workspaces and host development tools (such as Xcode builds) can read project files.</string>
  <key>NSDocumentsFolderUsageDescription</key>
  <string>agentc needs access to your Documents folder so mounted workspaces and host development tools can read project files.</string>
  <key>NSDownloadsFolderUsageDescription</key>
  <string>agentc needs access to your Downloads folder so mounted workspaces and host development tools can read project files.</string>
</dict>
</plist>
PLIST

echo "Signing ${APP_BUNDLE} with identity '${SIGN_IDENTITY}'..."
SIGN_COMMON_ARGS=(--sign "${SIGN_IDENTITY}" --force)
if [[ "${SIGN_IDENTITY}" != "-" ]]; then
    SIGN_COMMON_ARGS+=(--options runtime --timestamp)
fi
# Sign nested Mach-O sidecar binaries explicitly before the outer bundle (required for notarization;
# avoids --deep stumbling over non-Mach-O resources such as the Linux ELF bootstrap).
if [[ -f "${RESOURCES_DIR}/mihomo" ]]; then
    codesign "${SIGN_COMMON_ARGS[@]}" "${RESOURCES_DIR}/mihomo"
fi
codesign "${SIGN_COMMON_ARGS[@]}" --entitlements "${ENTITLEMENTS}" "${APP_BUNDLE}"
codesign --verify --deep --strict "${APP_BUNDLE}"
echo "Done → ${APP_BUNDLE}"

if [[ "${MAKE_DMG}" == true ]]; then
    DMG_PATH="${DIST_DIR}/${APP_NAME}.dmg"
    DMG_STAGE="${TMP_DIR}/dmg-stage"
    mkdir -p "${DMG_STAGE}"
    cp -R "${APP_BUNDLE}" "${DMG_STAGE}/"
    ln -s /Applications "${DMG_STAGE}/Applications"
    rm -f "${DMG_PATH}"
    echo "Creating ${DMG_PATH}..."
    hdiutil create -volname "${APP_NAME}" -srcfolder "${DMG_STAGE}" -ov -format UDZO "${DMG_PATH}" >/dev/null
    if [[ "${SIGN_IDENTITY}" != "-" ]]; then
        codesign --sign "${SIGN_IDENTITY}" --timestamp --force "${DMG_PATH}"
    fi
    echo "Done → ${DMG_PATH}"
fi

NOTARY_AUTH_ARGS=()
if [[ -n "${NOTARIZE_PROFILE}" ]]; then
    NOTARY_AUTH_ARGS=(--keychain-profile "${NOTARIZE_PROFILE}")
elif [[ -n "${NOTARIZE_KEY}" ]]; then
    if [[ -z "${NOTARIZE_KEY_ID}" || -z "${NOTARIZE_ISSUER}" ]]; then
        echo "Error: --notarize-key requires --notarize-key-id and --notarize-issuer" >&2
        exit 1
    fi
    NOTARY_AUTH_ARGS=(--key "${NOTARIZE_KEY}" --key-id "${NOTARIZE_KEY_ID}" --issuer "${NOTARIZE_ISSUER}")
fi

if [[ ${#NOTARY_AUTH_ARGS[@]} -gt 0 ]]; then
    if [[ "${SIGN_IDENTITY}" == "-" ]]; then
        echo "Error: notarization requires a Developer ID --sign identity" >&2
        exit 1
    fi
    if [[ "${MAKE_DMG}" == true ]]; then
        echo "Submitting ${DMG_PATH} for Apple notarization..."
        xcrun notarytool submit "${DMG_PATH}" "${NOTARY_AUTH_ARGS[@]}" --wait
        echo "Stapling notarization ticket to ${DMG_PATH} and ${APP_BUNDLE}..."
        xcrun stapler staple "${DMG_PATH}"
        xcrun stapler staple "${APP_BUNDLE}"
        xcrun stapler validate "${DMG_PATH}"
    else
        NOTARY_ZIP="${TMP_DIR}/${APP_NAME}.zip"
        ditto -c -k --keepParent "${APP_BUNDLE}" "${NOTARY_ZIP}"
        echo "Submitting ${APP_BUNDLE} for Apple notarization..."
        xcrun notarytool submit "${NOTARY_ZIP}" "${NOTARY_AUTH_ARGS[@]}" --wait
        echo "Stapling notarization ticket to ${APP_BUNDLE}..."
        xcrun stapler staple "${APP_BUNDLE}"
    fi
fi

if [[ "${INSTALL}" == true ]]; then
    TARGET="/Applications/${APP_NAME}.app"
    BACKUP="/Applications/.${APP_NAME}-old"
    STAGE="/Applications/.${APP_NAME}-staging.$$"
    echo "Installing to ${TARGET}..."
    rm -rf "${STAGE}"
    cp -R "${APP_BUNDLE}" "${STAGE}"
    codesign --verify --deep --strict "${STAGE}"
    if [[ -d "${BACKUP}" ]]; then
        RETIRED="${TMPDIR:-/tmp}/agentc-retired-$$"
        rm -rf "${RETIRED}"
        mv "${BACKUP}" "${RETIRED}" 2>/dev/null || rm -rf "${BACKUP}"
    fi
    if [[ -d "${TARGET}" ]]; then
        mv "${TARGET}" "${BACKUP}"
    fi
    mv "${STAGE}" "${TARGET}"
    echo "Installed → ${TARGET}"

    if [[ "${RELOAD_UI}" != "false" ]]; then
        UI_PIDS=()
        if [[ -f "${HOME}/.agentc/ui.pid" ]]; then
            RECORDED_PID="$(tr -d '[:space:]' < "${HOME}/.agentc/ui.pid" || true)"
            if [[ "${RECORDED_PID}" =~ ^[0-9]+$ ]] && kill -0 "${RECORDED_PID}" 2>/dev/null; then
                CMD_LINE="$(ps -p "${RECORDED_PID}" -o command= 2>/dev/null || true)"
                if [[ "${CMD_LINE}" == *"/agentc"* ]] && [[ ! "${CMD_LINE}" =~ [[:space:]](run|sh|exec|init|profiles|images|configs|update|version|migrate-from-claudec|--agentc-)([[:space:]]|$) ]]; then
                    UI_PIDS+=("${RECORDED_PID}")
                fi
            fi
        fi
        while IFS= read -r line; do
            [[ -z "${line}" ]] && continue
            PID_COL="$(awk '{print $1}' <<< "${line}")"
            CMD_COL="$(sed -E 's/^[[:space:]]*[0-9]+[[:space:]]+//' <<< "${line}")"
            if [[ "${CMD_COL}" == "/Applications/${APP_NAME}.app/Contents/MacOS/${APP_NAME}" ]] \
                || [[ "${CMD_COL}" == "/Applications/${APP_NAME}.app/Contents/MacOS/${APP_NAME} -psn_"* ]] \
                || [[ "${CMD_COL}" == "/Applications/${APP_NAME}.app/Contents/MacOS/${APP_NAME} ui"* ]] \
                || [[ "${CMD_COL}" == "/Applications/.${APP_NAME}-old/Contents/MacOS/${APP_NAME}" ]] \
                || [[ "${CMD_COL}" == "/Applications/.${APP_NAME}-old/Contents/MacOS/${APP_NAME} -psn_"* ]] \
                || [[ "${CMD_COL}" == "/Applications/.${APP_NAME}-old/Contents/MacOS/${APP_NAME} ui"* ]]; then
                if [[ " ${UI_PIDS[*]-} " != *" ${PID_COL} "* ]]; then
                    UI_PIDS+=("${PID_COL}")
                fi
            fi
        done < <(ps -axo pid=,command=)

        if [[ ${#UI_PIDS[@]} -gt 0 ]]; then
            echo "Reloading UI process (${UI_PIDS[*]}) without interrupting running VMs..."
            for ui_pid in "${UI_PIDS[@]}"; do
                kill -TERM "${ui_pid}" 2>/dev/null || true
            done
            for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
                STILL_ALIVE=false
                for ui_pid in "${UI_PIDS[@]}"; do
                    if kill -0 "${ui_pid}" 2>/dev/null; then
                        STILL_ALIVE=true
                    fi
                done
                [[ "${STILL_ALIVE}" == false ]] && break
                sleep 0.1
            done
            /usr/bin/open "${TARGET}"
        elif [[ "${RELOAD_UI}" == "true" ]]; then
            /usr/bin/open "${TARGET}"
        fi
    fi
fi
