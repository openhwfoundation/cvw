#!/usr/bin/env bash
# check.sh: check every part of the rv32e proof from source, and print what it assumes
# usage: check.sh --steps | check.sh <sail-riscv checkout> <output directory> <jobs>
# MUTANTS=1    also run mutants.sh, which shows that changes to the RTL are caught
# Follows the contract in formal/README.md.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
. "$here/../common/clean_env.sh" MUTANTS
case ${MUTANTS:-0} in 0 | 1) ;; *) echo "check.sh: MUTANTS is 0 or 1"; exit 1 ;; esac
certify=$here/../common/certify.sh
read -ra classes <<< "$(python3 "$here/sail/extract.py" --classes)"

stall="with EXTERNAL_STALL_SUPPORTED = 1"    # in the core_extstall steps.  The others that have the core use config.vh, where it is 0

if [ "${1:-}" = --steps ]; then
  printf '%s\n' "core induction" "core first cycle" "core covers"
  printf "core_extstall %s $stall\n" induction "first cycle" covers
  for latch in 1 0; do printf "regfile LATCH_BASED=$latch %s\n" base induction; done
  printf 'sail %s\n' configuration programs "${classes[@]}" "${classes[@]/#/samples }"
  printf '%s\n' "sail "{enabled,decode}{,\ covers} "certificate sail "{enabled,decode} assumptions
  for design in refine core_extstall regfile1 regfile0 "${classes[@]/#/sail_}"; do
    printf "certificate $design.%s\n" base step
  done
  exit
fi

[ $# = 3 ] || { echo "usage: check.sh --steps | check.sh <sail-riscv checkout> <output directory> <jobs>"; exit 1; }
for tool in sby yosys yosys-smtbmc bitwuzla sail sail_riscv_sim z3 cadical cake_lpr python3; do
  command -v $tool > /dev/null || { echo "check.sh: $tool is not on PATH"; exit 1; }
done
model=$(realpath "$1")
out=$(realpath -m "$2")
jobs=$3
cd "$here"
mkdir -p "$out"
export LIMIT=7200                  # seconds for each task
rm -rf "$out"/{cert,sail,decode,mutants} "$out"/sby* "$out"/*.{il,smt2}   # so that no step can use an old result
failed=0
step() { # name, log file, command
  local name=$1 log=$2
  shift 2
  if "$@" > "$log" 2>&1; then echo "PASS $name"; else echo "FAIL $name: see $log"; failed=1; fi
}

. ../common/sby.sh
solve() { sby_solve "$here/rv32e.sby" "$out" "$jobs" "$@"; }

# rv32e.sby has the steps that need a solver.  The export of the whole decoder takes longest, so it runs beside the others.
echo "== The RTL refines rv32e_spec"
if [ "$jobs" -gt 1 ]; then sail/decode.sh "$out/decode" "$model" > "$out/decode.log" 2>&1 & jobs=$((jobs - 1)); else sail/decode.sh "$out/decode" "$model" > "$out/decode.log" 2>&1 || failed=1; fi
solve core{,_cover} core_extstall{,_cover} regfile1 regfile0
sby_half "core induction" "$out/sby_core" induction
sby_half "core first cycle" "$out/sby_core" basecase
sby_pass "core covers" "$out/sby_core_cover"
sby_half "core_extstall induction $stall" "$out/sby_core_extstall" induction
sby_half "core_extstall first cycle $stall" "$out/sby_core_extstall" basecase
sby_pass "core_extstall covers $stall" "$out/sby_core_extstall_cover"
for latch in 1 0; do
  sby_half "regfile LATCH_BASED=$latch base" "$out/sby_regfile$latch" basecase
  sby_half "regfile LATCH_BASED=$latch induction" "$out/sby_regfile$latch" induction
done

echo "== rv32e_spec agrees with the official Sail model"
sail/sail.sh "$out/sail" "$model" "$jobs" || failed=1
tasks=("${classes[@]/#/sail_}" "${classes[@]/#/samples_}")
solve "${tasks[@]}" "${tasks[@]/%/_cover}"
[ -z "$(jobs -p)" ] || wait %1 || { echo "The export of the decoder failed: see $out/decode.log"; failed=1; }
solve {enabled,decode}{,_cover}
for class in "${classes[@]}"; do
  sby_pass "sail $class" "$out/sby_sail_$class"{,_cover}
  sby_pass "sail samples $class" "$out/sby_samples_$class"{,_cover}
done
for part in enabled decode; do
  sby_pass "sail $part" "$out/sby_$part"
  sby_pass "sail $part covers" "$out/sby_${part}_cover"
done

echo "== Second solver, with proofs checked by cake_lpr, of the models that sby solved"
{ printf '%s\n' "core refine 1" "core_extstall core_extstall 1" "regfile1 regfile1 2" "regfile0 regfile0 2"; for class in "${classes[@]}"; do echo "sail_$class sail_$class 1"; done; } |
  xargs -P "$jobs" -L1 sh -c '"$0" "$1/sby_$2/model/design_prep.il" "$4" "$1/cert/$3"' "$certify" "$out" || failed=1

(
  here=../rv32imc/sail out=$out/decode root=
  . ../rv32imc/sail/lib.sh
  for part in enabled decode; do certificate $part "${out%/decode}/sby_$part/model/design_prep.il"; done
  exit $failed
) || failed=1

echo "== Assumptions in the elaborated designs"
step "assumptions" "$out/assumptions.log" ../common/assumptions.py assumptions.txt "$out"
grep -E '^(ASSUME|unexpected|.*Error)' "$out/assumptions.log" || true

if [ "${MUTANTS:-0}" = 1 ]; then echo "== Mutants"; ./mutants.sh "$out/mutants" || failed=1; fi
echo "== Everything else that is trusted is listed in README.md"
if [ $failed = 0 ]; then echo "ALL STEPS PASSED"; else echo "SOME STEPS FAILED"; fi
exit $failed
