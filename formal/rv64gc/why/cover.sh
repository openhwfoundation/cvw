#!/usr/bin/env bash
# cover.sh: each exclusion happens in a run from reset, so that the claims about them are not empty
# usage: cover.sh <directory> <time limit in s>      JOBS=<n> searches at a time
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
out=$1
mkdir -p "$out"
# name:build:guide:covers:depth.  In a good program: a change from Sv39 to Sv48 with the fence, walks of five levels for a fetch and a load,
# WFI in supervisor mode with TW = 0, and SINVAL.VMA x0, x0
groups=${GROUPS_:-"withdrawn:scope:80:cov_withdrawn:40 spilllost:scope:81:cov_spilllost:60 lostfault:scope:82:cov_lostfault:80 walkmoves:scope:83:cov_walkmoves:90 modemix:scope:84:cov_modemix:90
  wfilimit:scope:85:cov_wfilimit:110 typeres:scope:86:cov_typeres:80 typewrong:scope:87:cov_typewrong:110 type:scope:88:cov_type:80 spillbits:scope:89:cov_spillbits:50
  goodmodes:program:91:cov_goodmodes:110 goodwalk:program:62:cov_both,cov_goeson:140 goodwfi:program:94:cov_goodwfi:90 goodsinval:program:95:cov_goodsinval:90"}
run() { # name, build, guide, covers to keep, depth, time limit
  # the time limit of WFI is 8 cycles in place of 65536 in guide 85 only
  WFI_BIT=$([ "$3" = 85 ] && echo 3) DEFS="-D PMP_REAL -D GUIDE=$3" "$here/build.sh" "$2" "$out/$1" > "$out/$1.txt" 2>&1 || { echo "FAIL covers $1: does not build, see $out/$1.txt"; return 1; }
  yosys -q -p "read_rtlil $out/$1/refine.il
    chformal -assert -remove
    select -set keep n:${4//,/ n:}
    delete t:\$cover @keep %d
    opt_clean -purge
    dffunmap
    write_smt2 -wires $out/$1.smt2" || { echo "FAIL covers $1: does not build"; return 1; }
  timeout "$6" yosys-smtbmc -s bitwuzla --presat -c -t "$5" "$out/$1.smt2" > "$out/$1.log" 2>&1
  local code=$? n
  n=$(grep -c 'Reached cover' "$out/$1.log")
  if [ $code = 0 ]; then echo "PASS covers $1: reached in step $(grep -oE 'in step [0-9]+' "$out/$1.log" | grep -oE '[0-9]+' | tail -1)"; else echo "FAIL covers $1: $n reached, exit code $code, see $out/$1.log"; return 1; fi
}
status=0
for g in $groups; do
  while [ "$(jobs -rp | wc -l)" -ge "${JOBS:-3}" ]; do wait -n || status=1; done
  IFS=: read -r name kind guide sel depth <<< "$g"
  run "$name" "$kind" "$guide" "$sel" "$depth" "$2" &
done
while [ "$(jobs -rp | wc -l)" -gt 0 ]; do wait -n || status=1; done
exit $status
