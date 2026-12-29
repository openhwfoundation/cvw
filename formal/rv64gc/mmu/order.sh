#!/usr/bin/env bash
# order.sh: show that the proofs do not lean on each other in a circle within one cycle
# usage: order.sh <output directory of check.sh>      uses the designs that check.sh built
# lsu_walk.sv assumes what ifu_walk.sv proves and the reverse, and tlb_refine.sv and hptw_refine.sv are in the same position.  The order in cycle t is:
#   1. The answers of the TLBs, from the rules for writes (T1, T2) up to cycle t-1.  T3 and T4 are about registers of the core and the walker
#   2. What lsu_walk.sv assumes of the IFU, from the promises of the walker and the LSU up to cycle t-1
#      The same for the rules of the arbiter in bus_time.sv
#   3. The rules of the cache contract in lsu_walk.sv, for any data from the cache in cycle t.  Then the rest of lsu_walk.sv
#   4. hptw_refine.sv, then T1 and T2, and the rest of ifu_walk.sv, again with the rules for the cache first
# core_ctl.sv proves the rules of the core for any behaviour of the MMU, so they come before all of these.
# Everything else in a proof is known for cycle t-1, so it is delayed by a cycle and assumed.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -uo pipefail
out=$(realpath "$1")
. "$(dirname "$0")/lib.sh"

early() { # step, name, top, assumptions known only for the last cycle, theorems that must hold now, change to the design, name of this step's files if not order_<name>
  local n=${7:-order_$2}
  local d=$out/order/$n; mkdir -p "$d"
  cat > "$d/$n.ys" <<YS
read_rtlil $out/$2/$3.il
${6:-}
${4:+select -assert-min 1 $4}
select -assert-min 1 $5
select -set now $5
select -set rest t:\$assert @now %d
${4:+chformal -assume -delay 1 $4}
chformal -assert -delay 1 @rest
chformal -assert2assume @rest
opt_clean
select -assert-min 1 t:\$assert
write_rtlil $d/$n.il
dffunmap
write_smt2 -wires $d/$n.smt2
YS
  yosys -q "$d/$n.ys" > "$d/$n.build.txt" 2>&1 && smt bitwuzla "$d/$n.smt2" "$d/$n.log" -i -t 1
  local code=$?
  report $code "$1" "$d/$n.log"
  if [ $code = 0 ] && [ -n "$1" ]; then out=$out/order certificate $n $n; fi       # the same query again, with a certificate
}
walker="c:*.req_fencestall c:*.req_start c:*.req_stall c:*.req_end c:*.req_write c:req_dropped"
# the build in which a waiting trap may go away: lsu_walk.sv needs the IFU's promises then too
early "order: the IFU before the walker" dropped ifu_walk "$walker %u %u %u %u %u" "t:\$assert c:*fetch.rules.thm_* c:*fetchtime.rules.thm_* %u %i"
# bus_time.sv needs that a burst is not flushed only up to cycle t-1
early "order: the arbiter before the flushes" bus bus_time "c:*burst.rules.req_flush" "t:\$assert c:*bus.rules.thm_* %i"
for t in dtlb itlb dtlb_on itlb_on; do early "order: the $t before its write" $t tlb_refine "c:*.req_write c:*.req_entry %u" "t:\$assert c:thm_* %i"; done

# pmp_any.sv is right only for one kind of access at a time, so that must hold for any answer of the PMP checker in this cycle
early "order: the kind of access of the LSU before the PMP's answer" lsu lsu_walk "" "c:*pmpports.rules.thm_kind" "cutpoint w:*pmpchecker.PMP*Fault*" order_lsu_kind
early "order: the kind of access of the IFU before the PMP's answer" ifu ifu_walk "" "c:*pmpports.rules.thm_kind" "cutpoint w:*pmpchecker.PMP*Fault*" order_ifu_kind

# the data that the caches return is arbitrary here
cut="cutpoint w:*dcache.dcache.ReadDataWord*"
early "order: the I\$'s rules before its data" ifu ifu_walk "" "t:\$assert c:*env.req_* %i" "cutpoint w:*icache.icache.ReadDataWord*"
early "order: the D\$'s rules before its data" lsu lsu_walk "" "t:\$assert c:*env.req_* %i" "$cut"
(early "" lsu lsu_walk "" "c:thm_read" "$cut" order_lsu_read) > /dev/null
grep -q 'Assert failed in lsu_walk: thm_read' "$out/order/order_lsu_read/order_lsu_read.log"
report $? "order: without that data the walker's read fails" "$out/order/order_lsu_read/order_lsu_read.log"

# the exclusion of ifu_walk.sv: every other theorem holds up to cycle t-1, since there was no such case yet
early "order: WalkMoves comes only from SINVAL.VMA with rs2" moves ifu_walk "" "c:thm_moves"
exit $failed
