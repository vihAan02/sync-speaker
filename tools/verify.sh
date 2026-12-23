#!/bin/zsh
# verify.sh <checkout>...: for each, its unit tests, the web type check and build, and an unsigned iPhone build. Works on copies.
S=$(cd "$(dirname "$0")" && pwd)/verify; mkdir -p $S
for tree in $@; do
  tree=$(cd $tree && pwd); n=$(basename $tree); d=$S/$n; rm -rf $d; mkdir -p $d; rsync -a --exclude .build --exclude node_modules --exclude dist --exclude '*.xcodeproj' $tree/ $d/
  ln -s ${NODE_MODULES:-$tree/web/node_modules} $d/web/node_modules
  (cd $d && NO_COLOR=1 scripts/test.sh) > $S/$n-tests.log 2>&1; t=$?
  (cd $d/web && npm run build) > $S/$n-web.log 2>&1; w=$?
  (cd $d/Apps/Phone && xcodegen -q && xcodebuild -project SyncSpeakerPhone.xcodeproj -scheme SyncSpeakerPhone -destination "generic/platform=iOS" -derivedDataPath $S/dd CODE_SIGNING_ALLOWED=NO COMPILER_INDEX_STORE_ENABLE=NO build) > $S/$n-iphone.log 2>&1; p=$?
  echo "$n: tests exit $t ($(grep 'Test run with' $S/$n-tests.log | tail -1 | sed 's/^[^T]*//')), web exit $w, iPhone build exit $p, $(cat $S/$n-*.log | grep 'warning:' | grep -vcE 'appintents|libpng|ld: warning') warnings"
done
