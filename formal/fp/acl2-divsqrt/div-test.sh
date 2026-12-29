#!/bin/bash
# Compare the ACL2 divide and square root specification with TestFloat vectors made from Berkeley SoftFloat.
# Usage: div-test.sh <vector dir> <work dir> [vectors per file]
#
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
vec=$1; out=$2; n=${3:-400}
mkdir -p "$out"
{
  echo '(include-book "div-test")'
  echo '(in-package "RTL")'
  for file in "$vec"/f16_div_* "$vec"/f32_div_* "$vec"/f64_div_* "$vec"/f16_sqrt_* "$vec"/f32_sqrt_* "$vec"/f64_sqrt_*; do
    b=$(basename "$file" .tv)
    len=$(wc -l < "$file"); step=$(( len / n + 1 ))
    echo "(check-ds \"$b\" '("
    awk -F_ -v s=$step 'NR % s == 1 || s == 1 { printf "("; for (i = 1; i <= NF; i++) printf "#x%s ", $i; print ")" }' "$file" | tr -d '\r'
    echo "))"
  done
} > "$out/div-test.lsp"
cd "$here"
"$ACL2" < "$out/div-test.lsp" > "$out/div-test.out"
grep -E '^(OK|BAD) ' "$out/div-test.out" > "$out/div-test.sum"
echo "$(grep -c '^OK' "$out/div-test.sum") files agree, $(grep -c '^BAD' "$out/div-test.sum" || true) disagree"
! grep -q '^BAD' "$out/div-test.sum"
