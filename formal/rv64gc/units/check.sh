#!/usr/bin/env bash
# check.sh: run every proof about the units of rv64gc from source, and print what they assume
# usage: check.sh --steps | check.sh <sail-riscv 0.17.1 checkout> <output directory> <jobs>
# MUTANTS=1    also check that changes to the RTL are caught
# Follows the contract in formal/README.md.  CONTRACT.md says what the parts prove.  LIMIT is the time limit in seconds of each solver run.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
if [ "${1:-}" = --steps ]; then cat "$here/steps.txt"; exit; fi

[ $# = 3 ] || { echo "usage: check.sh --steps | check.sh <sail-riscv 0.17.1 checkout> <output directory> <jobs>"; exit 1; }
for tool in yosys yosys-smtbmc bitwuzla yices-smt2 z3 cvc5 sail cadical cake_lpr python3; do
  command -v $tool > /dev/null || { echo "check.sh: $tool is not on PATH"; exit 1; }
done
model=$(realpath "$1") || exit 1
[ -f "$model/model/extensions/C/zca_insts.sail" ] || { echo "check.sh: $model is not a sail-riscv checkout"; exit 1; }
out=$(realpath -m "$2")
jobs=$3
rm -rf "$out"/{enabled,mul,int,decompress,idiv,mutants}    # so that no step can use an old result
mkdir -p "$out"
# Settings that would leave something out or use something again
unset EXPORT CLASSES PARTS MUTANT MUTANT_STEP REUSE SAILFLAGS
export PYTHONDONTWRITEBYTECODE=1
failed=0

part() { # name, command
  local name=$1 start=$SECONDS
  shift
  echo "######## $name"
  "$@" || { echo "The part $name failed"; failed=1; }
  echo "######## $name took $((SECONDS - start)) s"
}
part "extensions that are enabled" "$here/enabled.sh" "$model" "$out/enabled"
part multiplier "$here/mul.sh" "$model" "$out/mul" "$jobs"
part integer "$here/int.sh" "$model" "$out/int" "$jobs"
part decompressor "$here/decompress.sh" "$model" "$out/decompress" "$jobs"
part divider "$here/idiv.sh" "$model" "$out/idiv"
if [ "${MUTANTS:-0}" = 1 ]; then
  mkdir -p "$out/exports"
  cp -r "$out"/{int,decompress,idiv,mul}/*/ "$out/exports/" 2> /dev/null
  part mutants "$here/mutants.sh" "$out/mutants" "$out/exports"
fi

echo "== Assumptions in the proof files"
(cd "$here" && grep -nE 'assume *\(' ./*.sv | sed 's/^\.\//ASSUME /')
if [ $failed = 0 ]; then echo "ALL STEPS PASSED"; else echo "SOME STEPS FAILED"; fi
exit $failed
