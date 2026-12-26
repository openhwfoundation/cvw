#!/usr/bin/env bash
# spec.sh: prove that rv32imc_spec.sv agrees with rv32e_spec.sv on the instructions both define
# usage: spec.sh <output directory>
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
mkdir -p "$1"
yosys -q -l "$1/spec.log" -m slang -p "
  read_slang --top spec_equiv -I $root/config/rv32imc -I $root/config/shared $root/src/cvw.sv $root/src/ifu/decompress.sv $here/../../rv32e/rv32e_spec.sv $here/rv32imc_spec.sv $here/spec_equiv.sv
  prep -top spec_equiv -flatten
  chformal -lower
  setundef -undriven -anyseq; setundef -anyseq; opt_clean
  write_rtlil $1/spec.il
  dffunmap
  write_smt2 -wires $1/spec.smt2"
for mode in proof cover; do
  case $mode in proof) args="-t 1";; cover) args="-c -t 1";; esac
  if yosys-smtbmc -s bitwuzla --presat $args "$1/spec.smt2" > "$1/spec.$mode.log" 2>&1; then echo "PASS specification against rv32e_spec $mode"
  else echo "FAIL specification against rv32e_spec $mode: see $1/spec.$mode.log"; exit 1; fi
done
