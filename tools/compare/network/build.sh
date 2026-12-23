#!/bin/zsh
# build.sh <main checkout> <slim-down checkout>: both versions with own ports, a stand-in for Music.app and a computed recording instead of the microphone.
set -e -o pipefail; O=$(cd $1 && pwd); N=$(cd $2 && pwd); cd "$(dirname "$0")"; mkdir -p bin
for v in old new; do t=$O; [[ $v = new ]] && t=$N; rm -rf $v bin/ss$v; mkdir $v; cp -R $t/{Sources,Tests,Package.swift,Package.resolved} $v/; [[ -d $t/Apps/Mac/Sources ]] && { mkdir -p $v/Apps/Mac; cp -R $t/Apps/Mac/Sources $v/Apps/Mac/; } || true; done
python3 patch.py
for v in old new; do NO_COLOR=1 swift build --package-path $v --scratch-path .build-$v --product SyncSpeaker > build-$v.log 2>&1 || { grep error build-$v.log | sort -u | head; echo "$v: BUILD FAILED"; exit 1; }; cp .build-$v/debug/SyncSpeaker bin/ss$v; echo "$v: built"; done
