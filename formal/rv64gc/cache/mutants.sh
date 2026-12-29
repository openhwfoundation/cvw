#!/usr/bin/env bash
# mutants.sh: show that the cache proofs can fail.  Each mutant is one change to a scratch copy of the RTL.
# usage: mutants.sh <output directory> [name...]      BMCTIME=<s> bounds each search for a failing run from reset
# Results, strongest first; every mutant has to fail the full-size induction as well:
#   RESET      a run of the small cache from reset breaks a theorem, so the change is certainly caught
#   INDUCTION  only the induction fails, which may start from a state that no run reaches
#   MISSED     everything passes.  Exit code 1
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
work=$(mkdir -p "$1" && cd "$1" && pwd); shift
only=" $* "
fail=0 reset=0 induction=0 missed=0
smt() { timeout "$1" yosys-smtbmc -s bitwuzla --presat "${@:2}"; }
broken() { grep -ao 'Assert failed in [di]cache_refine: .*' "$1" | sed 's/.*: //; s/ (.*//' | sort -u; }
while IFS='|' read -r name file expr; do
  top=dcache_refine; [[ $name = i_* ]] && top=icache_refine   # names of instruction cache mutants start with i_
  [ "$only" != "  " ] && [[ "$only" != *" $name "* ]] && continue
  d=$work/$name
  rm -rf "$d"; mkdir -p "$d"; cp -r "$root/src" "$d/src"
  sed -i -E "$expr" "$d/src/$file"
  if cmp -s "$d/src/$file" "$root/src/$file"; then echo "ERROR $name: the change does not apply"; fail=1; continue; fi
  if ! "$here/build.sh" $top "$d/full" "$d/src" > "$d/build.txt" 2>&1 || ! DEFS=-DSMALL "$here/build.sh" $top "$d/small" "$d/src" >> "$d/build.txt" 2>&1; then
    echo "ERROR $name: does not build"; fail=1; continue; fi
  rm -rf "$d/src"
  smt 1800 -i -t 1 "$d/full/$top.smt2" > "$d/ind.log" 2>&1
  ind=$(broken "$d/ind.log" | tr '\n' ' ')
  smt "${BMCTIME:-900}" -t 28 "$d/small/$top.theorem.smt2" > "$d/bmc.log" 2>&1
  claim=$(broken "$d/bmc.log" | grep thm_ | head -1)
  step=$(grep -ao 'Checking assertions in step [0-9]*' "$d/bmc.log" | tail -1 | grep -o '[0-9]*$')
  if [ -n "$claim" ] && [ -n "$ind" ]; then echo "RESET $name: breaks $claim in step $step; the full-size induction fails too"; reset=$((reset + 1))
  elif [ -n "$ind" ]; then echo "INDUCTION $name: $ind; nothing found from reset up to step ${step:-0}"; induction=$((induction + 1))
  elif ! grep -aq 'Status: PASSED' "$d/ind.log"; then echo "ERROR $name: the induction gave no answer"; fail=1
  else echo "MISSED $name${claim:+: the induction passes, but a run breaks $claim}"; missed=$((missed + 1)); fail=1; fi
done <<'LIST'
lost_dirty|cache/cacheway.sv|s/DirtyBits\[CacheSetData\] <= SetDirtyWay;/DirtyBits[CacheSetData] <= SetDirtyWay \& ~SetValidWay;/
dirty_bypass|cache/cacheway.sv|s/if \(CacheSetData == CacheSetTag\) Dirty <= SetDirtyWay;/if (1'b0) Dirty <= SetDirtyWay;/
wrong_victim|cache/cache.sv|s/^(    \.SetValid, \.ClearValid, \.SetDirty, \.ClearDirty, )\.VictimWay,/\1.VictimWay(cachefsm.CacheMiss ? {VictimWay[NUMWAYS-2:0], VictimWay[NUMWAYS-1]} : VictimWay),/
beat_count|ebu/buscachefsm.sv|s/== BeatCountThreshold\[AHBWLOGBWPL-1:0\]/== (BeatCountThreshold[AHBWLOGBWPL-1:0] - 1'b1)/
evict_store|cache/cachefsm.sv|s/^( *assign SetDirty = )/\1(CurrState == STATE_WRITEBACK \& CacheRW[0]) |/
byte_mask|cache/cache.sv|s/SetDirty \? DemuxedByteMask : '1/SetDirty ? {DemuxedByteMask[LINELEN\/8-1:1], 1'b0} : '1/
bus_strobe|ebu/ahbcacheinterface.sv|s/\.Size\(HSIZE\), \.Adr/.Size(Size), .Adr/
flushed_store|cache/cacheway.sv|s/\(SetValidWay \| SetDirtyWay\) & ~FlushStage/(SetValidWay | SetDirtyWay)/
flushed_dirty|cache/cacheway.sv|s/\(SetDirtyWay \| ClearDirtyWay\) & ~FlushStage/(SetDirtyWay | ClearDirtyWay)/
inval_valid|cache/cachefsm.sv|s/\(CMOpM\[CMO_INVAL\] \| \(/(1'b0 | (/
cboflush_valid|cache/cachefsm.sv|s/\(CurrState == STATE_WRITEBACK & CMOpM\[CMO_FLUSH\] & CacheBusAck\);/1'b0;/
clean_way0|cache/cache.sv|s/assign HitLineDirty = .*/assign HitLineDirty = HitDirtyWay[0] \& HitWay[0];/
clean_dirty|cache/cachefsm.sv|s/^( *CurrState == STATE_WRITEBACK & )\(CMOpM\[CMO_CLEAN\] \| CMOpM\[CMO_FLUSH\]\)/\1CMOpM[CMO_FLUSH]/
flush_last_set|cache/cache.sv|s/assign FlushAdrFlag = \(NextFlushAdr == FLUSHADRTHRESHOLD/assign FlushAdrFlag = (FlushAdrP1 == FLUSHADRTHRESHOLD/
flush_last_way|cache/cache.sv|s/assign FlushWayFlag = FlushWay\[NUMWAYS-1\]/assign FlushWayFlag = FlushWay[NUMWAYS-2]/
evict_adr|cache/cache.sv|s/\.d1\(\{Tag, PAdr\[SETTOP-1:OFFSETLEN\]/.d1({PAdr[PA_BITS-1:SETTOP], PAdr[SETTOP-1:OFFSETLEN]/
fill_data|cache/cachefsm.sv|s/assign SelFetchBuffer = .*/assign SelFetchBuffer = CurrState == STATE_WRITE_LINE;/
zero_data|cache/cache.sv|s/FetchBufferByteSel\[index\] & ~CMOpM\[CMO_ZERO\]/FetchBufferByteSel[index]/
zero_evict|cache/cachefsm.sv|s/ & \(Hit \| ~LineDirty\);/;/
stale_hit|cache/cacheway.sv|s/assign HitWay = ValidWay & /assign HitWay = /
tag_adr|cache/cachefsm.sv|/assign SelAdrTag/,/;/s/\(CurrState == STATE_WRITEBACK\)/1'b0/
capture_beat|ebu/ahbcacheinterface.sv|s/index == BeatCountDelayed/index == BeatCount/
wdata_hold|ebu/ahbcacheinterface.sv|s/wdreg\(HCLK, HREADY,/wdreg(HCLK, 1'b1,/
burst_type|ebu/buscachefsm.sv|s/\? LocalBurstType : 3'b0/? 3'b001 : 3'b0/
burst_seq|ebu/buscachefsm.sv|s/\(BURST_EN \? AHB_SEQ : AHB_NONSEQ\)/AHB_NONSEQ/
unc_size|ebu/ahbcacheinterface.sv|s/\.s\(Cacheable \| BusCMOZero\)/.s(1'b1)/
unc_amo|ebu/buscachefsm.sv|s/\(BusRW\[0\] & ~BusAtomic\)/BusRW[0]/
unc_repeat|ebu/buscachefsm.sv|s/^( *MEM3: *)if \(Stall\) .*/\1if (1'b0) NextState = MEM3;/
unc_flushed|ebu/buscachefsm.sv|s/^( *assign HTRANS = .*) & ~Flush\) \|/\1) |/
bus_ready|ebu/buscachefsm.sv|s/^( *assign HTRANS = \(CurrState == ADR_PHASE) & HREADY/\1/
never_data|cache/cache.sv|s/EarlyReturnMux\(ReadDataLineCache/EarlyReturnMux(ReadDataLineCache | {LINELEN{HitWay == 0 \& CacheRW == 0 \& CMOpM == 0}}/
hang|cache/cachefsm.sv|s/^( *STATE_FETCH: *)if \(CacheBusAck\)/\1if (CacheBusAck \& resetDelay)/
i_inv_valid|cache/cacheway.sv|s/if \(InvalidateCache & ~InvalidateFlushStage\) ValidBits/if (1'b0) ValidBits/
i_inv_delay|cache/cacheway.sv|s/ & ~InvalidateCacheDelay;/;/
i_stale_hit|cache/cacheway.sv|s/assign HitWay = ValidWay & /assign HitWay = /
i_tag_bit|cache/cacheway.sv|s/\(ReadTag == PAdr\[PA_BITS-1:OFFSETLEN\+INDEXLEN\]\)/(ReadTag[TAGLEN-2:0] == PAdr[PA_BITS-2:OFFSETLEN+INDEXLEN])/
i_capture_beat|ebu/ahbcacheinterface.sv|s/index == BeatCountDelayed/index == BeatCount/
i_fill_data|cache/cachefsm.sv|s/assign SelFetchBuffer = .*/assign SelFetchBuffer = CurrState == STATE_WRITE_LINE;/
i_line_end|cache/subcachelineread.sv|s/\{\{PADLEN\{1'b0\}\}, ReadDataLine\}/{{PADLEN{1'b1}}, ReadDataLine}/
i_flush_fsm|cache/cachefsm.sv|s/if \(reset \| FlushStage\) /if (reset) /
i_all_ways|cache/cacheway.sv|s/assign SetValidEN = SetValidWay & ~FlushStage;/assign SetValidEN = SetValid;/; s/(SetValidEN\) ValidBits\[CacheSetData\] <= )SetValidWay/\1SetValid/
i_unc_repeat|ebu/buscachefsm.sv|s/^( *MEM3: *)if \(Stall\) .*/\1if (1'b0) NextState = MEM3;/
LIST
echo "$reset caught from reset, $induction by the induction only, $missed missed"
exit $fail
