#!/usr/bin/env bash
# build.sh: translate one proof of this directory with yosys-slang
# usage: build.sh <top module> <output directory> [src directory]
# DEFS holds extra macro definitions, such as -DSMALL
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
top=$1
out=$2
src=${3:-$root/src}
DEFS=${DEFS:-}
# the free choices of the model are the RTL's only where the RTL runs beside it
WITNESS=-DCACHE_WITNESS=$top; [ $top != fencei_refine ] || WITNESS=
# where the RTL runs beside the model, the requirements are assumed of the RTL's own signals only, and not of the model's outputs too
OWNENV="select -assert-min 16 c:*model.env.req_*; delete c:*model.env.req_*"; [ $top != fencei_refine ] || OWNENV=
mkdir -p "$out"
rm -f "$out/$top".*                                         # a failed build leaves nothing old behind
files=$(ls "$src"/cache/*.sv "$src"/ebu/ahbcacheinterface.sv "$src"/ebu/buscachefsm.sv "$src"/lsu/swbytemask.sv "$src"/generic/*.sv "$src"/generic/flop/*.sv | tr '\n' ' ')
# the model of the cache has the name of the RTL module that it replaces
sed 's/^module cache /module cache_model /' "$here/cache_model.sv" > "$out/cache_model_renamed.sv"
# what ebu_refine.sv assumes of a manager, as assertions (bus_props.svh).  It is made from the same text, so the two cannot differ
sed -n '/^module manager /,/^endmodule/p' "$here/ebu/ebu_refine.sv" | sed -E 's/^module manager /module manager_check /; s/\breq_(\w+): *assume\b/thm_man_\1: assert/' > "$out/manager_check.sv"
[ "$(grep -c 'thm_man_[a-z]*: assert' "$out/manager_check.sv")" = 7 ] && ! grep -qw assume "$out/manager_check.sv" || { echo "build.sh: the rules of the managers in ebu_refine.sv have changed"; exit 1; }
cat > "$out/build.ys" <<YS
plugin -i slang
read_slang --allow-genblk-reference --top $top -I $here -I $root/config/rv64gc -I $root/config/shared -DCACHE_REQ=assume -DRAM_TRACK=$top.TrackSet $WITNESS -DCACHE_TRACK=$top.Track -DICACHE_MEM=$top.Mem $DEFS $src/cvw.sv $files $here/../../rv32imc/core/any.sv $here/ram_model.sv $here/cache_env.sv $here/bus_env.sv $out/manager_check.sv $out/cache_model_renamed.sv $here/$top.sv
hierarchy -check -top $top
setundef -undriven -anyseq
prep -top $top -flatten
memory_map
select -assert-none t:*dlatch*
select -assert-none t:*ff* r:CLK_POLARITY=0 %i
select -assert-none t:\$mem*
async2sync
chformal -lower
$OWNENV
setundef -undriven -anyseq
setundef -anyseq
opt -full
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
select -assert-min 1 t:*assert* n:*thm_* %i
write_smt2 -wires $out/$top.theorem.smt2
YS
yosys -l "$out/build.log" -q "$out/build.ys"
