#!/usr/bin/env bash
# mem.sh: prove that the RTL memories behave as rom_model.sv and ram_model.sv allow
# usage: mem.sh <output directory> [src directory]
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
src=${2:-$root/src}
mkdir -p "$1"
yosys -q -l "$1/mem.log" -m slang -p "
  read_slang --top mem_equiv -I $root/config/shared $src/cvw.sv $src/generic/mem/rom1p1r.sv $src/generic/mem/ram1p1rwbe.sv $src/generic/flop/flopen.sv $here/mem_equiv.sv
  hierarchy -top mem_equiv; proc; flatten; opt_clean
  # the contents are arbitrary, not the zeros that SystemVerilog gives a bit array
  delete t:\$meminit*
  memory_collect
  chformal -lower
  setundef -undriven -anyseq; setundef -anyseq; opt_clean
  stat
  write_rtlil $1/mem.il
  write_smt2 -wires $1/mem.smt2"
for solver in bitwuzla yices z3; do
  for mode in base induction cover; do
    case $mode in base) args="-t 3";; induction) args="-i -t 2";; cover) args="-c -t 8";; esac
    [ $mode != cover ] || [ $solver = bitwuzla ] || continue
    if yosys-smtbmc -s $solver --presat $args "$1/mem.smt2" > "$1/mem.$mode.$solver.log" 2>&1; then echo "PASS memories $mode ($solver)"
    else echo "FAIL memories $mode ($solver): see $1/mem.$mode.$solver.log"; exit 1; fi
  done
done
