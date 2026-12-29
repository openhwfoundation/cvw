#!/usr/bin/env bash
# pmp_on.sh: the two modules that stand for pmpchecker.sv, in pmp_model.sv of the core and in pmp_any.sv of the MMU, beside pmpchecker.sv
# usage: pmp_on.sh --steps | pmp_on.sh <core's sources> <MMU's sources> <output directory>
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
if [ "${1:-}" = --steps ]; then
  printf "pmp model: %s\n" "pmp_model.sv build, no state" "pmp_model.sv first cycles" "pmp_model.sv induction" "pmp_model.sv covers" "pmp_any.sv build" \
    "pmp_any.sv first cycles" "pmp_any.sv induction" "pmp_any.sv covers" "a pmp_any.sv that forgets the privilege fails" "a fetch and a load at once fail"
  printf "certificate pmp model: %s\n" "pmp_model.sv first cycles" "pmp_model.sv induction" "pmp_any.sv first cycles" "pmp_any.sv induction"
  exit
fi
core=$(realpath "$1") || exit 1
mmu=$(realpath "$2") || exit 1
mkdir -p "$3"
out=$(realpath "$3")
root=$(cd "$here/../../.." && pwd)
failed=0
report() { if [ "$1" = 0 ]; then echo "PASS pmp model: $2"; else echo "FAIL pmp model: $2: see $3"; failed=1; fi; }
smt() { timeout 7200 yosys-smtbmc -s bitwuzla --presat "$@"; }
sed 's/^module pmpchecker /module pmp_core /' "$core/pmp_model.sv" > "$out/pmp_core.sv"
sed 's/^module pmpchecker /module pmp_walk /' "$mmu/pmp_any.sv" > "$out/pmp_walk.sv"
build() { # name, top, pmp_walk.sv, macros
  mkdir -p "$out/$1"
  echo "plugin -i slang; read_slang --allow-genblk-reference --top $2 -DWALKTOP=$2 $4 -I $root/config/rv64gc -I $root/config/shared $root/src/cvw.sv $(echo "$root"/src/generic/*.sv "$root"/src/generic/flop/*.sv) $root/src/mmu/pmpchecker.sv $root/src/mmu/pmpadrdec.sv $root/formal/rv32imc/core/any.sv $out/pmp_core.sv $3 $here/pmp_on.sv
hierarchy -check -top $2; setundef -undriven -anyseq; prep -top $2 -flatten; async2sync; chformal -lower
setundef -undriven -anyseq; setundef -anyseq; opt -full; opt_clean; check -assert; ${5:-} write_rtlil $out/$1/$2.il; dffunmap; write_smt2 -wires $out/$1/$2.smt2" > "$out/$1/build.ys"
  yosys -q "$out/$1/build.ys" > "$out/$1/build.log" 2>&1
}
prove() { # name, top, text
  smt -t 4 "$out/$1/$2.smt2" > "$out/$1/base.log" 2>&1; report $? "$3 first cycles" "$out/$1/base.log"
  smt -i -t 1 "$out/$1/$2.smt2" > "$out/$1/induction.log" 2>&1; report $? "$3 induction" "$out/$1/induction.log"
  smt -c -t 6 "$out/$1/$2.smt2" > "$out/$1/cover.log" 2>&1; report $? "$3 covers" "$out/$1/cover.log"
  python3 "$here/certificate.py" "pmp model: $3 first cycles" "$out/cert/$1.first" "$out/$1/$2.il" base:4 || failed=1
  python3 "$here/certificate.py" "pmp model: $3 induction" "$out/cert/$1" "$out/$1/$2.il" step:1 || failed=1
}
fails() { # name, theorems: the first cycles break one of them
  smt -t 6 "$out/$1/pmp_two.smt2" > "$out/$1/base.log" 2>&1
  grep -q "Assert failed in pmp_two: \($2\)" "$out/$1/base.log"
}
build core pmp_on "$out/pmp_walk.sv" "" 'select -assert-none t:$*ff*;'; report $? "pmp_model.sv build, no state" "$out/core/build.log"
prove core pmp_on "pmp_model.sv"
build walk pmp_two "$out/pmp_walk.sv" ""; report $? "pmp_any.sv build" "$out/walk/build.log"
prove walk pmp_two "pmp_any.sv"
mkdir -p "$out/mutant"
sed 's/PhysicalAddress\[55:6\], EffectivePrivilegeModeW,/PhysicalAddress[55:6], 2'"'"'b0,/' "$out/pmp_walk.sv" > "$out/mutant/pmp_walk.sv"
! cmp -s "$out/pmp_walk.sv" "$out/mutant/pmp_walk.sv" && build mutant pmp_two "$out/mutant/pmp_walk.sv" "" && fails mutant "thm_walk\|inv_same"
report $? "a pmp_any.sv that forgets the privilege fails" "$out/mutant/base.log"
build mutant_kind pmp_two "$out/pmp_walk.sv" -DANYKIND && fails mutant_kind thm_walk; report $? "a fetch and a load at once fail" "$out/mutant_kind/base.log"
exit $failed
