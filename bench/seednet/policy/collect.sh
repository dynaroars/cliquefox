#!/bin/bash
# 32 independent shards. Reserve the last four for evaluation.
set -euo pipefail
g++ -std=c++23 -march=native -O3 -pthread collect.cpp -o collect
mkdir samples
seq 0 31 | xargs -P 6 -n 1 bash -ec '
  ./collect "$(($1 * 128))" 128 > "samples/$1.tmp" 2> "samples/$1.log"
  mv "samples/$1.tmp" "samples/$1.bin"
' _
wc -c samples/*.bin
