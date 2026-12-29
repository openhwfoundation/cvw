#!/usr/bin/env bash
# check.sh: check from source that each exclusion of ../coreall happens only for the reason in README.md, and print what this assumes
# usage: check.sh --steps | check.sh <sail-riscv checkout> <output directory> <jobs>
# Follows the contract in formal/README.md.  No step here compares with Sail, so the first argument is not used.
# CORE=<dir>   the text of ../coreall; coreall.sha256 has the version that this part is about
# MUTANTS=1    also run mutants.sh, which takes hours
# The certificates need 30 GiB of free disk for each job, and 9 GB of memory for cake_lpr, which runs once at a time.  See certify.sh of ../coreall for DISK, HEAP and SHARES
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
covergroups=$(grep -oE '[a-z]+:(scope|program):[0-9]+:cov' "$here/cover.sh" | cut -d: -f1)

if [ "${1:-}" = --steps ]; then
  for i in 0 1; do
    printf "tlb_pbmt$i %s\n" build "first cycles" induction covers
    printf "certificate tlb_pbmt$i.%s\n" base step
  done
  for kind in scope program; do
    printf "$kind %s\n" build assumptions "first cycle" induction
    printf "certificate $kind.%s\n" base step
  done
  printf 'scope %s\n' "build with any model outputs in reset" "first cycle with any model outputs in reset" "steps into and out of reset with any model outputs"
  printf 'certificate scope_reset.%s\n' base step
  for g in $covergroups; do echo "covers $g"; done
  exit
fi

[ $# = 3 ] || { echo "usage: check.sh --steps | check.sh <sail-riscv checkout> <output directory> <jobs>"; exit 1; }
for tool in yosys yosys-smtbmc bitwuzla cadical cake_lpr python3; do
  command -v $tool > /dev/null || { echo "check.sh: $tool is not on PATH"; exit 1; }
done
out=$(realpath -m "$2")
export JOBS=$3
core=$(cd "${CORE:-$here/../coreall}" && pwd) || exit 1
cd "$here" || exit 1
mkdir -p "$out"
rm -rf "$out"/{tlb,scope,program,reset,cert,covers,mutants}      # so that no step can use an old result
failed=0
step() { # name, log file, command
  local name=$1 log=$2
  shift 2
  if "$@" > "$log" 2>&1; then echo "PASS $name"; else echo "FAIL $name: see $log"; failed=1; fi
}
# the netlist has exactly two assumptions: asm_reset, and asm_scope or asm_program
assumes() { [ "$(grep -c 'cell \$assume' "$1")" = 2 ] && [ "$(grep -cE "cell \\\$assume .*asm_(reset|$2)" "$1")" = 2 ]; }

echo "== The TLBs give a memory type only after an entry with one was written"
./tlb_pbmt.sh "$out/tlb" || failed=1
for kind in scope program; do
  if [ $kind = scope ]; then echo "== The reason for each exclusion"; else echo "== A program that keeps the conditions has no exclusion"; fi
  mkdir -p "$out/$kind"
  step "$kind build" "$out/$kind/build.txt" ./build.sh $kind "$out/$kind"
  step "$kind assumptions" "$out/$kind/assume.txt" assumes "$out/$kind/refine.il" $kind
  step "$kind first cycle" "$out/$kind/base.log" yosys-smtbmc -s bitwuzla --presat -t 1 "$out/$kind/refine.smt2"
  step "$kind induction" "$out/$kind/induction.log" "$core/induct.py" "$out/$kind/refine.smt2" -j "$JOBS" -t 3600
  ln -sf refine.il "$out/$kind/$kind.il"
  SHARES=${SHARES:-4} DISK=${DISK:-30} "$core/certify.sh" "$out/$kind/$kind.il" 1 "$out/cert/$kind" || failed=1
done
# not every output of the models is compared with the RTL while reset is 1, so nothing here may depend on one
mkdir -p "$out/reset"
FREE_IN_RESET=1 step "scope build with any model outputs in reset" "$out/reset/build.txt" ./build.sh scope "$out/reset"
step "scope first cycle with any model outputs in reset" "$out/reset/base.log" yosys-smtbmc -s bitwuzla --presat -t 1 "$out/reset/refine.smt2"
step "scope steps into and out of reset with any model outputs" "$out/reset/induction.log" "$core/induct.py" "$out/reset/refine.smt2" -r -j "$JOBS" -t 3600
ln -sf refine.il "$out/reset/scope_reset.il"
SHARES=${SHARES:-4} DISK=${DISK:-30} "$core/certify.sh" -r "$out/reset/scope_reset.il" 1 "$out/cert/scope_reset" || failed=1
echo "== Covers: each exclusion happens in a run from reset, and good programs exist"
./cover.sh "$out/covers" 7200 || failed=1
if [ "${MUTANTS:-0}" = 1 ]; then echo "== Mutants"; ./mutants.sh "$out/mutants" || failed=1; fi

echo "== Assumptions in the proof files"
grep -nE '\bassume\b' tlb_pbmt.sv why.svh patch.py | grep -vE '^[^:]*:[0-9]*: *//' | sed 's/^/ASSUME /'
grep -nE 'asm_reset' "$core/rv64gc_refine.sv" | sed 's/^/ASSUME rv64gc_refine.sv:/'
echo "== Everything else that is trusted is listed in README.md"
exit $failed
