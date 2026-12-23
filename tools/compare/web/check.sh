#!/bin/zsh
# check.sh <main web/dist> <slim-down web/dist>: the web remote in 5 states, light and dark, 10 sizes, clicked through; compares every pixel, what it sends and its accessibility tree.
set -e; A=$(cd $1 && pwd); B=$(cd $2 && pwd); cd "$(dirname "$0")"; rm -rf old new; mkdir old new
for v in old new; do d=$A; [[ $v = new ]] && d=$B; for p in 0a 0b 1a 1b 2a 2b 3a s; do node shoot.mjs $d $v $p > $v.$p.log 2>&1 & done; wait; done; cat *.log; rm *.log
node compare.mjs old new
