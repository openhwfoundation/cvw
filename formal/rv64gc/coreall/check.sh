#!/usr/bin/env bash
# check.sh: check every part of the rv64gc core proof from source, and print what it assumes
# usage: check.sh --steps | check.sh <sail-riscv checkout> <output directory> <jobs>
# Follows the contract in formal/README.md.  No step here compares with Sail yet, so the first argument is not used.
# CACHE=<dir>  has cache_model.sv, cache_env.sv and bus_env.sv; default models/cache, a copy of ../cache
# MMU=<dir>, FPU=<dir>  likewise the models of the mmu (default models/mmu) and of ../fpu; models.sha256 has the versions that their owners proved
# MUTANTS=1    also run mutants.sh, which takes hours
# certify.sh solves every induction again with CaDiCaL and checks its proofs with cake_lpr.  The core step is split into 4 shares, up to <jobs> at a time.
#              It asks for up to 120 GiB of free disk, for proofs that it deletes, and needs 8 GB of memory for cake_lpr.  DISK, HEAP, SOLVETIME, CHECKTIME and
#              SHARES change its limits, see certify.sh
# PART=proof   everything but certificates and covers; PART=certificate:<name>  one of regfile1 regfile0 pmp core core_reset; PART=covers:<i>/<n>  the i-th of n
#              shares of the covers.  For machines where one command may not run for hours.  A complete check is PART=proof first, then every
#              certificate and all n shares, with the same output directory and unchanged files
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
export CACHE=${CACHE:-$here/models/cache}
covergroups=$(grep -oE '[a-z]+:[0-9]+:cov' "$here/cover.sh" | cut -d: -f1)

if [ "${1:-}" = --steps ]; then
  for latch in 1 0; do printf "regfile LATCH_BASED=$latch %s\n" base induction; done
  for name in regfile1 regfile0 pmp core core_reset; do printf "certificate $name.%s\n" base step; done
  echo "pmpchecker is one function of the block, the privilege and the registers"
  printf 'core %s\n' build "assumes only the reset and the scope" "first cycle" induction "build with any model outputs in reset" "first cycle with any model outputs in reset" "steps into and out of reset with any model outputs"
  for g in $covergroups; do echo "covers $g"; done
  exit
fi

[ $# = 3 ] || { echo "usage: check.sh --steps | check.sh <sail-riscv checkout> <output directory> <jobs>"; exit 1; }
for tool in yosys yosys-smtbmc bitwuzla cadical cake_lpr python3; do
  command -v $tool > /dev/null || { echo "check.sh: $tool is not on PATH"; exit 1; }
done
out=$(realpath -m "$2")
export JOBS=$3
cd "$here" || exit 1
mkdir -p "$out"
failed=0
part=${PART:-all}
if [[ "$part" == covers:* ]]; then
  echo "== Covers, share ${part#covers:}: every kind of instruction is reached from reset"
  mkdir -p "$out/core"
  SHARE=${part#covers:} ./cover.sh "$out/core" 7200 || failed=1
  exit $failed
fi
certificate() { # name
  local design cycles=1 only=()
  case $1 in
    regfile[01]) design=regfile/$1 cycles=2 ;;
    pmp) design=pmp/pmp ;;
    core) design=core/refine; export SHARES=${SHARES:-4} DISK=${DISK:-30} HEAP=${HEAP:-4000} ;;      # in one piece CaDiCaL needs almost two hours and writes 51 GB
    core_reset) design=core/reset/refine only=(-r) ;;
    *) echo "check.sh: no certificate $1"; failed=1; return ;;
  esac
  ./certify.sh "${only[@]}" "$out/$design.il" $cycles "$out/cert/$1" || failed=1
}
if [[ "$part" == certificate:* ]]; then certificate "${part#certificate:}"; exit $failed; fi
[[ "$part" == all || "$part" == proof ]] || { echo "check.sh: unknown PART $part"; exit 1; }
rm -rf "$out"/{regfile,pmp,core,cert,mutants}      # so that no step can use an old result
step() { # name, log file, command
  local name=$1 log=$2
  shift 2
  if "$@" > "$log" 2>&1; then echo "PASS $name"; else echo "FAIL $name: see $log"; failed=1; fi
}
# the netlist has exactly two assumptions, and they are asm_reset and asm_scope
assumes() { [ "$(grep -c 'cell \$assume' "$1")" = 2 ] && [ "$(grep -cE 'cell \$assume .*asm_(reset|scope)' "$1")" = 2 ]; }

echo "== The register file that a model replaces in the core proof"
./regfile.sh "$out/regfile" || failed=1
echo "== The PMP checker that a function replaces in the core proof"
./pmp.sh "$out/pmp" || failed=1
echo "== The core refines rv64gc_spec"
mkdir -p "$out/core"
step "core build" "$out/core/build.txt" ./build.sh "$out/core"
step "core assumes only the reset and the scope" "$out/core/assume.txt" assumes "$out/core/refine.il"
step "core first cycle" "$out/core/base.log" yosys-smtbmc -s bitwuzla --presat -t 1 "$out/core/refine.smt2"
step "core induction" "$out/core/induction.log" ./induct.py "$out/core/refine.smt2" -j "$JOBS" -t 3600
# not every output of the cache, TLB, multiplier and FPU models is compared with the RTL while reset is 1, so nothing here may depend on one
mkdir -p "$out/core/reset"
FREE_IN_RESET=1 step "core build with any model outputs in reset" "$out/core/reset/build.txt" ./build.sh "$out/core/reset"
step "core first cycle with any model outputs in reset" "$out/core/reset/base.log" yosys-smtbmc -s bitwuzla --presat -t 1 "$out/core/reset/refine.smt2"
step "core steps into and out of reset with any model outputs" "$out/core/reset/induction.log" ./induct.py "$out/core/reset/refine.smt2" -r -j "$JOBS" -t 3600
if [ "$part" = all ]; then
  echo "== A second solver, with proofs checked by cake_lpr"
  for name in regfile1 regfile0 pmp core_reset core; do certificate $name; done
  echo "== Covers: every kind of instruction is reached from reset"
  ./cover.sh "$out/core" 7200 || failed=1
fi
if [ "${MUTANTS:-0}" = 1 ]; then echo "== Mutants"; ./mutants.sh "$out/mutants" || failed=1; fi

echo "== Assumptions in the proof files"
grep -nE '\bassume\b' *.sv *.svh | grep -vE '^[^:]*:[0-9]*: *//' | sed 's/^/ASSUME /'
echo "== Everything else that is trusted is listed in README.md"
exit $failed
