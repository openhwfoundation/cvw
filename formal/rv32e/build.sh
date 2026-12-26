#!/usr/bin/env bash
# build.sh: elaborate rv32e_refine with yosys-slang
# usage: build.sh <output directory> [src directory]
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
out=$1
src=${2:-$root/src}
mkdir -p "$out"
files=$(find "$src" -name '*.sv' ! -name cvw.sv ! -path '*/ieu/regfile.sv' ! -path '*/generic/mem/*_*x*.sv' | sort | tr '\n' ' ')
cat > "$out/build.ys" <<YS
plugin -i slang
read_slang --top rv32e_refine -I $root/config/rv32e -I $root/config/shared $src/cvw.sv $files $here/regfile_model.sv $here/regfile_shim.sv $here/rv32e_spec.sv $here/rv32e_refine.sv
prep -top rv32e_refine -flatten
select -assert-none t:*dlatch*
select -assert-none t:*ff* r:CLK_POLARITY=0 %i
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
write_rtlil $out/refine.il
dffunmap
write_smt2 -wires $out/refine.smt2
# the theorem without the helper invariants, to look for real failures from reset
delete t:*assert* n:*inv_* %i
select -assert-min 1 t:*assert* n:*thm_* %i
write_smt2 -wires $out/theorem.smt2
YS
yosys -l "$out/build.log" -q "$out/build.ys"
