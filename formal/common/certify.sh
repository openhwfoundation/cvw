#!/usr/bin/env bash
# certify.sh: prove a design by k-induction again with a second solver, and check its proofs with cake_lpr
# usage: certify.sh <design.il> <k> <output prefix>
# Prints CHECKED or FAIL for "certificate <name>.base" and "certificate <name>.step".
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
out=$3
name=$(basename "$out")
part=base
trap 'echo "FAIL certificate $name.$part: stopped at line $LINENO of certify.sh, see $out.*"' ERR
mkdir -p "$(dirname "$out")"
cat > "$out.ys" <<EOF
read_rtlil $1
chformal -cover -remove
dffunmap
techmap
dffunmap
aigmap
opt_clean -purge
write_aiger -ascii -symbols $out.aag
EOF
yosys -q -s "$out.ys" > "$out.yosys.log" 2>&1
python3 "$here/induct.py" "$out.aag" "$2" "$out.base.cnf" "$out.step.cnf"
for part in base step; do
  code=0
  cadical -q --lrat --no-binary "$out.$part.cnf" "$out.$part.lrat" > "$out.$part.log" 2>&1 || code=$?
  if [ "$code" != 20 ]; then
    echo "FAIL certificate $name.$part: cadical exit $code (10 is satisfiable, 20 is unsatisfiable), see $out.$part.log"
    exit 1
  fi
  cake_lpr "$out.$part.cnf" "$out.$part.lrat" > "$out.$part.check" 2>&1 || true
  if ! grep -qx "s VERIFIED UNSAT" "$out.$part.check"; then
    echo "FAIL certificate $name.$part: cake_lpr rejected the proof, see $out.$part.check"
    exit 1
  fi
  rm -f "$out.$part.lrat"
  echo "CHECKED certificate $name.$part"
done
