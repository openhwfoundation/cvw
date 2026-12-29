#!/usr/bin/env bash
# pmp.sh: prove that pmpchecker.sv is the function that the core proof puts in its place.  Usage: pmp.sh <outdir> [src]
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
out=$1
src=$(cd "${2:-$root/src}" && pwd -P)
mkdir -p "$out"
yosys -q -l "$out/build.log" -p "plugin -i slang
  read_slang --top pmp_equiv -D PMP_REAL -I $root/config/rv64gc -I $root/config/shared $src/cvw.sv $src/mmu/pmpadrdec.sv $src/mmu/pmpchecker.sv $(find "$src/generic" -name 'prioritythermometer.sv' -o -name 'priorityonehot.sv' | sort | tr '\n' ' ') $here/any.sv $here/rv64gc_fpspec.sv $here/rv64gc_spec.sv $src/ifu/decompress.sv $here/pmp_model.sv $here/pmp_equiv.sv
  prep -top pmp_equiv -flatten
  select -assert-none t:*ff* t:*latch* t:\$mem*
  chformal -lower
  opt -full
  check -assert
  write_rtlil $out/pmp.il
  write_smt2 -wires $out/pmp.smt2"
yosys-smtbmc -s bitwuzla --presat -t 1 "$out/pmp.smt2" > "$out/pmp.log" 2>&1 && echo "PASS pmpchecker is one function of the block, the privilege and the registers" \
  || { echo "FAIL pmp: see $out/pmp.log"; exit 1; }
