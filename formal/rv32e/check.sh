#!/usr/bin/env bash
# check.sh: check every part of the rv32e proof from source, and print what it assumes
# usage: check.sh --steps | check.sh <sail-riscv checkout> <output directory> <jobs>
# MUTANTS=1    also run mutants.sh, which shows that changes to the RTL are caught
# Follows the contract in formal/README.md.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
certify=$here/../common/certify.sh
read -ra classes <<< "$(python3 "$here/sail/extract.py" --classes)"

if [ "${1:-}" = --steps ]; then
  printf '%s\n' "core induction" "core first cycle" "core covers"
  for latch in 1 0; do printf "regfile LATCH_BASED=$latch %s\n" base induction; done
  printf 'sail %s\n' configuration programs "${classes[@]}" "${classes[@]/#/samples }"
  printf '%s\n' "sail "{enabled,decode}{,\ covers} "certificate sail "{enabled,decode} assumptions
  for design in refine regfile1 regfile0 "${classes[@]/#/sail_}"; do
    printf "certificate $design.%s\n" base step
  done
  exit
fi

[ $# = 3 ] || { echo "usage: check.sh --steps | check.sh <sail-riscv checkout> <output directory> <jobs>"; exit 1; }
for tool in yosys yosys-smtbmc bitwuzla sail sail_riscv_sim z3 cadical cake_lpr python3; do
  command -v $tool > /dev/null || { echo "check.sh: $tool is not on PATH"; exit 1; }
done
model=$(realpath "$1")
out=$(realpath -m "$2")
jobs=$3
cd "$here"
mkdir -p "$out"
unset REUSE LIMIT SOLVER DEFINES   # settings of ../rv32imc/sail/lib.sh
rm -rf "$out"/{cert,sail,decode,mutants} "$out"/*.{il,smt2}   # so that no step can use an old result
failed=0
step() { # name, log file, command
  local name=$1 log=$2
  shift 2
  if "$@" > "$log" 2>&1; then echo "PASS $name"; else echo "FAIL $name: see $log"; failed=1; fi
}

echo "== The RTL core refines rv32e_spec"
./build.sh "$out" || { echo "The core did not build: see $out/build.log"; failed=1; }
step "core induction"   "$out/induction.log" yosys-smtbmc -s bitwuzla --presat -i -t 1 "$out/refine.smt2"
step "core first cycle" "$out/base.log"      yosys-smtbmc -s bitwuzla --presat -t 1 "$out/refine.smt2"
step "core covers"      "$out/cover.log"     yosys-smtbmc -s bitwuzla --presat -c -t 40 "$out/refine.smt2"

echo "== The RTL register file matches its model"
./regfile.sh "$out" || failed=1

echo "== rv32e_spec agrees with the official Sail model"
# the export of the whole decoder takes longest, so it runs beside the others
if [ "$jobs" -gt 1 ]; then sail/decode.sh "$out/decode" "$model" & jobs=$((jobs - 1)); else sail/decode.sh "$out/decode" "$model" || failed=1; fi
sail/sail.sh "$out/sail" "$model" "$jobs" || failed=1

echo "== Second solver, with proofs checked by cake_lpr"
"$certify" "$out/refine.il" 1 "$out/cert/refine" || failed=1
for latch in 1 0; do "$certify" "$out/regfile$latch.il" 2 "$out/cert/regfile$latch" || failed=1; done
printf '%s\n' "${classes[@]}" |
  xargs -P "$jobs" -I{} "$certify" "$out/sail/{}/equiv.il" 1 "$out/cert/sail_{}" || failed=1

[ -z "$(jobs -p)" ] || wait %1 || failed=1

echo "== Assumptions in the elaborated designs"
step "assumptions" "$out/assumptions.log" ../common/assumptions.py assumptions.txt "$out"
grep -E '^(ASSUME|unexpected|.*Error)' "$out/assumptions.log" || true

if [ "${MUTANTS:-0}" = 1 ]; then echo "== Mutants"; ./mutants.sh "$out/mutants" || failed=1; fi
echo "== Everything else that is trusted is listed in README.md"
if [ $failed = 0 ]; then echo "ALL STEPS PASSED"; else echo "SOME STEPS FAILED"; fi
exit $failed
