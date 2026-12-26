#!/usr/bin/env bash
# div.sh: prove that the states and timing of src/mdu/div.sv are among those that div_model.sv allows
# usage: div.sh <output directory> [src directory]
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
src=${2:-$root/src}
mkdir -p "$1"
yosys -q -l "$1/div.log" -m slang -p "
  read_slang --top div_equiv -I $root/config/rv32imc -I $root/config/shared $src/cvw.sv $src/mdu/div.sv $src/mdu/divstep.sv $(ls $src/generic/*.sv $src/generic/flop/*.sv | tr '\n' ' ') $here/div_equiv.sv
  prep -top div_equiv -flatten
  memory_map; async2sync; chformal -lower
  setundef -undriven -anyseq; setundef -anyseq
  opt -full
  setundef -undriven -anyseq; setundef -anyseq; opt_clean
  write_rtlil $1/div.il
  dffunmap
  write_smt2 -wires $1/div.smt2"
for mode in base induction cover; do
  case $mode in base) args="-t 1";; induction) args="-i -t 1";; cover) args="-c -t 24";; esac
  if yosys-smtbmc -s bitwuzla --presat $args "$1/div.smt2" > "$1/div.$mode.log" 2>&1; then echo "PASS divider control $mode"
  else echo "FAIL divider control $mode: see $1/div.$mode.log"; exit 1; fi
done
