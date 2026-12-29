#!/usr/bin/env bash
# check.sh: check that the rv64gc proofs fit together: ledger, order, small models
# usage: check.sh --steps | check.sh <sail-riscv checkout> <output directory> <jobs>
# Follows the contract in formal/README.md.  No step here compares with Sail, so the first argument is not used.
# It reads the outputs of the other proofs, listed in dirs.txt, and does not run them again.   DIRS=<file>  use another list
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)

if [ "${1:-}" = --steps ]; then
  "$here/order.sh" --steps
  "$here/models.sh" --steps
  "$here/translation.sh" --steps
  "$here/alias.sh" --steps
  "$here/pmp_on.sh" --steps
  "$here/small.sh" --steps
  "$here/spec_on.sh" --steps
  "$here/in_reset.sh" --steps
  "$here/any.py" --steps
  "$here/outputs.py" --steps
  "$here/glue.py" --steps
  printf '%s\n' "ledger: every module that stands for RTL has an entry" "ledger: every assumption has an entry" "ledger: no circle" "ledger: models and specifications are the same files everywhere"
  exit
fi

[ $# = 3 ] || { echo "usage: check.sh --steps | check.sh <sail-riscv checkout> <output directory> <jobs>"; exit 1; }
for tool in yosys yosys-smtbmc bitwuzla z3 cadical cake_lpr python3; do
  command -v $tool > /dev/null || { echo "check.sh: $tool is not on PATH"; exit 1; }
done
out=$(realpath -m "$2")
cd "$here" || exit 1
mkdir -p "$out"
rm -rf "$out"/{order,models,translation,alias,pmp_on,small,spec_on,in_reset,any,outputs,glue,result}
mkdir -p "$out/result"
export PYTHONDONTWRITEBYTECODE=1
awk -v out="$out" '$1 == "join" { sub(/.*\//, out "/", $2) } { print }' "${DIRS:-dirs.txt}" > "$out/dirs.txt"
place() { awk -v p="$1" -v f="$2" '$1 == p { print $f; exit }' "$out/dirs.txt"; }     # the first line of a proof: field 2 is its output, field 4 its sources
core=$(place coreall 4)
mmu=$(place mmu 4)
failed=0
step() { # name, log, command
  local name=$1 log=$2
  shift 2
  if "$@" > "$log" 2>&1; then echo "PASS $name"; else echo "FAIL $name: see $log"; failed=1; fi
}

echo "== No two proofs assume each other within one cycle"
./order.sh "$out/dirs.txt" "$out/order" || failed=1
echo "== The small models of the core proof"
./models.sh "$core" "$out/models" || failed=1
echo "== The translations that the core uses can be wrong, and stores that the cache model does not see"
./translation.sh "$core" "$(place cache 4)" "$mmu" "$(place fpu 4)" "$out/translation" || failed=1
./alias.sh "$(place mmu 2)/lsu/lsu_walk.smt2" "$out/alias" || failed=1
echo "== The other modules that stand for RTL"
./pmp_on.sh "$core" "$mmu" "$out/pmp_on" || failed=1
./small.sh "$(place fpu 4)" "$(place units 4)" "$(dirname "$(place units 2)")" "$(place sail 4)" "$mmu" "$out/small" "$core" || failed=1
./spec_on.sh "$core" "$mmu" "$out/spec_on" || failed=1
./in_reset.sh "$out/order" "$out/in_reset" "$mmu" "$(place mmu 2)/pmp_any" || failed=1
python3 any.py "$out/dirs.txt" "$out/any" || failed=1
python3 outputs.py "$out/dirs.txt" outputs.txt "$out/outputs" || failed=1
python3 glue.py "$(place coreall 2)/refine.smt2" "$(place fpu 2)/model/model/design.smt2" "$(place mmu 2)/lsu/lsu_walk.smt2" "$(place mmu 2)/wally_pma/pma_equiv/pma_equiv.smt2" "$out/glue" || failed=1
echo "== The ledger"
step "ledger: every module that stands for RTL has an entry" "$out/result/stands" python3 stands.py "$out/dirs.txt" ledger.txt stands.txt
step "ledger: every assumption has an entry" "$out/result/ledger" python3 collect.py "$out/dirs.txt" ledger.txt
step "ledger: no circle" "$out/result/circle" python3 order.py "$out/dirs.txt" ledger.txt order.txt
step "ledger: models and specifications are the same files everywhere" "$out/result/same" python3 same.py "$out/dirs.txt"
grep '^OPEN' "$out/result/stands"
grep -E '^(OPEN|PAPER|MISMATCH|class)' "$out/result/ledger"
old=$(grep -c '^OLD' "$out/result/ledger")
[ "$old" = 0 ] || echo "NOTE $old designs are older than a source file: see $out/result/ledger"
echo "== Assumptions of the proofs of this directory; the ledger has them and all others"
grep -nE '\bassume\b' ./*.sv | sed 's/^\.\///' | grep -vE '^[^:]*:[0-9]*: *//' | sed 's/^/ASSUME /'
if [ $failed = 1 ]; then echo "SOME STEPS FAILED"; exit 1; fi
echo "ALL STEPS PASSED"
