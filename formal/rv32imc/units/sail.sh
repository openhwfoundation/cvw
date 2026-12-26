#!/usr/bin/env bash
# sail.sh: prove src/ifu/decompress.sv and mdu_result.sv against the official Sail model
# usage: sail.sh <output directory> <sail-riscv 0.17.1 checkout> [jobs] [src directory]
# Set CLASSES to run only some of the classes of extract.py.  Set EXPORT to an output directory of an earlier run to use its generated files (*/wallyspec.sv) again.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -euo pipefail
out=$(realpath -m "$1")
model=$(realpath "$2")
jobs=${3:-5}
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
. "$here/lib.sh"
srcs=$(realpath "${4:-$root/src}")
export out model here root srcs limit EXPORT="${EXPORT:-}"

prove() {
  . "$here/lib.sh"
  srcs=$3
  local class=$1 dir=$out/sail_$1 top=decompress_equiv kind=pair files="$srcs/ifu/decompress.sv $here/decompress_equiv.sv"
  if [ "$class" = mul ] || [ "$class" = div ]; then
    top=mdu_sail kind=single files="$here/mul_product.sv $here/mdu_result.sv $here/mdu_lemmas.sv $here/mdu_sail.sv"
  fi
  rm -rf "$dir"
  mkdir -p "$dir"
  if [ -n "$EXPORT" ]; then
    cp "$EXPORT/sail_$class/wallyspec.sv" "$dir/"
  else
    python3 "$here/sail/extract.py" "$model" "$dir/model" "$class"
    (cd "$dir/model" && sail --no-warn --strict-var --memo-z3-path "$dir/z3" --config rv32imc.json \
      --sv --sv-comb --sv-inregs --sv-outregs --sv-no-strings --sv-nomem --sv-no-write-flush \
      --sv-global-prefix sail_globals --sv-toplevel wally_step --Oconstant-fold \
      --sv-output-dir "$dir" -o wallyspec $(cat wally.files)) > "$dir/sail.log" 2>&1 || { report 1 "sail $class export" "$dir/sail.log"; exit 1; }
  fi
  python3 "$here/sail/wrap.py" "$dir/wallyspec.sv" "$dir" $kind > "$dir/wrap.log"
  cat > "$dir/build.ys" <<EOF
read_slang --top $top -G CLASS="$class" -I $root/config/rv32imc -I $root/config/shared -I $(sail --dir)/lib/sv $srcs/cvw.sv $dir/spec.sv $files
hierarchy -check -top $top
proc
flatten
select -assert-none t:*dlatch* t:*ff*
# before any other pass, so that every reader of an undriven in_* signal sees the same arbitrary value
setundef -undriven -anyseq
setundef -anyseq
opt_clean -purge
chformal -lower
opt -full
# opt can leave undefined bits, which write_smt2 would read as 0; make them arbitrary too
setundef -undriven -anyseq
setundef -anyseq
opt_clean
check -assert
write_rtlil $dir/design.il
dffunmap
write_smt2 -wires $dir/design.smt2
EOF
  yosys -q -m slang -l "$dir/build.log" "$dir/build.ys" > "$dir/build.out" 2>&1 || { report 1 "sail $class build" "$dir/build.out"; exit 1; }
  ladder "sail_$class" $2
  [ $kind = single ] || certificate "sail_$class" all
  covers "sail_$class" 1
  exit $failed
}
export -f prove

steps() { # the steps for a class: only the arithmetic classes need their own solver
  case $1 in
    mul) echo low_same:lemma bound_quot:lemma all:uf_bitwuzla,uf_yices ;;
    div) echo low_same:lemma bound_quot:lemma all:uf_bitwuzla,uf_z3 ;;
    move) echo all:bitwuzla ;;           # yices does not finish; the certificate is the second opinion
    *)   echo all:bitwuzla,yices ;;
  esac
}
export -f steps
classes=${CLASSES:-$(python3 "$here/sail/extract.py" --list)}
printf '%s\n' $classes | xargs -P "$jobs" -I{} bash -c 'prove {} "$(steps {})" "$0"' "$srcs" || failed=1
exit $failed
