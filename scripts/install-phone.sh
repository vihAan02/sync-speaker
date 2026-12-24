#!/bin/zsh
# Builds the iPhone app and installs it on the iPhone that is connected by cable or on the same Wi-Fi.
#
# With a free Apple account the app stops opening after 7 days, with a paid one after a year. Running this again brings
# it back, with its rooms and settings. Needs Xcode with your account added, XcodeGen, and Developer Mode on the iPhone.
#
#   TEAM_ID=…     another team than that of your Apple Development certificate
#   BUNDLE_ID=…   another app ID, if Apple says that dev.syncspeaker.phone isn't available to your team
#   PHONE=…       which iPhone, by name, if there are several
set -euo pipefail
cd "$(dirname "$0")/.."

fail() { echo "$1" >&2; exit 1 }

command -v xcodegen >/dev/null || fail "XcodeGen is missing: brew install xcodegen"

if [[ -z "${TEAM_ID:-}" ]]; then
  TEAM_ID="$(security find-certificate -c "Apple Development" -p 2>/dev/null | openssl x509 -noout -subject -nameopt multiline 2>/dev/null |
    sed -n 's/ *organizationalUnitName *= *//p')" || true
  [[ -n "$TEAM_ID" ]] || fail "No Apple Development certificate found. Add your account in Xcode › Settings › Accounts, then Manage Certificates › + › Apple Development."
fi

devices="$(mktemp)"
trap 'rm -f "$devices"' EXIT
xcrun devicectl list devices --quiet --json-output "$devices" >/dev/null
phones="$(jq -r --arg name "${PHONE:-}" '.result.devices[]
  | select(.hardwareProperties.deviceType == "iPhone" and .hardwareProperties.reality == "physical")
  | select(.connectionProperties.pairingState == "paired" and .connectionProperties.tunnelState != "unavailable")
  | select($name == "" or .deviceProperties.name == $name)
  | [.hardwareProperties.udid, .deviceProperties.name] | @tsv' "$devices")"
[[ -n "$phones" ]] || fail "No iPhone found. Connect it by cable, unlock it and tap Trust."
[[ "$(wc -l <<< "$phones")" -eq 1 ]] || fail "Several iPhones found. Pick one with PHONE=\"name\":
$(cut -f2 <<< "$phones")"
udid="$(cut -f1 <<< "$phones")"
name="$(cut -f2 <<< "$phones")"

echo "Building for $name…"
(cd Apps/Phone && xcodegen --quiet)
mkdir -p build
settings=(DEVELOPMENT_TEAM="$TEAM_ID" CODE_SIGN_STYLE=Automatic)
[[ -n "${BUNDLE_ID:-}" ]] && settings+=(PRODUCT_BUNDLE_IDENTIFIER="$BUNDLE_ID")
if ! xcodebuild -project Apps/Phone/SyncSpeakerPhone.xcodeproj -scheme SyncSpeakerPhone -configuration Release \
  -destination "id=$udid" -derivedDataPath build/phone -allowProvisioningUpdates -allowProvisioningDeviceRegistration \
  $settings build > build/phone.log 2>&1; then
  grep "error:" build/phone.log | sort -u >&2 || true
  grep -q "is not available" build/phone.log && echo "Run it again with your own app ID: BUNDLE_ID=com.example.syncspeaker $0" >&2
  fail "The build failed. The full log is build/phone.log"
fi

APP=build/phone/Build/Products/Release-iphoneos/SyncSpeakerPhone.app
xcrun devicectl device install app --device "$udid" "$APP" --quiet
expires="$(security cms -D -i "$APP/embedded.mobileprovision" 2>/dev/null | plutil -extract ExpirationDate raw -)"
expires="$(TZ=UTC date -jf %Y-%m-%dT%H:%M:%SZ "$expires" +%s)"
echo "Installed on $name. It opens until $(date -r "$expires" "+%A %-d %B %Y, %H:%M"). After that, run this again."
