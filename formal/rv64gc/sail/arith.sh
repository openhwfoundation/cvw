#!/usr/bin/env bash
# arith.sh: prove that rv64gc_spec computes what Sail does for each class of integer instructions
# usage: arith.sh <sail-riscv 0.17.1 checkout> <output directory> [jobs]
# CLASSES="itype clz"      run only these classes of ../units/sail/extract.py
# EXPORT=<directory>       use the Sail exports of an earlier run of ../units/int.sh
# UNITS=<directory>        the units proof, ../units by default
# SPEC=<directory>         the specification, ../coreall by default
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -uo pipefail
export PYTHONDONTWRITEBYTECODE=1
mine=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$mine/../../.." && pwd)
here=$(realpath "${UNITS:-$mine/../units}")
spec=$(realpath "${SPEC:-$mine/../coreall}")
model=$(realpath "$1") || exit 1
out=$(realpath -m "$2")
srcs=$root/src
export mine root here spec model out srcs
mkdir -p "$out"

prove() {
  . "$here/lib.sh"
  local class=$1 start=$SECONDS
  export_sail "$class" single || { report 1 "arith $class export" "$out/$class/*.log"; exit 1; }
  build "$class" arith_equiv "-G CLASS=\"$class\"" "$out/$class/spec.sv" "$srcs/ifu/decompress.sv" $(ls "$spec/rv64gc_fpspec.sv" 2> /dev/null) "$spec/rv64gc_spec.sv" "$mine/pmp_free.sv" "$mine/arith_equiv.sv" || exit 1
  step "$class" "" bitwuzla,certificate comb
  covers "$class" 1
  echo "     arith $class: $((SECONDS - start)) s"
  exit $failed
}
export -f prove
printf '%s\n' ${CLASSES:-$(python3 "$here/sail/extract.py" --list arith)} | xargs -P "${3:-2}" -I{} bash -c 'prove {}'
