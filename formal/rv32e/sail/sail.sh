#!/usr/bin/env bash
# sail.sh: prove that rv32e_spec.sv agrees with the official Sail RISC-V model
# usage: sail.sh <output directory> <sail-riscv checkout> [jobs]
# Prints PASS or FAIL for "sail configuration", which the unmodified simulator has to accept, "sail programs", which runs samples.py
# on it, and for each instruction class "sail <class>" and "sail samples <class>".
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -euo pipefail
out=$(realpath -m "$1")
model=$(realpath "$2")
jobs=${3:-10}
here=$(cd "$(dirname "$0")" && pwd)
export out model here

prove() {
  set -euo pipefail
  local class=$1 dir=$out/$1 failed=0
  trap 'echo "FAIL sail $class: stopped early, see $dir"' ERR
  rm -rf "$dir"
  mkdir -p "$dir"
  python3 "$here/extract.py" "$model" "$dir/model" "$class"
  (cd "$dir/model" && sail --no-warn --strict-var --memo-z3-path "$dir/z3" --config "$here/rv32e.json" \
    --sv --sv-comb --sv-inregs --sv-outregs --sv-no-strings --sv-nomem --sv-no-write-flush \
    --sv-global-prefix sail_globals --sv-toplevel wally_step --Oconstant-fold \
    --sv-output-dir "$dir" -o wallyspec $(cat wally.files)) > "$dir/sail.log" 2>&1
  python3 "$here/wrap.py" "$dir/wallyspec.sv" "$dir"
  elaborate equiv sail_equiv "-G CLASS=\"$class\" $here/../rv32e_spec.sv $here/sail_equiv.sv"
  yosys-smtbmc -s bitwuzla --presat -t 1 --dump-vcd "$dir/bug.vcd" "$dir/equiv.smt2" > "$dir/prove.log" 2>&1 || true
  yosys-smtbmc -s bitwuzla -c -t 1 "$dir/equiv.smt2" > "$dir/cover.log" 2>&1 || true
  report "sail $class" "$dir/prove.log" "$dir/cover.log"
  cp "$out/samples/$class.svh" "$dir/samples.svh"
  elaborate samples samples_equiv "$here/samples_equiv.sv"
  yosys-smtbmc -s bitwuzla --presat -t 1 "$dir/samples.smt2" > "$dir/samples.log" 2>&1 || true
  yosys-smtbmc -s bitwuzla -c -t 1 "$dir/samples.smt2" > "$dir/samples.cover.log" 2>&1 || true
  report "sail samples $class" "$dir/samples.log" "$dir/samples.cover.log"
  exit $failed
}

# elaborate <name> <top> <slang options and files>: the Sail side of $dir with a property file, in $dir/<name>.il and .smt2
elaborate() {
  cat > "$dir/$1.ys" <<EOF
read_slang --top $2 -I $dir -I $(sail --dir)/lib/sv $dir/spec.sv $dir/wrap.sv $3
hierarchy -check -top $2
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
write_rtlil $dir/$1.il
dffunmap
write_smt2 -wires $dir/$1.smt2
EOF
  yosys -q -m slang -s "$dir/$1.ys" > "$dir/$1.yosys.log" 2>&1
}

report() { # name, logs that have to say PASSED
  local name=$1
  shift
  if [ "$(grep -l "Status: PASSED" "$@" | wc -l)" = $# ]; then echo "PASS $name"; else echo "FAIL $name: see $*"; failed=1; fi
}
export -f prove elaborate report

failed=0
mkdir -p "$out"
if sail_riscv_sim --config "$here/rv32e.json" --validate-config > "$out/configuration.log" 2>&1; then echo "PASS sail configuration"
else echo "FAIL sail configuration: see $out/configuration.log"; failed=1; fi
if python3 "$here/samples.py" "$here/rv32e.json" "$out/samples" > "$out/samples.log" 2>&1; then echo "PASS sail programs"
else echo "FAIL sail programs: see $out/samples.log"; failed=1; fi

# the list of classes comes from extract.py, so that none is forgotten
classes=$(python3 "$here/extract.py" --classes)
[ "$(wc -w <<< "$classes")" = 10 ]
printf '%s\n' $classes | xargs -P "$jobs" -I{} bash -c 'prove {}' || failed=1
exit $failed
