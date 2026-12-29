#!/usr/bin/env bash
# single.sh: prove that one instruction alone in the FPU does what the official Sail clause says.
# FROUND is the exception: Sail calls softfloat for it, so its reference is fround_spec.sv, a transcription of the definition.
# usage: single.sh <sail-riscv 0.17.1 checkout> <output directory> [src directory] [instructions...]
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
. "$(dirname "$0")/lib.sh"
model=$(realpath "$1")
mkdir -p "$2"
out=$(realpath "$2")
src=$(realpath "${3:-$root/src}")
shift; shift; shift || true
[ $# -gt 0 ] || set -- FMV_X_H FMV_H_X FMV_X_W FMV_W_X FMV_X_D FMV_D_X FLI_H FLI_S FLI_D FCVTMOD_W_D LOAD_FP STORE_FP FROUND
export PYTHONDONTWRITEBYTECODE=1
REGFILE=$here/fregfile_any.sv      # all registers read as reset to 0 otherwise

for op in "$@"; do
  mkdir -p "$out/$op"
  if [ $op = FROUND ]; then
    cp "$here/fround_spec.sv" "$out/$op/spec.sv"
    : > "$out/$op/wrap.sv"
  elif [ ! -s "$out/$op/spec.sv" ] || [ -z "${KEEP:-}" ]; then
    if ! { python3 "$here/sail/extract.py" "$model" "$out/$op/model" "$op" && cd "$out/$op/model" &&
      sail --no-warn --strict-var --memo-z3-path "$out/$op/z3" --sv --sv-comb --sv-inregs --sv-outregs --sv-no-strings --sv-nomem --sv-no-write-flush \
        --sv-global-prefix sail_globals --sv-toplevel fp_step --sv-specialize 8 --Oconstant-fold --sv-output-dir "$out/$op" -o fpspec $(cat files.txt) &&
      python3 "$here/sail/wrap.py" "$out/$op/fpspec.sv" "$out/$op"; } > "$out/$op/sail.log" 2>&1; then
      report 1 "$op export" "$out/$op/sail.log"
      continue
    fi
    cd "$here" || exit 1
  fi
  opts="-I $(sail --dir)/lib/sv"
  [[ $op != FCVTMOD_W_D && $op != FROUND ]] || opts="$opts -D HASFLAGS"
  if build "$op" single_equiv "$opts" "$src" $(rtl "$src") "$src/lsu/subwordread.sv" "$out/$op/spec.sv" "$out/$op/wrap.sv" "$here/single_equiv.sv"; then
    bounded "$op" 6 bitwuzla,certificate
    covers "$op" 6
  fi
done
exit $failed
