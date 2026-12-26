#!/bin/bash
# Elaborate rv32imc_refine with yosys-slang.  Usage: build.sh <outdir> [src dir]
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
rv32e=$here/../../rv32e
out=$1
src=${2:-$root/src}
DEFS=${DEFS:-}
mkdir -p "$out"
files=$(find "$src" -name '*.sv' ! -name cvw.sv ! -path '*/ieu/regfile.sv' ! -path '*/mdu/mul.sv' ! -path '*/mdu/div.sv' ! -path '*/rvvi/*' \
  ! -name rom1p1r.sv ! -name ram1p1rwbe.sv ! -path '*/generic/mem/*_*x*.sv' | sort | tr '\n' ' ')
models="$rv32e/regfile_model.sv $rv32e/regfile_shim.sv $here/any.sv $here/rom_model.sv $here/ram_model.sv $here/mul_model.sv $here/div_model.sv"
cat > "$out/build.ys" <<YS
plugin -i slang
read_slang --allow-genblk-reference --top rv32imc_refine -I $root/config/rv32imc -I $root/config/shared $src/cvw.sv $files $models $DEFS $here/rv32imc_priv.sv $here/rv32imc_spec.sv $here/rv32imc_refine.sv
hierarchy -check -top rv32imc_refine
setundef -undriven -anyseq
prep -top rv32imc_refine -flatten
memory_map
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
write_rtlil $out/refine.il
dffunmap
write_smt2 -wires $out/refine.smt2
# the theorem without the helper invariants, to look for real failures from reset
delete t:*assert* n:*inv_* %i
select -assert-min 1 t:*assert* n:*thm_* %i
write_smt2 -wires $out/theorem.smt2
YS
yosys -l "$out/build.log" -q "$out/build.ys"
