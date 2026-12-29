#!/usr/bin/env bash
# regfile.sh: prove src/ieu/regfile.sv with 32 registers of 64 bits equivalent to rv32e/regfile_model.sv
# usage: regfile.sh <output directory> [src directory]
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
src=${2:-$here/../../../src}
mkdir -p "$1"
status=0
for latch in 1 0; do
  yosys -q -l "$1/regfile$latch.log" -m slang -p "
    read_slang --top regfile_equiv -G LATCH_BASED=$latch -G XLEN=64 $src/ieu/regfile.sv $src/generic/clockgate.sv $here/../../rv32e/regfile_model.sv $here/regfile_equiv.sv
    prep -top regfile_equiv -flatten
    memory_map
    chformal -lower
    clk2fflogic
    setundef -undriven -anyseq; setundef -anyseq
    opt -full
    setundef -undriven -anyseq; setundef -anyseq; opt_clean
    write_rtlil $1/regfile$latch.il
    dffunmap
    write_smt2 -wires $1/regfile$latch.smt2"
  for mode in base induction; do
    if [ $mode = base ]; then args="-t 6"; else args="-i -t 2"; fi
    if yosys-smtbmc -s bitwuzla --presat $args "$1/regfile$latch.smt2" > "$1/regfile$latch.$mode.log" 2>&1; then
      echo "PASS regfile LATCH_BASED=$latch $mode"
    else
      echo "FAIL regfile LATCH_BASED=$latch $mode: see $1/regfile$latch.$mode.log"
      status=1
    fi
  done
done
exit $status
