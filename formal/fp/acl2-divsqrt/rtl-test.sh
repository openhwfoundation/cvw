#!/bin/bash
# Run the ACL2 model of the RTL, from an idle divider, on TestFloat vectors made from Berkeley SoftFloat.  Testing only.
# Usage: rtl-test.sh <vector dir> <work dir> [vectors per file]
#
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
vec=$1; out=$2; n=${3:-100}
mkdir -p "$out"
{
  echo '(include-book "rtl-test")'
  echo '(in-package "SV")'
  for file in "$vec"/f16_div_* "$vec"/f32_div_* "$vec"/f64_div_* "$vec"/f16_sqrt_* "$vec"/f32_sqrt_* "$vec"/f64_sqrt_*; do
    b=$(basename "$file" .tv)
    len=$(wc -l < "$file"); step=$(( len / n + 1 ))
    echo "(check-rtl \"$b\" '("
    awk -F_ -v s=$step 'NR % s == 1 || s == 1 { printf "("; for (i = 1; i <= NF; i++) printf "#x%s ", $i; print ")" }' "$file" | tr -d '\r'
    echo "))"
  done
} > "$out/rtl-test.lsp"
cd "$here"
"$ACL2" < "$out/rtl-test.lsp" > "$out/rtl-test.out"
grep -E '^(OK|BAD) ' "$out/rtl-test.out" > "$out/rtl-test.sum"
echo "$(grep -c '^OK' "$out/rtl-test.sum") files agree, $(grep -c '^BAD' "$out/rtl-test.sum" || true) disagree"
! grep -q '^BAD' "$out/rtl-test.sum"
