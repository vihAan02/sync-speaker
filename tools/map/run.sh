#!/bin/zsh
# run.sh <checkout> <pictures of mapall.mjs>: what an iPhone camera would see of the codes as the app really draws them, read and located by the app's own code.
#   measure  every distance and angle, with blur, noise and dim light (Macs, which tell how large their code is)
#   walk     walking past a Mac, a TV, a tablet and two phones; the last four don't tell how large their code is
#   windows  the full-screen windows, on this Mac's display but behind the desktop picture
#   tracker  the iPhone app's RoomTracker and LeaderConnection as a Mac Catalyst program; run it through ../tracker.mjs
P=(); R=$(cd $1 && pwd); C=$R/Sources/SyncSpeaker; pages=${2:+$(cd $2 && pwd)}; cd "$(dirname "$0")"; rm -rf w v windows/run; mkdir -p pages; [[ -n $pages ]] && cp $pages/{phone,tablet,tv}.png pages/
if [[ -f $C/App/MapScreen.swift ]]; then M=$C/App/MapScreen.swift; else M=$C/App/MapScreens.swift; P=($C/Protocol/*.swift); fi
if [[ $M = */MapScreen.swift ]]; then # Macs only
  swiftc -O measure/main.swift $M $C/Spatial/MapMarker.swift -o measure/run && measure/run
  cp pictures-one.swift main.swift; swiftc main.swift $M $C/Spatial/MapMarker.swift -o pictures && ./pictures; rm main.swift
  mkdir -p w; cp windows/one.swift w/main.swift
else
  swiftc -O walk/*.swift $M $C/Spatial/MapMarker.swift $P -o walk/run && walk/run
  mkdir -p v; cp pictures.swift v/main.swift; swiftc v/main.swift walk/shim.swift $M $C/Spatial/MapMarker.swift $P -o pictures && ./pictures; rm -r v
  mkdir -p w; cp windows/{main,shim}.swift w/
  T=tracker/src; rm -rf $T; mkdir -p $T; cp tracker/main.swift $T; for f in RoomTracker LeaderConnection; do sed -E 's/^( *)(@ObservationIgnored )?private (var speakerAnchors|var task|func readMarkers|func update)/\1\2\3/; s/nonisolated static let (isSupported|supportsMesh) = .*/nonisolated(unsafe) static var \1 = true/' $R/Apps/Phone/Sources/$f.swift > $T/$f.swift; done
  K=$(xcrun --show-sdk-path); swiftc -O -swift-version 5 -target arm64-apple-ios18.0-macabi -sdk $K -Fsystem $K/System/iOSSupport/System/Library/Frameworks -I $K/System/iOSSupport/usr/lib/swift -L $K/System/iOSSupport/usr/lib/swift $T/*.swift $P $C/Spatial/MapMarker.swift -o tracker/run
fi 2>&1 | grep -v "warning\|^ *|\|^ *[0-9]* |\|^$"
# The app's window code, but behind the desktop picture and without taking the keyboard or the mouse pointer.
sed 's/private var windows/var windows/; s/private var window:/var window:/; s/window.level = .screenSaver/window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) - 1)/; s/NSApp.activate()//; s/NSCursor.setHiddenUntilMouseMoves(true)//' $M > w/Screens.swift
[[ $(grep -c desktopWindow w/Screens.swift) = 1 && $(grep -c screenSaver w/Screens.swift) = 0 ]] || { echo "the window's level has moved: not opening it on the screen"; exit 1; }
swiftc w/*.swift $C/Spatial/MapMarker.swift $P -o windows/run 2>&1 | grep error: ; windows/run; rm -r w
