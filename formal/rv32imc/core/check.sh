#!/usr/bin/env bash
# check.sh: check every part of the rv32imc core proof
# usage: check.sh <output directory> [jobs]
# MUTANTS=1    also run mutants.sh, which takes hours
# Exits 0 only if every step passes.  README.md lists the tools and what is not covered.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
. "$here/../../common/clean_env.sh" MUTANTS BMCTIME LIMIT
mkdir -p "$1"
out=$(cd "$1" && pwd)
export JOBS=${2:-4}
certify=$here/../../common/certify.sh
cd "$here"
failed=0
. ../../common/sby.sh
certificate() { "$certify" "$out/sby_$1/model/design_prep.il" 1 "$out/cert/$2" || failed=1; }    # of the model that sby solved

covers=(alu branch muldiv bus tim trap int csr user fetch wfi misc div)
declare -A quiet=([csr]=guided [wfi]=guided [div]=guided [user]=user)           # core.sby explains these; the others are cover_<name>
tasks=()
for group in "${covers[@]}"; do tasks+=("${quiet[$group]:-cover}_$group"); done
echo "== core.sby has a task for each step.  The results come when all are done"
sby_solve "$here/core.sby" "$out" "$JOBS" core "${tasks[@]}" core_extstall{,_cover} STRICT_INT spec{,_cover} regfile{1,0} mem_bitwuzla div{,_cover}
sby_solve "$here/core.sby" "$out" "$JOBS" mem_{yices,z3,cover}              # read the netlist of mem_bitwuzla

echo "== Specification against rv32e_spec, which rv32e/check.sh proves equal to the Sail model"
sby_pass "specification against rv32e_spec proof" "$out/sby_spec"
sby_pass "specification against rv32e_spec cover" "$out/sby_spec_cover"
certificate spec spec

echo "== The parts of the RTL that models replace in the core proof"
for latch in 1 0; do
  sby_half "regfile LATCH_BASED=$latch base" "$out/sby_regfile$latch" basecase
  sby_half "regfile LATCH_BASED=$latch induction" "$out/sby_regfile$latch" induction
  certificate regfile$latch regfile$latch
done
for solver in bitwuzla yices z3; do
  sby_half "memories base ($solver)" "$out/sby_mem_$solver" basecase
  sby_half "memories induction ($solver)" "$out/sby_mem_$solver" induction
done
sby_pass "memories cover (bitwuzla)" "$out/sby_mem_cover"
sby_half "divider control base" "$out/sby_div" basecase
sby_half "divider control induction" "$out/sby_div" induction
sby_pass "divider control cover" "$out/sby_div_cover"
certificate div div

echo "== The core refines rv32imc_spec and rv32imc_priv"
if [ -s "$out/sby_core/model/design_prep.il" ]; then echo "PASS core build"; else echo "FAIL core build: see $out/sby_core/model/design_prep.log"; failed=1; fi
sby_half "core first cycle" "$out/sby_core" basecase
sby_half "core induction" "$out/sby_core" induction
certificate core core

echo "== Covers: every kind of instruction, trap and interrupt is reached from reset, so the proof is not vacuous"
for group in "${covers[@]}"; do sby_pass "covers $group" "$out/sby_${quiet[$group]:-cover}_$group"; done

echo "== The core with EXTERNAL_STALL_SUPPORTED = 1, as in the extstall_ derivatives.  Everything above is the core of config.vh, where it is 0"
stall="with EXTERNAL_STALL_SUPPORTED = 1"
sby_half "core_extstall first cycle $stall" "$out/sby_core_extstall" basecase
sby_half "core_extstall induction $stall" "$out/sby_core_extstall" induction
certificate core_extstall core_extstall
sby_pass "core_extstall covers $stall" "$out/sby_core_extstall_cover"
# the claim that this proof leaves out must still fail from reset (see README.md)
dir=$out/sby_STRICT_INT step="known problem STRICT_INT $stall"
got=$(grep -m1 -o 'Assert failed in rv32imc_refine: .*' "$dir/logfile.txt" | sed 's/.*: //')
if grep -qs '^FAIL ' "$dir/status" && [ -n "$got" ]; then echo "PASS $step: the core still breaks $got, trace in $dir/engine_0/trace.vcd"
else echo "FAIL $step: expected a failure of the theorem, got '${got:-none in the time allowed}'"; failed=1; fi

if [ "${MUTANTS:-0}" = 1 ]; then echo "== Mutants"; ./mutants.sh "$out/mutants" || failed=1; fi
exit $failed
