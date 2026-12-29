#!/usr/bin/env bash
# build_walk.sh: translate lsu_walk.sv or ifu_walk.sv with yosys-slang
# usage: build_walk.sh <lsu_walk|ifu_walk> <output directory> [src directory]        CACHE=<directory of cache_model.sv, cache_env.sv and bus_env.sv>
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
top=$1
out=$2
src=${3:-$root/src}
cache=${CACHE:-$here/../cache}
[ -f "$cache/cache_model.sv" ] || { echo "build_walk.sh: no cache model in $cache.  Set CACHE to formal/rv64gc/cache"; exit 1; }
mkdir -p "$out"
rm -f "$out/$top".*
files=$(ls "$src"/${top%_walk}/*.sv "$src"/mmu/{hptw,mmu,pmachecker,adrdecs,adrdec}.sv "$src"/hazard/hazard.sv "$src"/ieu/comparator.sv "$src"/cache/cachefsm.sv "$src"/ebu/{ahbcacheinterface,buscachefsm,ahbinterface,busfsm}.sv \
  "$src"/generic/*.sv "$src"/generic/flop/*.sv | tr '\n' ' ')
models=$(ls "$here"/{tlb_leaf,tlb_page,tlb_on_model,pmp_any,bpred_any,core_rules,walk_rules,walk_rank}.sv | tr '\n' ' ')
# the cache model watches the CLINT, which no request is ever cached for (thm_nevercached)
never=""; [ "$top" != lsu_walk ] || never="-D CACHE_NEVER=$top.Clint"
# after a dropped trap the instruction cache has read another set (ifu_walk.sv)
dropped=""; [[ "${DEFS:-}" != *DROPPED* ]] || dropped="select -assert-count 1 c:*env.req_setread; delete c:*env.req_setread"
# with MOVES only the origin of WalkMoves is a theorem, since the others exclude that case
moves=""; [[ "${DEFS:-}" != *MOVES* ]] || moves="select -assert-count 1 c:thm_moves; delete t:*assert* c:thm_moves %d"
cat > "$out/build.ys" <<YS
plugin -i slang
read_slang --allow-genblk-reference -Werror=unconnected-input-port --top $top -I $here -I $root/config/rv64gc -I $root/config/shared -D WALKTOP=$top -D CACHE_TRACK=$top.A $never ${DEFS:-} $src/cvw.sv $files $here/../../rv32imc/core/any.sv $cache/cache_env.sv $cache/bus_env.sv $cache/cache_model.sv $models $here/$top.sv
hierarchy -check -top $top
logger -werror "is used but has no driver"
check
setundef -undriven -anyseq
prep -top $top -flatten
memory_map
select -assert-none t:*dlatch*
select -assert-none t:*ff* r:CLK_POLARITY=0 %i
select -assert-none t:\$mem*
async2sync
chformal -lower
setundef -undriven -anyseq
setundef -anyseq
opt -full
$dropped
# opt can leave undefined bits, which write_smt2 would read as 0; make them arbitrary too
setundef -undriven -anyseq
setundef -anyseq
opt_clean
check -assert
stat
write_rtlil $out/$top.il
dffunmap
write_smt2 -wires $out/$top.smt2
# the theorem without the helper invariants, to look for real failures from reset
delete t:*assert* n:*inv_* %i
$moves
select -assert-min 1 t:*assert* n:*thm_* %i
write_smt2 -wires $out/$top.theorem.smt2
YS
yosys -l "$out/build.log" -q "$out/build.ys"
