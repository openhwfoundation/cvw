#!/usr/bin/env bash
# sail.sh: prove that rv32e_spec.sv agrees with the official Sail RISC-V model
# usage: sail.sh <output directory> <sail-riscv checkout> [jobs]
# Prints PASS or FAIL for "sail <instruction class>".
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -euo pipefail
out=$(realpath -m "$1")
model=$(realpath "$2")
jobs=${3:-10}
here=$(cd "$(dirname "$0")" && pwd)
export out model here

prove() {
  set -euo pipefail
  local class=$1 dir=$out/$1
  trap 'echo "FAIL sail $class: stopped early, see $dir"' ERR
  rm -rf "$dir"
  mkdir -p "$dir"
  python3 "$here/extract.py" "$model" "$dir/model" "$class"
  (cd "$dir/model" && sail --no-warn --strict-var --memo-z3-path "$dir/z3" --config "$here/rv32e.json" \
    --sv --sv-comb --sv-inregs --sv-outregs --sv-no-strings --sv-nomem --sv-no-write-flush \
    --sv-global-prefix sail_globals --sv-toplevel wally_step --Oconstant-fold \
    --sv-output-dir "$dir" -o wallyspec $(cat wally.files)) > "$dir/sail.log" 2>&1
  python3 "$here/wrap.py" "$dir/wallyspec.sv" "$dir"
  cat > "$dir/equiv.ys" <<EOF
read_slang --top sail_equiv -G CLASS="$class" -I $(sail --dir)/lib/sv $dir/spec.sv $dir/wrap.sv $here/../rv32e_spec.sv $here/sail_equiv.sv
hierarchy -check -top sail_equiv
proc
flatten
select -assert-none t:*dlatch* t:*ff*
# before any opt, so that every reader of an undriven in_* signal sees the same arbitrary value
setundef -undriven -anyseq
setundef -anyseq
chformal -lower
opt -full
# opt can leave undefined bits, which write_smt2 would read as 0; make them arbitrary too
setundef -undriven -anyseq
setundef -anyseq
opt_clean
check -assert
write_rtlil $dir/equiv.il
dffunmap
write_smt2 -wires $dir/equiv.smt2
EOF
  yosys -q -m slang -s "$dir/equiv.ys" > "$dir/yosys.log" 2>&1
  yosys-smtbmc -s bitwuzla --presat -t 1 --dump-vcd "$dir/bug.vcd" "$dir/equiv.smt2" > "$dir/prove.log" 2>&1 || true
  yosys-smtbmc -s bitwuzla -c -t 1 "$dir/equiv.smt2" > "$dir/cover.log" 2>&1 || true
  if grep -q "Status: PASSED" "$dir/prove.log" && grep -q "Status: PASSED" "$dir/cover.log"; then
    echo "PASS sail $class"
  else
    echo "FAIL sail $class: see $dir"
    exit 1
  fi
}
export -f prove

# the list of classes comes from extract.py, so that none is forgotten
classes=$(python3 "$here/extract.py" --classes)
[ "$(wc -w <<< "$classes")" = 10 ]
printf '%s\n' $classes | xargs -P "$jobs" -I{} bash -c 'prove {}'
