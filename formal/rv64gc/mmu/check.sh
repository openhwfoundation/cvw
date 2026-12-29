#!/usr/bin/env bash
# check.sh: check every part of the rv64gc MMU proof from source, and print what it assumes
# usage: check.sh --steps | check.sh <sail-riscv checkout> <output directory> <jobs>
# CACHE is the directory of the cache proof (version 4 of its contract or later), ../cache if not set.  Follows the contract in formal/README.md.  MUTANTS=1 also runs mutants.sh.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -uo pipefail
cd "$(dirname "$0")" || exit 1
. ./lib.sh
. ./sail.sh
functions="wally_pmp wally_pmpcsr wally_pma wally_translate"
top_of() { case $1 in wally_pmp) echo pmp_equiv ;; wally_pmpcsr) echo pmpcsr_equiv ;; wally_pma) echo pma_equiv ;; wally_translate) echo walk_equiv ;; esac; }

if [ "${1:-}" = --steps ]; then
  for t in off core dtlb itlb dtlb_on itlb_on pmp_any hptw lsu ifu dropped bus hit join; do printf "$t %s\n" build "first cycles (bitwuzla)" "induction (bitwuzla)" covers; done
  printf '%s\n' "moves build" "moves covers" "dtlb fails when the paging mode changes" \
    "bpred: every output of the model but BPRedirectD is free in every cycle" "bpred: BPRedirectD is 0 in the RTL"
  printf 'order: %s\n' "the IFU before the walker" "the arbiter before the flushes" "the dtlb before its write" "the itlb before its write" "the dtlb_on before its write" "the itlb_on before its write" \
    "the kind of access of the LSU before the PMP's answer" "the kind of access of the IFU before the PMP's answer" "the I\$'s rules before its data" "the D\$'s rules before its data" \
    "without that data the walker's read fails" "WalkMoves comes only from SINVAL.VMA with rs2"
  for t in dropped bus dtlb itlb dtlb_on itlb_on lsu_kind ifu_kind ifu lsu moves; do printf "certificate order_$t.%s\n" base step; done
  printf '%s\n' "sail project" "sail enabled" "sail enabled covers" "certificate sail enabled"
  for f in $functions; do
    t=$(top_of $f)
    printf '%s\n' "sail export $f" "$t build" "$t covers" "$t first cycles (bitwuzla)" "$t induction (bitwuzla)"
  done
  for t in off core dtlb itlb dtlb_on itlb_on pmp_any hptw lsu ifu dropped bus hit join pmp_equiv pmpcsr_equiv pma_equiv walk_equiv; do printf "certificate $t.%s\n" base step; done
  exit
fi
[ $# = 3 ] || { echo "usage: check.sh --steps | check.sh <sail-riscv checkout> <output directory> <jobs>"; exit 1; }
for tool in yosys yosys-smtbmc bitwuzla cadical cake_lpr python3 sail; do
  command -v $tool > /dev/null || { echo "check.sh: $tool is not on PATH"; exit 1; }
done
model=$(realpath "$1")/model
out=$(realpath -m "$2")
jobs=$3
mkdir -p "$out"
rm -rf "$out"/{off,core,dtlb,itlb,dtlb_on,itlb_on,pmp_any,bpred,hptw,lsu,ifu,dropped,moves,bus,hit,join,mode,order,project,enabled,wally_*,failed}         # so that no step can use an old result

running=0
job() { # each job is a subshell, so it leaves a file when a step fails
  if [ $running -ge "$jobs" ]; then wait -n; running=$((running - 1)); fi
  { "$@"; [ $failed = 0 ] || touch "$out/failed"; } &
  running=$((running + 1))
}
prove() { # name, top, cycles of the base case, cycles of the covers
  build $1 $2; [ $failed = 0 ] || return
  induct $1 $2 bitwuzla $3; covers $1 $2 $4; certificate $1 $2
}
dropped() { DEFS=-DDROPPED prove dropped ifu_walk 5 27; }        # a trap that waits for ExternalStall goes away
# the RTL bug WalkMoves can happen; order.sh proves where it comes from
moves() {
  DEFS=-DMOVES build moves ifu_walk; [ $failed = 0 ] || return
  smt bitwuzla "$out/moves/ifu_walk.theorem.smt2" "$out/moves/cover" -c -t 27; report $? "moves covers" "$out/moves/cover"
}
tlb() { DEFS="-DSIDE=$2 -DSAMEMODE" prove $1 tlb_refine 4 8; }
# the models that stand for RTL in other proofs, beside that RTL
tlb_on() { DEFS="-DSIDE=$2 -DSAMEMODE -DONMODEL" prove $1 tlb_refine 4 8; }
bpred() { ./bpred_any.sh "$out/bpred" ${SRC:+"$SRC"} || failed=1; }
# The RTL bug ModeMix of ../RTL_PROBLEMS.md: this step fails once the RTL is right.  Then -DSAMEMODE and this step can go.
mode() {
  mkdir -p "$out/mode"
  DEFS="-DSIDE=0" ./build.sh tlb_refine "$out/mode" > "$out/mode/build.txt" 2>&1
  smt bitwuzla "$out/mode/tlb_refine.theorem.smt2" "$out/mode/bmc" -t 4
  grep -aq 'Assert failed in tlb_refine: thm_has' "$out/mode/bmc"; report $? "dtlb fails when the paging mode changes" "$out/mode/bmc"
}
against_sail() { # function
  local t; t=$(top_of $1)
  sail_export $1 || { failed=1; return; }
  compare $1; [ $failed = 0 ] || return
  local out=$out/$1
  covers $t $t 6
  induct $t $t bitwuzla 3
  certificate $t $t
}
echo "== Translation off, and PMP in machine mode without locked entries"
job prove off off_equiv 2 2
echo "== The rules that the core keeps"
job prove core core_ctl 5 12
echo "== TLBs and the page-table walker"
job tlb dtlb 0
job tlb itlb 1
job mode
echo "== Models beside the RTL"
job tlb_on dtlb_on 0
job tlb_on itlb_on 1
job prove pmp_any pmp_any_refine 2 4
job bpred
echo "== The walks"
job prove hptw hptw_refine 4 20
job prove lsu lsu_walk 5 17
job prove ifu ifu_walk 5 27
job prove bus bus_time 3 5
job dropped
job moves
job prove hit hit_equiv 1 1
job prove join join_equiv 3 4
echo "== Comparison with Sail"
sail_project
if [ $failed = 0 ]; then
  job ./enabled.sh "$1" "$out/enabled"
  for f in $functions; do job against_sail $f; done
fi
wait
echo "== No circle between the proofs within one cycle"
[ -e "$out/failed" ] || ./order.sh "$out" || touch "$out/failed"
if [ "${MUTANTS:-0}" = 1 ]; then ./mutants.sh "$1" "$out" "$jobs" || touch "$out/failed"; fi

echo "== Assumptions in the proof files"
grep -nE '\bassume\b' *.sv | grep -vE '^[^:]*:[0-9]*: *//' | sed 's/^/ASSUME /'
echo "== Everything else that is trusted is listed in README.md"
if [ $failed = 1 ] || [ -e "$out/failed" ]; then echo "SOME STEPS FAILED"; exit 1; fi
echo "ALL STEPS PASSED"
