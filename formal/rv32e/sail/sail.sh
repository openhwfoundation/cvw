#!/usr/bin/env bash
# sail.sh: export the instructions of the official Sail RISC-V model, and samples of what its simulator does, to SystemVerilog
# usage: sail.sh <output directory> <sail-riscv checkout> [jobs]
# Prints PASS or FAIL for "sail configuration", which the unmodified simulator has to accept, and for "sail programs", which runs samples.py
# on it.  For each instruction class it writes spec.sv, wrap.sv and samples.svh, which ../rv32e.sby compares with the specification.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -euo pipefail
out=$(realpath -m "$1")
model=$(realpath "$2")
jobs=${3:-10}
here=$(cd "$(dirname "$0")" && pwd)
export out model here

export_class() {
  set -euo pipefail
  local class=$1 dir=$out/$1
  mkdir -p "$dir"
  python3 "$here/extract.py" "$model" "$dir/model" "$class"
  (cd "$dir/model" && sail --no-warn --strict-var --memo-z3-path "$dir/z3" --config "$here/rv32e.json" \
    --sv --sv-comb --sv-inregs --sv-outregs --sv-no-strings --sv-nomem --sv-no-write-flush \
    --sv-global-prefix sail_globals --sv-toplevel wally_step --Oconstant-fold \
    --sv-output-dir "$dir" -o wallyspec $(cat wally.files)) > "$dir/sail.log" 2>&1
  python3 "$here/wrap.py" "$dir/wallyspec.sv" "$dir"
  cp "$out/samples/$class.svh" "$dir/samples.svh"
}
export -f export_class

failed=0
mkdir -p "$out"
ln -sfn "$(sail --dir)/lib/sv" "$out/lib"
if sail_riscv_sim --config "$here/rv32e.json" --validate-config > "$out/configuration.log" 2>&1; then echo "PASS sail configuration"
else echo "FAIL sail configuration: see $out/configuration.log"; failed=1; fi
if python3 "$here/samples.py" "$here/rv32e.json" "$out/samples" > "$out/samples.log" 2>&1; then echo "PASS sail programs"
else echo "FAIL sail programs: see $out/samples.log"; failed=1; fi

# the list of classes comes from extract.py, so that none is forgotten
classes=$(python3 "$here/extract.py" --classes)
[ "$(wc -w <<< "$classes")" = 10 ]
printf '%s\n' $classes | xargs -P "$jobs" -I{} bash -c 'export_class {}' || failed=1
exit $failed
