#!/usr/bin/env bash
# mem.sh: prove that the cache arrays of the RTL do what ram_model.sv allows, at full size
# usage: mem.sh <output directory> [src directory]
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
# the base case is the first cycle only, because the induction takes one step
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
mkdir -p "$1"
out=$(cd "$1" && pwd)
src=${2:-$root/src}
sed -E 's/^module (ram1p1rwb?e) /module \1_model /' "$here/ram_model.sv" > "$out/renamed.sv"
status=0
for size in "tag 44" "dcache 128 -DBYTES" "icache 128"; do
  read -r name width defs <<< "$size"
  yosys -q -l "$out/$name.build.log" -m slang -p "
    read_slang --top mem_equiv -G WIDTH=$width -I $root/config/shared -DRAM_TRACK=mem_equiv.TrackSet $defs $src/cvw.sv $src/generic/mem/ram1p1rwe.sv $src/generic/mem/ram1p1rwbe.sv $src/generic/flop/flopen.sv $here/../../rv32imc/core/any.sv $out/renamed.sv $here/mem_equiv.sv
    # first of all: opt would otherwise split a free net into independent values
    hierarchy -top mem_equiv; setundef -undriven -anyseq; proc; flatten; opt_clean
    # the contents are arbitrary, not the zeros that SystemVerilog gives a bit array
    delete t:\$meminit*
    memory_collect
    chformal -lower
    setundef -undriven -anyseq; setundef -anyseq; opt_clean
    write_rtlil $out/$name.il
    write_smt2 -wires $out/$name.smt2"
  for solver in bitwuzla yices; do
    for mode in base induction cover; do
      case $mode in base) args="-t 1";; induction) args="-i -t 1";; cover) args="-c -t 6";; esac
      [ $mode != cover ] || [ $solver = bitwuzla ] || continue
      if timeout 1800 yosys-smtbmc -s $solver --presat $args "$out/$name.smt2" > "$out/$name.$mode.$solver.log" 2>&1; then echo "PASS array $name $mode ($solver)"
      else echo "FAIL array $name $mode ($solver): see $out/$name.$mode.$solver.log"; status=1; fi
    done
  done
done
exit $status
