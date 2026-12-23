#!/bin/zsh
# Makes build/SyncSpeaker-<version>.zip, which opens on any Mac without a warning: signed, and notarized by Apple.
#
# Needs a paid Apple Developer account, and once:
#   1. a "Developer ID Application" certificate: Xcode › Settings › Accounts › Manage Certificates
#   2. xcrun notarytool store-credentials syncspeaker      (asks for your Apple ID and an app-specific password)
#
# NOTARY_PROFILE picks another name for the stored credentials.
set -euo pipefail
cd "$(dirname "$0")/.."

APP=build/SyncSpeaker.app
PROFILE="${NOTARY_PROFILE:-syncspeaker}"

if [[ "$(security find-identity -v -p codesigning)" != *'"Developer ID Application: '* ]]; then
  echo "A release needs a \"Developer ID Application\" certificate, which comes with a paid Apple Developer account." >&2
  echo "For your own Macs you don't need one: use scripts/build-app.sh." >&2
  exit 1
fi
xcrun notarytool history --keychain-profile "$PROFILE" >/dev/null || {
  echo "Store your credentials first: xcrun notarytool store-credentials $PROFILE" >&2
  exit 1
}

RELEASE=1 scripts/build-app.sh
version="$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")"
ZIP="build/SyncSpeaker-$version.zip"
rm -f "$ZIP"

ditto -c -k --keepParent "$APP" "$ZIP"
result="$(xcrun notarytool submit "$ZIP" --keychain-profile "$PROFILE" --wait --output-format json)"
if [[ "$(jq -r .status <<< "$result")" != Accepted ]]; then
  # Not something to hand out.
  rm -f "$ZIP"
  echo "Apple didn't accept it:" >&2
  xcrun notarytool log "$(jq -r .id <<< "$result")" --keychain-profile "$PROFILE" >&2
  exit 1
fi

# With the ticket attached it also opens on a Mac that is offline.
xcrun stapler staple "$APP"
spctl --assess --type execute --verbose "$APP"
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"
echo "Built $ZIP"
