#!/usr/bin/env bash
# build_bus.sh: translate bus_time.sv with yosys-slang
# usage: build_bus.sh bus_time <output directory> [src directory]
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
top=$1
out=$2
src=${3:-$root/src}
mkdir -p "$out"
rm -f "$out/$top".*
files=$(ls "$src"/ebu/{ebu,ebufsmarb,controllerinput,buscachefsm}.sv "$src"/cache/*.sv "$src"/generic/*.sv "$src"/generic/flop/*.sv "$src"/generic/mem/ram1p1rw*.sv | tr '\n' ' ')
cat > "$out/build.ys" <<YS
plugin -i slang
read_slang --allow-genblk-reference -Werror=unconnected-input-port --top $top -I $root/config/rv64gc -I $root/config/shared $src/cvw.sv $files $here/walk_rules.sv $here/$top.sv
hierarchy -check -top $top
prep -top $top -flatten
# the memories of the I$ read arbitrary values
cutpoint t:\$mem*
opt_clean
select -assert-none t:*dlatch*
select -assert-none t:*ff* r:CLK_POLARITY=0 %i
async2sync
chformal -lower
setundef -undriven -anyseq
setundef -anyseq
opt -full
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
