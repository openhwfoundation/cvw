#!/usr/bin/env bash
# check.sh: check every part of the rv32imc core proof
# usage: check.sh <output directory> [jobs]
# MUTANTS=1    also run mutants.sh, which takes hours
# Exits 0 only if every step passes.  README.md lists the tools and what is not covered.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$1"
out=$(cd "$1" && pwd)
export JOBS=${2:-4}
certify=$here/../../common/certify.sh
cd "$here"
failed=0
step() { # name, log file, command
  local name=$1 log=$2 start=$SECONDS
  shift 2
  if "$@" > "$log" 2>&1; then echo "PASS $name: $((SECONDS - start)) s"; else echo "FAIL $name: see $log"; failed=1; fi
}
smt() { yosys-smtbmc -s bitwuzla --presat "$@"; }

echo "== Specification against rv32e_spec, which rv32e/check.sh proves equal to the Sail model"
./spec.sh "$out/spec" || failed=1
"$certify" "$out/spec/spec.il" 1 "$out/cert/spec" || failed=1

echo "== The parts of the RTL that models replace in the core proof"
./regfile.sh "$out/regfile" || failed=1
for latch in 1 0; do "$certify" "$out/regfile/regfile$latch.il" 1 "$out/cert/regfile$latch" || failed=1; done
./mem.sh "$out/mem" || failed=1
./div.sh "$out/div" || failed=1
"$certify" "$out/div/div.il" 1 "$out/cert/div" || failed=1

echo "== The core refines rv32imc_spec and rv32imc_priv"
rm -f "$out/refine.il" "$out/refine.smt2" "$out/theorem.smt2"
step "core build" "$out/build.txt" ./build.sh "$out"
only_reset() { [ "$(grep -c 'cell \$assume' "$1")" = 1 ] && grep -q 'assume (reset)' rv32imc_refine.sv; }
step "core assumes only reset in the first cycle" "$out/assume.txt" only_reset "$out/refine.il"
step "core first cycle" "$out/base.log" smt -t 1 "$out/refine.smt2"
step "core induction" "$out/induction.log" timeout 3600 yosys-smtbmc -s bitwuzla --presat -i -t 1 "$out/refine.smt2"
"$certify" "$out/refine.il" 1 "$out/cert/core" || failed=1

echo "== Covers: every kind of instruction, trap and interrupt is reached from reset"
./cover.sh "$out" 3600 || failed=1

echo "== Known problems: each claim that the proof leaves out must still fail from reset (see README.md)"
for known in STRICT_MINSTRET:thm_instret STRICT_INT:; do
  name=${known%%:*} want=${known#*:}
  defs="-D$name"; [ $name = STRICT_INT ] && defs="$defs -DGUIDE=10"
  rm -f "$out/$name/theorem.smt2"
  DEFS=$defs ./build.sh "$out/$name" > "$out/$name.txt" 2>&1 || { echo "FAIL known problem $name: does not build"; failed=1; continue; }
  timeout 1800 yosys-smtbmc -s bitwuzla --presat -t 20 --dump-vcd "$out/$name.vcd" "$out/$name/theorem.smt2" > "$out/$name.log" 2>&1
  got=$(grep -m1 -o 'Assert failed in rv32imc_refine: .*' "$out/$name.log" | sed 's/.*: //')
  if [ -n "$got" ] && [[ "$got" == *"$want"* ]]; then echo "PASS known problem $name: the core still breaks $got, trace in $out/$name.vcd"
  else echo "FAIL known problem $name: expected a failure of ${want:-the theorem}, got '${got:-none in the time allowed}'"; failed=1; fi
done

if [ "${MUTANTS:-0}" = 1 ]; then echo "== Mutants"; ./mutants.sh "$out/mutants" || failed=1; fi
exit $failed
