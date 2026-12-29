#!/usr/bin/env bash
# build.sh: translate one proof of this directory with yosys-slang
# usage: build.sh <top module> <output directory> [src directory]
# DEFS holds extra macro definitions; EXTRA holds more source files
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
top=$1
out=$2
src=${3:-$root/src}
DEFS=${DEFS:-}
mkdir -p "$out"
rm -f "$out/$top".*
files=$(ls "$src"/mmu/*.sv "$src"/mmu/tlb/*.sv "$src"/generic/*.sv "$src"/generic/flop/*.sv | tr '\n' ' ')
# each model has the name of the RTL module that it replaces
sed 's/^module tlb /module tlb_model /' "$here/tlb_model.sv" > "$out/tlb_model.sv"
sed 's/^module pmpchecker /module pmp_model /' "$here/pmp_model.sv" > "$out/pmp_model.sv"
# off_equiv.sv puts the models of contract version 1 beside the RTL
models=""
[ $top != off_equiv ] || models="-DMODEL_TOP=$top $out/tlb_model.sv $out/pmp_model.sv"
# models of the walk proofs beside the RTL
if [ $top = pmp_any_refine ]; then
  sed 's/^module pmpchecker /module pmp_any /' "$here/pmp_any.sv" > "$out/pmp_any.sv"
  models="-DWALKTOP=$top $out/pmp_any.sv"
fi
if [[ $DEFS = *ONMODEL* ]]; then
  sed 's/^module tlb /module tlb_on /' "$here/tlb_on_model.sv" > "$out/tlb_on.sv"
  # a second tlb.sv with the choice of the first about the entry to replace
  sed "s/^module tlb /module tlb_twin /; s/^  tlblru .*/  assign WriteEnables = tlb_refine.rtl.WriteEnables;/" "$src/mmu/tlb/tlb.sv" > "$out/tlb_twin.sv"
  [ "$(cat "$out/tlb_on.sv" "$out/tlb_twin.sv" | grep -c '^module tlb_on \|^module tlb_twin \|assign WriteEnables = tlb_refine')" = 3 ] || { echo "build.sh: tlb.sv or its model has another form"; exit 1; }
  models="$out/tlb_on.sv $out/tlb_twin.sv"
fi
# thm_same of tlb_refine.sv: the answers of the TLB do not use the LRU bits
lru=""
if [ $top = tlb_refine ]; then
  lru="select -set answers w:rtl.TLBPAdr w:rtl.TLBMiss w:rtl.TLBPageFault w:rtl.UpdateDA w:rtl.PBMemoryType %u %u %u %u %cie*
select -assert-min 1 w:rtl.lru.lrustate.q
select -assert-min 1 @answers w:rtl.tlbcam.*keyflop.q %i
select -assert-none @answers w:rtl.lru.* %i"
fi
[ $top != join_equiv ] || EXTRA="$src/privileged/privdec.sv"
cat > "$out/build.ys" <<YS
plugin -i slang
read_slang --allow-genblk-reference --top $top -I $here -I $root/config/rv64gc -I $root/config/shared $DEFS $src/cvw.sv $files $here/../../rv32imc/core/any.sv $here/tlb_leaf.sv $here/tlb_page.sv $here/walk_spec.sv $here/walk_rules.sv $models ${EXTRA:-} $here/$top.sv
hierarchy -check -top $top
setundef -undriven -anyseq
prep -top $top -flatten
memory_map
$lru
select -assert-none t:*dlatch*
select -assert-none t:*ff* r:CLK_POLARITY=0 %i
select -assert-none t:\$mem*
async2sync
chformal -lower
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
