#!/usr/bin/env bash
# check.sh: run every proof of this directory from source
# usage: check.sh --steps                                                     print the names of the steps
#        check.sh <sail-riscv 0.17.1 checkout> <output directory> <jobs>      jobs = 1 to 3 parallel solver processes, each below 5 GB
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
if [ "${1:-}" = --steps ]; then cat "$here/steps.txt"; exit 0; fi
sail=$(realpath "$1")
mkdir -p "$2"
out=$(realpath "$2")
jobs=${3:-1}
cd "$here" || exit 1
grep -nE '^[^/]*\bassume\b' ./*.sv | sed -E 's/^\.\///; s/: +/:/; s/^/ASSUME /'
printf '%s\n' "KINDS=0 ./pipe.sh $out/pipe" "KINDS=1 ./pipe.sh $out/pipe" "KINDS=2 ./pipe.sh $out/pipe" "KINDS=3 ./pipe.sh $out/pipe" "KINDS=4 ./pipe.sh $out/pipe" \
  "./model.sh $out/model" "./regs.sh $out/regs" "./commit.sh $out/commit" "./coverage.sh $out/coverage" "./single.sh $sail $out/single" |
  xargs -d '\n' -P "$jobs" -I{} bash -c '{}' | tee "$out/results.txt"
# every step must have given a result
missing=0
while read -r step; do
  grep -qxE "(PASS|CHECKED) $(sed 's/[][().*+?^$|\\]/\\&/g' <<< "$step")" "$out/results.txt" || { echo "FAIL $step: no PASS or CHECKED line"; missing=1; }
done < "$here/steps.txt"
exit $missing
