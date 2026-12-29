#!/usr/bin/env bash
# order.sh: show that no two proofs of different directories assume each other within one cycle
# usage: order.sh --steps | order.sh <dirs.txt> <output directory>      ONLY=<name>: one step
# Every proof may use everything up to the last cycle.  For the same cycle there has to be an order.  order.txt lists the groups of theorems that
# need less than all assumptions of their design, and order.py checks with it and the ledger that no circle is left.  Each step here proves one
# group: the assumptions that order.txt names, and the rest of its own design, are known for the last cycle only.  What the models of the caches
# and TLBs answer in the present cycle can be cut off (cut.py), before Yosys optimizes the design.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -uo pipefail
if [ "$1" = --steps ]; then sed -n 's/^early "\([^"]*\)" .*/\1\ncertificate \1/p; s/^build \([a-z]*\) .*/order: \1 build/p; s/^excluded \([a-z]*\) .*/order: why_\1 build/p' "$0"; exit; fi
here=$(cd "$(dirname "$0")" && pwd)
place() { awk -v p="$1" -v f="${2:-2}" '$1 == p { print $f; exit }' "$dirs"; }
dirs=$1
cache=$(place cache)
mmu=$(place mmu)
core=$(place coreall)
mkdir -p "$2"
out=$(realpath "$2")
[ -n "${ONLY:-}" ] || rm -rf "${out:?}"/*
failed=0

python3 "$here/cut.py" "$(place cache 4)/cache_model.sv" cache "$out/cache_model.sv" ReadDataWord CacheStall CacheCommitted CacheMiss CacheAccess CacheBusRW CacheBusAdr || exit 1
python3 "$here/cut.py" "$(place mmu 4)/tlb_on_model.sv" tlb "$out/tlb_on_model.sv" TLBPAdr TLBMiss TLBPageFault UpdateDA PBMemoryType || exit 1
build() { # name, script of Yosys, number of copies (default 2): the same design with these copies
  local d=$out/$1 log=$out/$1.build
  [ -z "${ONLY:-}" ] || [ ! -d "$d" ] || return 0
  mkdir -p "$d"
  sed -e "s#[^ ]*/cache_model\\.sv#$out/cache_model.sv#g; s#[^ ]*/tlb_on_model\\.sv#$out/tlb_on_model.sv#g; s#[^ ]*/fpu_model\\.sv#$(place fpu 4)/fpu_model.sv#g; s#[^ ]*/mode_rule\\.sv#$(dirname "$2")/mode_rule.sv#g" \
    -e "s#\\(write_.*\\) [^ ]*/\\([^/ ]*\\)\$#\\1 $d/\\2#" "$2" > "$d/build.ys"
  if [ "$(grep -o "$out/[a-z_]*model.sv" "$d/build.ys" | sort -u | wc -l)" = "${3:-2}" ] && "$here/own_writes.sh" "$d/build.ys" "$d" > "$log" && yosys -q "$d/build.ys" > "$log" 2>&1; then
    echo "PASS order: $1 build"
  else
    echo "FAIL order: $1 build: see $log"; failed=1
  fi
}
early() { # step, name, design, assumptions known for the last cycle, theorems of this cycle, induct.py, wires that get any value
  # shellcheck disable=SC2053
  [[ $2 = ${ONLY:-*} ]] || return 0
  { echo "read_rtlil $3"
    for x in $4; do echo "select -assert-min 1 c:$x"; done                       # every name has to be there
    for x in $5; do echo "select -assert-min 1 t:\$assert c:$x %i"; done
    [ -z "${7:-}" ] || echo "select -assert-min 1 $7
cutpoint $7"
    echo "select -set now t:\$assert $(any $5) %i"
    echo "select -set rest t:\$assert @now %d"
    [ -z "$4" ] || echo "chformal -assume -delay 1 $(any $4)"
    echo "chformal -assert -delay 1 @rest
chformal -assert2assume @rest
opt_clean
write_rtlil $out/$2.il
dffunmap
write_smt2 -wires $out/$2.smt2"; } > "$out/$2.ys"
  if ! yosys -q "$out/$2.ys" > "$out/$2.build" 2>&1; then echo "FAIL $1: see $out/$2.build"; failed=1; return; fi
  if [ -n "${6:-}" ]; then
    python3 "$6" "$out/$2.smt2" -j 1 -t 3600 > "$out/$2.log" 2>&1
  else
    timeout 7200 yosys-smtbmc -s bitwuzla --presat -i -t 1 "$out/$2.smt2" > "$out/$2.log" 2>&1
  fi
  # shellcheck disable=SC2181
  if [ $? = 0 ]; then echo "PASS $1"; else echo "FAIL $1: see $out/$2.log"; failed=1; fi
  # shellcheck disable=SC2086 # two words or none
  python3 "$here/certificate.py" ${6:+--uf "${UF_CNF:-$(dirname "$6")/uf_cnf.py}"} "$1" "$out/cert/$2" "$out/$2.il" step:1 || failed=1
}
any() { local text="c:$1" name; shift; for name; do text+=" c:$name"; done; for name; do text+=" %u"; done; echo "$text"; }
except() { # design, names without cacheenv: all other requirements of a cache
  sed -n 's/^; yosys-smt2-assume [0-9]* \(\(cacheenv\|busenv\)\.req_[a-z0-9]*\)$/\1/p' "$1" | grep -vxE "cacheenv\.($2)"
}
set -f      # the * of a name is for Yosys

# 1. The control of a cache.  CacheCommitted needs no requirement in the same cycle, and the others need a few
d=$cache/dcache/dcache_refine
i=$cache/icache/icache_refine
early "order: CacheCommitted of the data cache first" d_commit $d.il "$(except $d.smt2 none)" "thm_model_commit"
early "order: CacheCommitted of the instruction cache first" i_commit $i.il "$(except $i.smt2 none)" "thm_model_commit"
early "order: the control of the data cache" d_ctl $d.il "$(except $d.smt2 'req_afterflush|req_wait|req_onekind')" "thm_model_stall thm_model_miss thm_model_access thm_model_rw"
early "order: the control of the instruction cache" i_ctl $i.il "$(except $i.smt2 'req_setread|req_wait')" "thm_model_stall thm_model_miss thm_model_access thm_model_rw"
early "order: the address of the data cache" d_adr $d.il "$(except $d.smt2 'req_afterflush|req_hold|req_onekind|req_setreset')" "thm_model_adr"
early "order: the address of the instruction cache" i_adr $i.il "$(except $i.smt2 none)" "thm_model_adr"

# 2. The LSU and the IFU
build lsu "$mmu/lsu/build.ys"
build ifu "$mmu/ifu/build.ys"
lsu=$out/lsu/lsu_walk.il
ifu=$out/ifu/ifu_walk.il
promises="fetch.rules.req_first fetch.rules.req_committed fetch.rules.req_miss fetch.rules.req_waits fetch.rules.req_once fetch.rules.req_quiet fetchtime.rules.req_* bus.rules.req_*"
walker="walker.rules.req_* fill.rules.req_write"
stops_lsu="req_spilllost req_wfilimit req_alias t5.req_samemode"          # the exclusions
stops_ifu="req_walkmoves t5.req_samemode"
tlb="*tlb.cut_*"
ports="ports.rules.thm_mode ports.rules.thm_fetch ports.rules.thm_cmo ports.rules.thm_all"
ctl="*cache.cut_CacheStall *cache.cut_CacheMiss *cache.cut_CacheAccess *cache.cut_CacheBusRW *cache.cut_CacheBusAdr *cache.cut_ReadDataWord"
early "order: the rules of the data TLB before every answer" dtlb $lsu "$promises fetch.rules.req_pc $stops_lsu $tlb *cache.cut_*" "$ports"
early "order: the rules of the instruction TLB before every answer" itlb $ifu "$walker $stops_ifu req_withdrawn $tlb *cache.cut_*" "$ports"
early "order: the kind of data access before every answer" kind_lsu $lsu "$promises fetch.rules.req_pc $stops_lsu $tlb *cache.cut_*" "pmpports.rules.thm_kind" "" "w:*pmpchecker.PMP*Fault*"
early "order: the kind of access of a fetch before every answer" kind_ifu $ifu "$walker $stops_ifu req_withdrawn $tlb *cache.cut_*" "pmpports.rules.thm_kind" "" "w:*pmpchecker.PMP*Fault*"
early "order: the LSU's first requests before the data cache answers" first_lsu $lsu "$promises fetch.rules.req_pc $stops_lsu *cache.cut_*" "*dcache.env.req_afterflush *dcache.env.req_wait *dcache.env.req_onekind *dcache.env.req_setreset"
early "order: the LSU holds a request before the data cache answers" hold_lsu $lsu "$promises $stops_lsu *cache.cut_*" "*dcache.env.req_hold"
early "order: the IFU's first requests before the instruction cache answers" first_ifu $ifu "$walker $stops_ifu $ctl" "*icache.env.req_setread *icache.env.req_wait"
early "order: the IFU's promises before the walker" promises $ifu "$walker req_withdrawn *cache.cut_ReadDataWord" "fetch.rules.thm_* fetchtime.rules.thm_*"
early "order: the IFU's requests before the data of the instruction cache" data_ifu $ifu "*cache.cut_ReadDataWord" "*icache.env.req_* ibusenv.req_*"
early "order: the LSU's requests before the data of the data cache" data_lsu $lsu "*cache.cut_ReadDataWord" "*dcache.env.req_* dbusenv.req_*"

# 3. The core
build coreall "$core/build.ys"
induct=${INDUCT:-$(place coreall 4)/induct.py}
early "order: the core's rule for the paging mode before every answer" mode_core "$out/coreall/refine.il" "*tlb.cut_* *cache.cut_*" "rule[di].req_samemode" "$induct"
early "order: the core's first requests before the caches answer" first_core "$out/coreall/refine.il" "$ctl *dcache.cut_CacheCommitted" \
  "*dcache.env.req_afterflush *dcache.env.req_wait *dcache.env.req_onekind *dcache.env.req_setreset *dcache.env.req_hold *icache.env.req_setread *icache.env.req_wait" "$induct"
early "order: the core's requests and exclusions before the data of the caches" data_core "$out/coreall/refine.il" "*cache.cut_ReadDataWord" "*env.req_* thm_ex* thm_dropped rule[di].req_samemode" "$induct"
# 4. The cycle of an exclusion, in ../why.  Its claims say ~Undefined, so there they do not show that the caches and TLBs get legal requests, and without that the models
# may be wrong.  Here the condition is gone.  A program that keeps the conditions has no exclusion and legal requests, whatever the models answer in this
# cycle.  An exclusion has its reason, whatever they answer, with two exceptions.  CacheCommitted needs no legal request in the same cycle (part 1).  And the reason of
# WalkMoves needs the answers of the TLBs.  They need only the rule for the mode, which holds if ModeMix does not come in the same cycle; if it does, that is the
# reason.  The rule of the TLB for memory types is kept: tlb_pbmt.sv of ../why proves it without any condition
excluded() { # scope or program, the condition that is left
  local from=$whyout/$1 d=$out/why_$1 text=$out/why_$1/text f
  [ -z "${ONLY:-}" ] || [ ! -d "$d" ] || return 0
  mkdir -p "$d"
  cp -RL "$from/tree/formal/rv64gc/coreall" "$text"
  cp "$from/mode_rule.sv" "$text/"
  for f in "$text"/{rv64gc_refine.sv,translation.svh,mode_rule.sv,models/cache/cache_env.sv,models/cache/bus_env.sv}; do
    grep -q 'if (~rv64gc_refine.Undefined) ' "$f" && sed -i "s/if (~rv64gc_refine.Undefined) /$2/g" "$f" || { echo "FAIL order: why_$1 build: $f has another form"; failed=1; return; }
  done
  python3 "$here/cut.py" "$from/tree/formal/rv64gc/coreall/models/cache/cache_model.sv" cache "$text/models/cache/cache_model.sv" ReadDataWord CacheStall CacheCommitted CacheMiss CacheAccess CacheBusRW CacheBusAdr &&
    python3 "$here/cut.py" "$from/tree/formal/rv64gc/coreall/models/mmu/tlb_on_model.sv" tlb "$text/models/mmu/tlb_on_model.sv" TLBPAdr TLBMiss TLBPageFault UpdateDA PBMemoryType || { failed=1; return; }
  sed -e "s#[^ ]*/tree/formal/rv64gc/coreall\([ /][^.]\)#$text\1#g; s#[^ ]*/mode_rule\\.sv#$text/mode_rule.sv#g" -e "s#\\(write_.*\\) [^ ]*/\\([^/ ]*\\)\$#\\1 $d/\\2#" "$from/build.ys" > "$d/build.ys"
  if "$here/own_writes.sh" "$d/build.ys" "$d" > "$d.build" && yosys -q "$d/build.ys" > "$d.build" 2>&1; then echo "PASS order: why_$1 build"; else echo "FAIL order: why_$1 build: see $d.build"; failed=1; fi
}
whyout=$(dirname "$(place why)")
excluded program ""
excluded scope "if (~rv64gc_refine.ModeMix) "
first="*dcache.env.req_afterflush *dcache.env.req_wait *dcache.env.req_onekind *dcache.env.req_setreset *dcache.env.req_hold *icache.env.req_setread *icache.env.req_wait"
early "order: the rule for the paging mode in a good program before every answer" mode_why "$out/why_program/refine.il" "*tlb.cut_* *cache.cut_*" "rule[di].req_samemode" "$induct"
early "order: the first requests of a good program before the caches answer" first_why "$out/why_program/refine.il" "$ctl *dcache.cut_CacheCommitted" "$first" "$induct"
early "order: the requests of a good program, and that it has no exclusion, before the data of the caches" data_why "$out/why_program/refine.il" "*cache.cut_ReadDataWord" \
  "*env.req_* thm_ex* thm_dropped rule[di].req_samemode thm_why_none" "$induct"
reasons="thm_why_withdrawn thm_why_gone thm_why_lostfault thm_why_spilllost thm_why_nostall thm_why_modemix thm_why_wfilimit thm_why_typelost"
answers="*cache.cut_ReadDataWord *cache.cut_CacheStall *cache.cut_CacheMiss *cache.cut_CacheAccess *cache.cut_CacheBusRW *cache.cut_CacheBusAdr"
tlbs="*tlb.cut_TLBPAdr *tlb.cut_TLBMiss *tlb.cut_TLBPageFault *tlb.cut_UpdateDA"
early "order: the rule for the paging mode up to ModeMix before every answer" mix_why "$out/why_scope/refine.il" "*tlb.cut_* *cache.cut_*" "rule[di].req_samemode" "$induct"
early "order: the reason for each exclusion but WalkMoves before the caches and TLBs answer" reason_why "$out/why_scope/refine.il" "$tlbs $answers" "$reasons" "$induct"
early "order: the reason for WalkMoves before the caches answer" moves_why "$out/why_scope/refine.il" "$answers" "thm_why_walkmoves" "$induct"

early "order: DivBusyE without the core's rule for Funct3M" mdu "$(dirname "$(place units)")/mul/mdu/design.il" "funct3" "busy"
exit $failed
