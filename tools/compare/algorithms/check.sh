#!/bin/zsh
# check.sh <main checkout> <slim-down checkout>: planner, clock, timestamps, chirps, calibration and every message, run from the same random seed; prints exact bits.
set -e; O=$(cd $1 && pwd)/Sources; N=$(cd $2 && pwd)/Sources; cd "$(dirname "$0")"; rm -rf out; mkdir -p out/old out/mod
echo "module CDSP { header \"$N/CDSP/include/cdsp.h\" export * }" > out/mod/module.modulemap
for f in $O/{Calibration,ClockSync,SpatialPlanner,SyncProtocol}/*.swift $O/Playout/StreamTimestamper.swift; do grep -vE '^import (SyncProtocol|ClockSync|Calibration|SpatialPlanner|Playout)' $f > out/old/$(basename $(dirname $f))-$(basename $f); done
clang -c -O2 -I$N/CDSP/include $N/CDSP/cdsp.c -o out/cdsp.o
(swiftc -O -DOLD main.swift out/old/*.swift -o out/run-old 2> out/old.log && out/run-old > out/old.txt) & 
(swiftc -O main.swift $N/SyncSpeaker/Protocol/*.swift $N/SyncSpeaker/Network/{ClockEstimator,WireFormat}.swift $N/SyncSpeaker/Audio/{Calibration,StreamTimestamper,PlayoutEngine,CoreAudioHelpers,MicRecorder,AudioOutput}.swift $N/SyncSpeaker/Spatial/RenderPlanner.swift out/cdsp.o -I out/mod -o out/run-new 2> out/new.log && out/run-new > out/new.txt) & wait
[[ -s out/old.txt && -s out/new.txt ]] || { grep error: out/*.log | head; exit 1; }
echo "$(wc -l < out/old.txt | tr -d ' ') lines from main, $(wc -l < out/new.txt | tr -d ' ') from the branch, $(diff out/old.txt out/new.txt | grep -c '^[<>]' || true) different"
