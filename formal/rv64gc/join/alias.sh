#!/usr/bin/env bash
# alias.sh: an uncached store to the RAM needs a page with a memory type other than PMA.  So the run of the core has stopped (TypeLost)
# when req_alias of ../mmu/lsu_walk.sv leaves something out for the RAM.  One cycle in which the assumptions and the assertions of lsu_walk.sv hold
# usage: alias.sh --steps | alias.sh <lsu_walk.smt2> <output directory>
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -uo pipefail
if [ "${1:-}" = --steps ]; then
  printf '%s\n' "alias: none without a memory type" "alias: there is one with a memory type" "certificate alias: none without a memory type"
  exit
fi
here=$(cd "$(dirname "$0")" && pwd)
design=$1
out=$(realpath -m "$2")
mkdir -p "$out"
failed=0
now='{AliasNow} (= ((_ extract 52 24) {A}) #b00000000000000000000000010000)'      # the RAM of config/rv64gc: 80000000 to 87FFFFFF
pma='(= {dut.dmmu.dmmu.PBMemoryType} #b00)'
ask() { # step, name, answer, text of the cycle
  { cat "$design"
    echo '(declare-const s |lsu_walk_s|)'
    echo '(assert (and (|lsu_walk_a| s) (|lsu_walk_u| s)))'
    echo "(assert $4)" | sed 's/{\([^}]*\)}/(|lsu_walk_n \1| s)/g'
    echo '(check-sat)'; } > "$out/$2.smt2"
  timeout 600 z3 "$out/$2.smt2" > "$out/$2.log" 2>&1
  if [ "$(cat "$out/$2.log")" = "$3" ]; then echo "PASS $1"; else echo "FAIL $1: see $out/$2.log"; failed=1; fi
}
ask "alias: none without a memory type" pma unsat "(and $now $pma)"
ask "alias: there is one with a memory type" pbmt sat "(and $now (not $pma))"
python3 "$here/certificate.py" "alias: none without a memory type" "$out/cert/pma" "${design%.smt2}.il" "no:(and $now $pma)" "some:(and $now (not $pma))" || failed=1
exit $failed
