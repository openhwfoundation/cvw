#!/bin/bash
# check.sh
#
# Purpose: Certify every ACL2 book of the divide and square root proof from scratch, and report PASS or FAIL for each.
# Usage: check.sh      about 20 minutes
#   ACL2  the saved_acl2 image      BUILD  where to work      SRC  the RTL, default src/ of this repository
#   CLEAN=1  delete the certified books that BUILD already has; without it the script stops when there are any
#   JOBS  books at a time, default 3; each may use 12 GB
#   VECTORS  TestFloat vectors; when set, the specification and the model of the RTL are also run on a sample of them
#
# Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
#
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
acl2dir=$here/../acl2
tools=${TOOLS:-$root/../acl2}
ACL2=${ACL2:-$tools/bld/acl2-8.7/saved_acl2}
BUILD=${BUILD:-$tools/check-divsqrt}
SRC=${SRC:-$root/src}
books=$(dirname "$ACL2")/books
mkdir -p "$BUILD"; BUILD=$(cd "$BUILD" && pwd)
export SBCL_HOME=${SBCL_HOME:-$tools/sbcl/lib/sbcl} PATH=$BUILD/bin:$tools/sbcl/bin:$PATH
export SAT_TIMEOUT=${SAT_TIMEOUT:-1800} TMPDIR=$BUILD/tmp ACL2
limit=(systemd-run --user --scope -q --slice=rvformal.slice -p MemoryMax=12G taskset -c 0-15 nice -n 19)
fails=0
report() { printf '%s  %-12s %5ss  %s\n' "$1" "$2" "$3" "$4"; [ "$1" = PASS ] || fails=$((fails + 1)); }

# The books read the RTL as ../../../src and the books of the other operations as ../acl2; keep that shape.
w=$BUILD/formal/fp/acl2-divsqrt; a=$BUILD/formal/fp/acl2
if [ "${CLEAN:-0}" != 1 ] && [ -n "$(find -L "$BUILD/formal" -name '*.cert' -print -quit 2> /dev/null)" ]; then
  echo "check.sh: $BUILD has certified books, and this script would delete them. CLEAN=1 allows that; BUILD=<empty directory> works in another place"
  exit 1
fi
rm -rf "$BUILD/formal" "$BUILD/tmp"; mkdir -p "$w" "$a" "$BUILD/bin" "$BUILD/tmp"
ln -sfn "$(cd "$SRC" && pwd)" "$BUILD/src"; ln -sfn "$root/config" "$BUILD/config"
shared="rvfp spec-test iround-base iround isum order arith karith product sat"
for b in $shared; do cp "$acl2dir/$b.lisp" "$a"; done
cp "$acl2dir/cert.acl2" "$a"; cp "$acl2dir/cert-hw.acl2" "$a/sat.acl2"
cp "$here"/*.lisp "$here/cert.acl2" "$here/fpu_div_top.sv" "$here"/*-test.sh "$w"
# Books over the RTL use the hardware libraries, which carry trust tags; the pure mathematics does not.
for b in $(cd "$here" && ls *.lisp | sed 's/\.lisp$//'); do
  case $b in srt|rvdiv|div-test|final|result) ;; *) cp "$here/cert-hw.acl2" "$w/$b.acl2" ;; esac
done
cp "$acl2dir/cadical-lrat.sh" "$BUILD/bin"
gcc -O2 -o "$BUILD/bin/lrat-trim" "$acl2dir/lrat-trim.c" || exit 1

# No proof may be skipped and nothing may be assumed.
if grep -nE 'skip-proofs|defaxiom|set-ld-skip-proofsp|:lrat-check nil' "$w"/*.lisp "$a"/*.lisp; then report FAIL no-gaps 0 "a book skips a proof"
else report PASS no-gaps 0 "no skipped proofs or axioms"; fi

certify() { # directory and book, in its own memory limit
  local t=$SECONDS
  cd "$1" || exit 1
  "${limit[@]}" timeout "${BOOK_TIMEOUT:-3600}" "$books/build/cert.pl" --acl2 "$ACL2" -j 1 -o "$2.mk" "$2.lisp" > "$2.log" 2>&1
  if [ -f "$2.cert" ]; then echo "PASS $((SECONDS - t))"; else echo "FAIL $((SECONDS - t))"; fi > "$2.res"
}
# Certify books that do not need each other, JOBS at a time, and wait for all of them.
group() { local d=$1 b r s; shift
  for b in "$@"; do while [ "$(jobs -rp | wc -l)" -ge "${JOBS:-3}" ]; do wait -n; done; certify "$d" "$b" & done; wait
  for b in "$@"; do read -r r s < "$d/$b.res"
    if [ "$r" = PASS ]; then report PASS "$b" "$s" "$(sed -n 's/^; Purpose: //p' "$d/$b.lisp")"; else report FAIL "$b" "$s" "see $d/$b.cert.out"; fi; done; }
# No book may be in a group with one that it needs: both would build that one at the same time.
group "$a" rvfp sat
group "$a" iround-base spec-test
group "$a" iround
group "$a" isum order
group "$a" arith
group "$a" karith
group "$a" product
group "$w" srt rvdiv
group "$w" final stage div-test
group "$w" result keeps stage-is rtl-div
group "$w" chain cycle
group "$w" start
group "$w" done
group "$w" post-base
group "$w" finish post-h post-s post-d-div post-d-sqrt
group "$w" run-base
group "$w" steps examples
group "$w" divsqrt rtl-test

if [ -n "${VECTORS:-}" ]; then
  cd "$w" || exit 1
  for s in div-test rtl-test; do t=$SECONDS
    if "${limit[@]}" "$w/$s.sh" "$VECTORS" "$BUILD/vectors" > "$s.log" 2>&1; then report PASS "$s.sh" $((SECONDS - t)) "$(tail -1 "$s.log")"
    else report FAIL "$s.sh" $((SECONDS - t)) "see $w/$s.log"; fi
  done
fi
[ $fails = 0 ] && echo "PASS: all steps" || echo "FAIL: $fails steps"
exit $((fails > 0))
