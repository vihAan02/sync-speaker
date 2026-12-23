#!/bin/zsh
# signing.sh <checkout>: does macOS see two different builds as the same app? Needs a certificate from Apple in the keychain. Names and team are hidden in the output.
T=$(cd $1 && pwd) || exit 1; cd $(dirname $0); rm -rf a; mkdir a; cp -R $T/{Sources,Tests,Package.swift,Package.resolved,scripts,Apps} a/; rsync -a --exclude dist $T/web a/; H='s/Apple Development: [^"]*/Apple Development: …/; s/\[subject\.CN\] = "[^"]*"/[subject.CN] = "Apple Development: …"/'; lim() { perl -e 'alarm shift; exec @ARGV' "$@"; }
req() { codesign -d -r- "$1" 2>/dev/null | sed -n 's/^# designated => //p; s/^designated => //p'; }
one() { # label, SIGN_ID or empty
  echo "== $1"; for n in 1 2; do printf 'let buildMark = "%s"\n' "$n" > a/Sources/SyncSpeaker/App/BuildMark.swift; (cd a && env ${2:+SIGN_ID=$2} zsh -c 'exec scripts/build-app.sh' > ../build-$1-$n.log 2>&1) || { echo "build $n FAILED"; tail -5 build-$1-$n.log; return 1; }; tail -1 build-$1-$n.log | sed -E "$H"; rm -rf $1-$n.app; cp -R a/build/SyncSpeaker.app $1-$n.app; done
  echo "different programs: $([[ $(shasum < $1-1.app/Contents/MacOS/SyncSpeaker) != $(shasum < $1-2.app/Contents/MacOS/SyncSpeaker) ]] && echo yes || echo NO)"
  echo "requirement of build 1: $(req $1-1.app | sed -E "$H")"; if codesign --verify -R="$(req $1-1.app)" $1-2.app 2>/dev/null; then echo "build 2 meets it: yes, macOS keeps the permissions"; else echo "build 2 meets it: no, macOS asks again"; fi; codesign -dv $1-2.app 2>&1 | grep -oE "flags=[^ ]+"; }
one certificate ""; one adhoc -
echo "== the signed app starts (stops at the unknown input, before anything opens)"; lim 10 certificate-2.app/Contents/MacOS/SyncSpeaker --role leader --source nope; echo "exit $?"
codesign -d --entitlements - certificate-2.app 2>/dev/null | grep Key; ls certificate-2.app/Contents/Resources
