#!/bin/zsh
# speaker.sh <checkout>: the iPhone app as a silent test build for the simulator, which starts playing by itself; then ../phone.mjs checks it next to a Mac.
set -e; tree=$(cd $1 && pwd); cd "$(dirname "$0")"; rm -rf spk; mkdir spk; cp -R $tree/{Apps,Sources} spk/; mkdir -p spk/web; cp -R $tree/web/public spk/web/ 2>/dev/null || true; rm -f spk/Apps/Phone/Sources/Info.plist; cd spk; python3 - <<'PY'
import re
P=open('../../patch.py').read(); ENV='ProcessInfo.processInfo.environment'
def sub(p,pairs):
    s=open(p).read()
    for a,b in pairs:
        assert re.search(a,s),(p,a); s=re.sub(a,b,s)
    open(p,'w').write(s)
R='Sources/SyncSpeaker/'
sub(R+'Protocol/Constants.swift',[(r'= "_syncspeaker\._tcp"', f'= {ENV}["SS_TYPE"]!'),(r'= 47810', f'= UInt16({ENV}["SS_PORT"]!)! + 1'),(r'= 47811', f'= UInt16({ENV}["SS_PORT"]!)! + 2'),(r'= 8080', f'= UInt16({ENV}["SS_PORT"]!)!')])
sub(R+'Audio/PlayoutEngine.swift',[(r'(        ss_playout_render\(playout, hostNs, scratch, Int32\(frames\), sampleRate\)\n)', r'\1        Dump.write(playout, hostNs, scratch, frames)\n        memset(scratch, 0, frames * 8)\n')])
d=P[P.index("import CoreAudio\nimport Foundation\n/// Test build only: writes"):]; d=d[:d.index("    /// A pretend TV")]+"}\n"
open('Apps/Phone/Sources/Dump.swift','w').write(d)
sub('Apps/Phone/Sources/SyncSpeakerPhoneApp.swift',[(r'connection\.startBrowsing\(\)','connection.connect(to: DiscoveredLeader(name: "Living Room Mac", host: "127.0.0.1", httpPort: Int(SyncConstants.httpPort)))\n                speaker.start(leaderHost: "127.0.0.1")'),(r'TabView \{','TabView(selection: .constant(1)) {'),(r'\.tabItem \{ Label\("Room"(.*)\n',r'.tabItem { Label("Room"\1.tag(0)\n'),(r'\.tabItem \{ Label\("Speaker"(.*)\n',r'.tabItem { Label("Speaker"\1.tag(1)\n')])
sub('Apps/Phone/project.yml',[(r'dev\.syncspeaker\.phone','dev.syncspeaker.harness.spk')])
PY
(cd Apps/Phone && xcodegen -q && xcodebuild -project SyncSpeakerPhone.xcodeproj -scheme SyncSpeakerPhone -destination "generic/platform=iOS Simulator" -derivedDataPath ../../../dd-spk ONLY_ACTIVE_ARCH=YES ARCHS=arm64 CODE_SIGNING_ALLOWED=NO COMPILER_INDEX_STORE_ENABLE=NO build) > ../speaker.log 2>&1 || { grep error: ../speaker.log | sort -u | head; echo "BUILD FAILED"; exit 1; }; echo "iPhone speaker app built"
