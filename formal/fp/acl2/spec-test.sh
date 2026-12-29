#!/bin/bash
# Compare the ACL2 specification with TestFloat vectors made from Berkeley SoftFloat.
# Usage: spec-test.sh <vector dir> <work dir> [vectors per file]
#
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
vec=$1; out=$2; n=${3:-400}
mkdir -p "$out"
{
  echo '(include-book "rvfp")'
  echo '(include-book "spec-test")'
  echo '(in-package "RTL")'
  for file in "$vec"/f16_* "$vec"/f32_* "$vec"/f64_* "$vec"/i32_* "$vec"/i64_* "$vec"/ui32_* "$vec"/ui64_*; do
    b=$(basename "$file" .tv)
    case $b in *f128*|*_div_*|*_sqrt_*) continue;; esac
    len=$(wc -l < "$file"); step=$(( len / n + 1 ))
    echo "(check-vectors \"$b\" '("
    awk -F_ -v s=$step 'NR % s == 1 || s == 1 { printf "("; for (i = 1; i <= NF; i++) printf "#x%s ", $i; print ")" }' "$file" | tr -d '\r'
    echo "))"
  done
} > "$out/spec-test.lsp"
cd "$here"
"$ACL2" < "$out/spec-test.lsp" > "$out/spec-test.out"
grep -E '^(OK|BAD) ' "$out/spec-test.out" > "$out/spec-test.sum"
echo "$(grep -c '^OK' "$out/spec-test.sum") files agree, $(grep -c '^BAD' "$out/spec-test.sum" || true) disagree"
! grep -q '^BAD' "$out/spec-test.sum"
