#!/usr/bin/env bash
# check.sh: run the three parts of the rv32imc proof from source, and print what they assume
# usage: check.sh --steps | check.sh <sail-riscv 0.17.1 checkout> <output directory> <jobs>
# MUTANTS=1    also check that changes to the specification and to the RTL are caught, which takes hours
# Follows the contract in formal/README.md.  README.md says what the three parts prove together.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
if [ "${1:-}" = --steps ]; then cat "$here/steps.txt"; exit; fi

[ $# = 3 ] || { echo "usage: check.sh --steps | check.sh <sail-riscv 0.17.1 checkout> <output directory> <jobs>"; exit 1; }
for tool in yosys yosys-smtbmc bitwuzla yices-smt2 z3 cvc5 sail sail_riscv_sim cadical cake_lpr python3; do
  command -v $tool > /dev/null || { echo "check.sh: $tool is not on PATH"; exit 1; }
done
sail=$(realpath "$1")
out=$(realpath -m "$2")
jobs=$3
mkdir -p "$out"
rm -rf "$out"/{core,units,unit-mutants,sail}    # so that no step can use an old result
# Settings of the parts that would leave something out or use something again
unset ONLY REUSE EXPORT CLASSES SOLVER DEFINES DEFS GROUPS_ LIMIT
export MUTANTS=${MUTANTS:-0} PYTHONDONTWRITEBYTECODE=1
failed=0

part() { # name, command
  local name=$1 start=$SECONDS
  shift
  echo "######## $name"
  "$@" || { echo "The part $name failed"; failed=1; }
  echo "######## $name took $((SECONDS - start)) s"
}
inputs() {
  (cd "$here/../.." && find src config/rv32imc config/shared formal -type f -not -path '*/work/*' -not -name '*.md' -print0 | sort -z | xargs -0 sha256sum
   cd "$sail/model" && find . -name '*.sail*' -type f -print0 | sort -z | xargs -0 sha256sum) | sha256sum
}

before=$(inputs)
part core "$here/core/check.sh" "$out/core" "$jobs"
part units "$here/units/check.sh" "$sail" "$out/units" "$jobs"
[ "$MUTANTS" != 1 ] || part unit-mutants "$here/units/mutants.sh" "$out/unit-mutants" "$out/units/sail"
part sail "$here/sail/check.sh" "$sail/model" "$out/sail" "$jobs"
if [ "$(inputs)" = "$before" ]; then echo "PASS inputs did not change during the run"; else echo "FAIL inputs did not change during the run: they did"; failed=1; fi

echo "== Assumptions in the elaborated designs"
"$here/../common/assumptions.py" "$here/assumptions.txt" "$out" > "$out/assumptions.log"
if [ $? = 0 ]; then echo "PASS assumptions"; else echo "FAIL assumptions: see $out/assumptions.log"; failed=1; fi
grep -E '^(ASSUME|unexpected|.*Error)' "$out/assumptions.log"
echo "== Everything else that is trusted is listed in README.md"
if [ $failed = 0 ]; then echo "ALL STEPS PASSED"; else echo "SOME STEPS FAILED"; fi
exit $failed
