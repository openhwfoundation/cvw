#!/usr/bin/env bash
# build.sh: translate ebu_refine.sv with yosys-slang
# usage: build.sh <output directory> [src directory]
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../../.." && pwd)
out=$1
src=${2:-$root/src}
top=ebu_refine
mkdir -p "$out"
rm -f "$out/$top".*
files=$(ls "$src"/ebu/{ebu,controllerinput,ebufsmarb}.sv "$src"/generic/*.sv "$src"/generic/flop/*.sv | tr '\n' ' ')
cat > "$out/build.ys" <<YS
plugin -i slang
read_slang --allow-genblk-reference -Werror=unconnected-input-port --top $top -I $root/config/rv64gc -I $root/config/shared $src/cvw.sv $files $here/$top.sv
hierarchy -check -top $top
setundef -undriven -anyseq
prep -top $top -flatten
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
