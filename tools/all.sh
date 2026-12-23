#!/bin/zsh
# all.sh <branch number> <test>...: runs tests one after another against builds/<number>.
# Results go to results/<number>-<test>.txt, pictures to out/<number>. Every test runs once; a failure is shown and makes this fail too.
cd "$(dirname "$0")"; b=$1; shift; mkdir -p results; failed=0
for t in $@; do
  r=results/$b-$t.txt; BUILD=$b OUT=$PWD/out/$b perl -e 'alarm 150; exec @ARGV' node $t.mjs > $r 2>&1; code=$?
  echo "$b $t: $(grep -c '^ok' $r) ok, $(grep -c '^FAIL' $r) failed, exit $code (load $(sysctl -n vm.loadavg | cut -d' ' -f2))"
  if (( code )) || grep -q "^FAIL" $r; then failed=1; grep "^FAIL\|Error" $r; fi
done
exit $failed
