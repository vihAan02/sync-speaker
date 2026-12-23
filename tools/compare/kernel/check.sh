#!/bin/zsh
# check.sh <main checkout> <slim-down checkout>: plays the same 10 sessions of 12 s through both sound kernels and compares every output bit, at three compiler settings.
set -e; O=$(cd $1 && pwd)/Sources/CDSP; N=$(cd $2 && pwd)/Sources/CDSP; cd "$(dirname "$0")"; mkdir -p out
one() { clang -Wall -Wextra ${=2} -I$O/include driver.c $O/cdsp.c -o out/old$1 && out/old$1 > out/old$1.bin; clang -Wall -Wextra -DNEW_API ${=2} -I$N/include driver.c $N/cdsp.c -o out/new$1 && out/new$1 > out/new$1.bin; cmp out/old$1.bin out/new$1.bin && echo "identical with $2: $(stat -f%z out/new$1.bin) bytes" || echo "DIFFERENT with $2"; }
one 1 "-O2 -ffp-contract=off" & one 2 "-O2" & one 3 "-O0" & wait; rm -rf out
