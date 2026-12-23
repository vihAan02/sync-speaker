#!/bin/zsh
# release.sh <checkout>: scripts/release.sh against stand-ins for the Developer ID certificate and Apple's notary service; the build is real
T=$(cd $1 && pwd) || exit 1; cd $(dirname $0); export FAKE=$PWD PATH=$PWD/stand-ins:$PATH; rm -rf r; mkdir r; cp -R $T/{Sources,Tests,Package.swift,Package.resolved,scripts,Apps} r/; rsync -a --exclude node_modules --exclude dist $T/web r/
t() { echo "== $1"; rm -f calls; shift; (cd r && env "$@" scripts/release.sh > ../release.log 2>&1); local code=$?; grep -vE "^\[|^Building|^Build |added|vite|dist/|modules|^$|npm|funding|computing|remote-control" release.log | tail -8; echo "exit $code"; ls r/build/*.zip(N) /dev/null | grep zip; }
t "no Developer ID certificate" A=1; t "credentials not stored" FAKE_DEVID=1 FAKE_NOCRED=1
t "accepted" FAKE_DEVID=1; sed -E 's/codesign .*--sign ([^ ]+) .*(--options runtime.*) build.*/codesign --sign \1 \2/' calls | uniq; echo "runs on: $(lipo -archs r/build/SyncSpeaker.app/Contents/MacOS/SyncSpeaker)"; rm -rf un; mkdir un; ditto -x -k r/build/*.zip un; echo "ticket inside the zip: $([[ -f un/SyncSpeaker.app/Contents/CodeResources ]] && echo yes || echo no)"
t "refused by Apple" FAKE_DEVID=1 FAKE_STATUS=Invalid; echo "zip left behind: $(ls r/build/*.zip(N) /dev/null | grep -c zip)"; echo "times stapled: $(grep -c stapler calls)"
