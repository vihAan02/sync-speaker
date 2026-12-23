#!/bin/zsh
# build.sh <checkout> <name>: a silent test build of that branch, in builds/<name>.
#
# It is the branch's own code with patch.py applied to a copy: own ports, Bonjour name and settings; what a speaker would
# play goes to a file instead; the Mac's sound and microphone are never opened. Needs Xcode and web/node_modules.
set -e -o pipefail
tree=$(cd $1 && pwd); cd $(dirname $0); out=builds/$2; rm -rf $out; mkdir -p $out src
# By content, so that switching branches only rebuilds what differs.
rsync -rlp --checksum --delete --exclude .build $tree/{Sources,Tests,Package.swift,Package.resolved} src.next/
python3 patch.py src.next; rsync -rlp --checksum --delete src.next/ src/
if ! NO_COLOR=1 swift build --package-path src --scratch-path .build --product SyncSpeaker > build.log 2>&1; then grep error build.log | sort -u | head -20; echo "$2: BUILD FAILED"; exit 1; fi
cp .build/debug/SyncSpeaker $out/
rsync -rl --delete --exclude node_modules --exclude dist $tree/web/ web/; [[ -e web/node_modules ]] || ln -s ${NODE_MODULES:-$tree/web/node_modules} web/node_modules
(cd web && npx tsc --noEmit && npx vite build --outDir $PWD/../$out/www --emptyOutDir > ../web.log 2>&1); ls $out/www/index.html > /dev/null; echo "$2: built"
