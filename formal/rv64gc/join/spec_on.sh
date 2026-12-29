#!/usr/bin/env bash
# spec_on.sh: two copies of a specification beside each other, for what ../sail assumes about the two translations of an access and about the state before a step
# usage: spec_on.sh --steps | spec_on.sh <coreall> <mmu> <output directory>
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
if [ "${1:-}" = --steps ]; then sed -n 's/^step "\([^"]*\)" .*/spec_on: \1\ncertificate spec_on: \1/p' "$0"; exit; fi
root=$(cd "$here/../../.." && pwd)
core=$(realpath "$1") && mmu=$(realpath "$2") || exit 1
mkdir -p "$3/cert"
out=$(realpath "$3")
failed=0
files="$core/rv64gc_fpspec.sv $core/pmp_model.sv $core/rv64gc_spec.sv $core/rv64gc_priv.sv $mmu/walk_spec.sv $mmu/tlb_leaf.sv"
files+=" $root/src/ifu/decompress.sv $(echo "$root"/src/mmu/pmp*.sv "$root"/src/generic/*.sv)"
two() { # module of spec_on.sv
  echo "plugin -i slang
read_slang --allow-genblk-reference -I $root/config/rv64gc -I $root/config/shared -D PMP_REAL $root/src/cvw.sv $files $out/spec_on.sv --top $1
hierarchy -check -top $1; setundef -undriven -anyseq; prep -top $1 -flatten; async2sync; chformal -lower
setundef -undriven -anyseq; setundef -anyseq; opt -full; opt_clean; check -assert
write_rtlil $out/$1.il
dffunmap
write_smt2 -wires $out/$1.smt2" > "$out/$1.ys"
  yosys -q "$out/$1.ys" && yosys-smtbmc -s bitwuzla --presat -t 1 "$out/$1.smt2" && yosys-smtbmc -s bitwuzla --presat -c -t 1 "$out/$1.smt2"
}
step() { # name, module: no assertion fails, every cover is reached, and the certificate
  if two "$2" > "$out/$2.log" 2>&1; then echo "PASS spec_on: $1"; else echo "FAIL spec_on: $1: see $out/$2.log"; failed=1; fi
  python3 "$here/certificate.py" "spec_on: $1" "$out/cert/$2" "$out/$2.il" base:1 || failed=1
}
{ printf '%s\n' '`include "config.vh"' 'import cvw::*;' '`include "parameter-defs.vh"' 'import rv64gc_pkg::*;'; cat "$here/spec_on.sv"; } > "$out/spec_on.sv"
step "one walk of a page table has one answer for a page" page_on
step "a second translation counts only for an access that crosses a line" second_on
step "nothing depends on bits 63 to 56 of mhpmevent" event_on
exit $failed
