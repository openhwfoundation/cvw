#!/bin/bash
# check.sh
#
# Purpose: Certify every ACL2 book here from scratch, in a build directory, and report PASS or FAIL for each.
# Usage: check.sh [book...]      without arguments, everything (about an hour)
#   ACL2  the saved_acl2 image      BUILD  where to work      SRC  the RTL, default src/ of this repository
#   CLEAN=1  delete the certified books that BUILD already has; without it the script stops when there are any
#   JOBS  books at a time, default 2; each may use 12 GB
#   VECTORS  TestFloat vectors; when set, the specification is also run on a sample of them
#
# Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
#
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
tools=${TOOLS:-$root/../acl2}
ACL2=${ACL2:-$tools/bld/acl2-8.7/saved_acl2}
BUILD=${BUILD:-$tools/check}
SRC=${SRC:-$root/src}
books=$(dirname "$ACL2")/books
export SBCL_HOME=${SBCL_HOME:-$tools/sbcl/lib/sbcl} PATH=$BUILD/bin:$tools/sbcl/bin:$PATH
export SAT_TIMEOUT=${SAT_TIMEOUT:-1800} TMPDIR=$BUILD/tmp
limit=(systemd-run --user --scope -q --slice=rvformal.slice -p MemoryMax=12G taskset -c 0-15 nice -n 19)
fails=0
report() { printf '%s  %-12s %5ss  %s\n' "$1" "$2" "$3" "$4"; [ "$1" = PASS ] || fails=$((fails + 1)); }

maths="rvfp spec-test iround-base iround isum order arith karith product"
base="rtl sat run bitarith cases join"
leaf="examples easy compare convert mul add fma-h fma-s fma-d-a fma-d-b fma-d-c fma-d-d fma-d-e fma-d-f fma-d-g fma-d-h fma-d-i"
# The books read the RTL as ../../../src, so keep that shape in the build directory.
w=$BUILD/formal/fp/acl2
if [ "${CLEAN:-0}" != 1 ] && [ -n "$(find -L "$BUILD/formal" -name '*.cert' -print -quit 2> /dev/null)" ]; then
  echo "check.sh: $BUILD has certified books, and this script would delete them. CLEAN=1 allows that; BUILD=<empty directory> works in another place"
  exit 1
fi
rm -rf "$BUILD/formal" "$BUILD/tmp"; mkdir -p "$w" "$BUILD/bin" "$BUILD/tmp"
ln -sfn "$(cd "$SRC" && pwd)" "$BUILD/src"; ln -sfn "$root/config" "$BUILD/config"
cp "$here"/*.lisp "$here"/*.acl2 "$here"/fpu_top.sv "$here"/spec-test.sh "$w"
# Books over the RTL use the hardware libraries, which carry trust tags; the pure mathematics does not.
for b in $base $leaf fma-d; do cp "$here/cert-hw.acl2" "$w/$b.acl2"; done
cp "$here/cadical-lrat.sh" "$BUILD/bin"
gcc -O2 -o "$BUILD/bin/lrat-trim" "$here/lrat-trim.c" || exit 1

# No proof may be skipped and nothing may be assumed.
if grep -nE 'skip-proofs|defaxiom|set-ld-skip-proofsp|:lrat-check nil' "$w"/*.lisp; then report FAIL no-gaps 0 "a book skips a proof"
else report PASS no-gaps 0 "no skipped proofs or axioms"; fi

cd "$w" || exit 1
certify() { # one book, in its own memory limit
  local t=$SECONDS
  "${limit[@]}" timeout "${BOOK_TIMEOUT:-14400}" "$books/build/cert.pl" --acl2 "$ACL2" -j 1 -o "$1.mk" "$1.lisp" > "$1.log" 2>&1
  if [ -f "$1.cert" ]; then echo "PASS $((SECONDS - t))"; else echo "FAIL $((SECONDS - t))"; fi > "$1.res"
}
show() { local r s; for b in "$@"; do read -r r s < "$b.res"
  if [ "$r" = PASS ]; then report PASS "$b" "$s" "$(sed -n 's/^; Purpose: //p' "$b.lisp")"; else report FAIL "$b" "$s" "see $w/$b.cert.out"; fi; done; }
if [ $# -gt 0 ]; then for b in "$@"; do certify "$b"; show "$b"; done
else
  for b in $maths $base; do certify "$b"; show "$b"; done
  for b in $leaf; do # two at a time
    while [ "$(jobs -rp | wc -l)" -ge "${JOBS:-2}" ]; do wait -n; done
    certify "$b" &
  done
  wait; show $leaf
  certify fma-d; show fma-d
fi
if [ -n "${VECTORS:-}" ]; then
  t=$SECONDS
  if ACL2=$ACL2 "${limit[@]}" "$w/spec-test.sh" "$VECTORS" "$BUILD/vectors" > spec-test.log 2>&1; then report PASS vectors $((SECONDS - t)) "$(tail -1 spec-test.log)"
  else report FAIL vectors $((SECONDS - t)) "see $w/spec-test.log"; fi
fi
[ $fails = 0 ] && echo "PASS: all steps" || echo "FAIL: $fails steps"
exit $((fails > 0))
