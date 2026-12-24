#!/bin/zsh
# Builds build/SyncSpeaker.app: release binary + web UI + Info.plist, then signs it.
#
# macOS ties privacy permissions (System Audio Recording, Microphone, Automation) to the signature. With a certificate
# from Apple in the keychain, every build counts as the same app and keeps them. A free Apple account is enough: Xcode ›
# Settings › Accounts › Manage Certificates. Without one the app is signed ad hoc, and asks again after every build.
#
#   SIGN_ID="Apple Development: …" scripts/build-app.sh    uses that certificate; "-" signs ad hoc
#   RELEASE=1 scripts/build-app.sh                         for scripts/release.sh: also runs on Intel Macs
set -euo pipefail
cd "$(dirname "$0")/.."

APP=build/SyncSpeaker.app

if [[ -z "${SIGN_ID:-}" ]]; then
  identities="$(security find-identity -v -p codesigning)"
  for kind in "Developer ID Application" "Apple Development"; do
    # By its hash, because a renewed certificate can have the same name as the old one.
    SIGN_ID="$(sed -n "s/.* \([0-9A-F]\{40\}\) \"$kind: .*/\1/p" <<< "$identities" | head -1)"
    [[ -n "$SIGN_ID" ]] && break
  done
fi
SIGN_ID="${SIGN_ID:--}"

if command -v npm >/dev/null; then
  (cd web && npm install --no-audit --no-fund && npm run build)
else
  echo "npm not found; using existing web/dist" >&2
fi
[[ -f web/dist/index.html ]] || { echo "web/dist is missing; install Node and rerun" >&2; exit 1; }

build_args=(-c release)
[[ -n "${RELEASE:-}" ]] && build_args+=(--arch arm64 --arch x86_64)
swift build $build_args --product SyncSpeaker
BIN="$(swift build $build_args --show-bin-path)/SyncSpeaker"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/SyncSpeaker"
cp Apps/Mac/Info.plist "$APP/Contents/Info.plist"
cp -R web/dist "$APP/Contents/Resources/web"

# The Icon Composer icon needs Xcode 26 or later; the Command Line Tools alone have no actool.
# Paths are absolute because actool's background helper keeps the folder of whoever started it.
icon_log="$(xcrun actool "$PWD/Apps/AppIcon.icon" --compile "$PWD/$APP/Contents/Resources" \
  --app-icon AppIcon --platform macosx --minimum-deployment-target 15.0 \
  --output-partial-info-plist "$(mktemp)" 2>&1)" || true
if [[ ! -f "$APP/Contents/Resources/AppIcon.icns" ]]; then
  echo "$icon_log" >&2
  echo "Building without the app icon (it needs Xcode 26 or later; see above)" >&2
fi

sign_args=(--force --sign "$SIGN_ID" --entitlements Apps/Mac/SyncSpeaker.entitlements)
[[ "$SIGN_ID" != "-" ]] && sign_args+=(--options runtime)
# Apple only notarizes signatures with a time from its own server.
[[ -n "${RELEASE:-}" ]] && sign_args+=(--timestamp)
codesign "${sign_args[@]}" "$APP"
codesign --verify --verbose=1 "$APP"
if [[ "$SIGN_ID" == "-" ]]; then
  echo "Built $APP, signed ad hoc: macOS asks for its permissions again after every build"
else
  echo "Built $APP, signed by $(codesign -dvv "$APP" 2>&1 | sed -n 's/^Authority=//p' | head -1)"
fi
