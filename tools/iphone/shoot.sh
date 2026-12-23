#!/bin/zsh
# shoot.sh <checkout> <out> [main|two|many|map]: renders the iPhone app's screens in the booted simulator, in states set by hand, and saves pictures.
# The harness replaces the app's start screen; the camera view is a gradient, since the simulator has no camera. Its app ID is its own, so an installed SyncSpeaker stays as it is.
set -e; tree=$(cd $1 && pwd); mkdir -p $2; out=$(cd $2 && pwd); set=${3:-map}; cd "$(dirname "$0")"; B=dev.syncspeaker.harness; U=${SIMULATOR:-booted}
rm -rf next; mkdir next; cp -R $tree/{Apps,Sources,Tests,Package.swift,Package.resolved} next/; mkdir -p next/web; cp -R $tree/web/public next/web/ 2>/dev/null || true; A=next/Apps/Phone/Sources; rm -f next/Apps/Phone/Sources/Info.plist
# The app without its @main and without the web view.
sed '/^@main/d' $A/SyncSpeakerPhoneApp.swift | python3 -c "import sys;s=sys.stdin.read();a=s.index('struct SyncSpeakerPhoneApp');b=s.index('// MARK: Remote');print(s[:a]+s[b:])" > $A/Remote.swift; rm $A/SyncSpeakerPhoneApp.swift
sed -i '' -E 's/private\(set\) //; s/^( *)(fileprivate|private) (nonisolated )?(struct|static func|func|extension|var speakerAnchors)/\1\3\4/; s/private var speakerAnchors/var speakerAnchors/; s/nonisolated static let (isSupported|supportsMesh) = .*/nonisolated(unsafe) static var \1 = true/; s/ARRoomView\(session: tracker.session, overlay: overlay, onTap: handleTap\)/LinearGradient(colors: [.gray, .teal], startPoint: .top, endPoint: .bottom)/' $A/*.swift
case $set in
  main|two) cp HarnessTwoMacs.swift $A/Harness.swift;;
  many) python3 - Harness.swift $A/Harness.swift <<'PY'
import re,sys
s=open(sys.argv[1]).read() # without map mode, which these branches don't have yet
a=s.index("        func mapped("); b=s.index("        do { let p = PhoneSpeaker()"); e=s.index("\n",b)
s=s[:a]+s[e+1:]; s=re.sub(r'in maps \+ \(ProcessInfo.*? \? cases : \[\]\)','in cases',s); s=re.sub(r'in maps \+ \(.*?\) \{','in cases {',s,count=1)
open(sys.argv[2],'w').write(s)
PY
  ;;
  map) cp Harness.swift $A/Harness.swift; grep -q mapMode $A/PhoneSpeaker.swift || sed -i '' '/PhoneSpeaker().*mapMode/d' $A/Harness.swift;; # the phone itself shows a code from map-mode-everywhere on
esac
[[ $set = main ]] && sed -i '' 's/^        SWIFT_VERSION: "5.0"/        SWIFT_VERSION: "5.0"\
        SWIFT_ACTIVE_COMPILATION_CONDITIONS: OLD/' next/Apps/Phone/project.yml
sed -i '' "s/dev.syncspeaker.phone/$B/" next/Apps/Phone/project.yml; rm -rf hx; mv next hx
(cd hx/Apps/Phone && xcodegen -q && xcodebuild -project SyncSpeakerPhone.xcodeproj -scheme SyncSpeakerPhone -destination "generic/platform=iOS Simulator" -derivedDataPath ../../../dd ONLY_ACTIVE_ARCH=YES ARCHS=arm64 CODE_SIGNING_ALLOWED=NO COMPILER_INDEX_STORE_ENABLE=NO build) > build.log 2>&1 || { grep error: build.log | sort -u | sed 's|.*/Apps/Phone/||' | head; echo "BUILD FAILED"; exit 1; }
xcrun simctl install $U dd/Build/Products/Debug-iphonesimulator/SyncSpeakerPhone.app; D=$(xcrun simctl get_app_container $U $B data)/Documents; rm -rf $D/*(N)
xcrun simctl launch --terminate-running-process $U $B > /dev/null; for i in {1..200}; do [[ -f $D/done ]] && break; sleep 0.25; done; [[ -f $D/done ]] || { echo "the harness didn't finish"; exit 1; }
cp $D/*.png $D/log.txt $out/; xcrun simctl terminate $U $B; echo "$(ls $out/*.png | wc -l | tr -d ' ') pictures"
