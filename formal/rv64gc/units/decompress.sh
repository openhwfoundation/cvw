#!/usr/bin/env bash
# decompress.sh: prove src/ifu/decompress.sv for RV64 with Zca, Zcb and Zcd against the official Sail model
# usage: decompress.sh <sail-riscv 0.17.1 checkout> <output directory> [jobs] [src directory]
# CLASSES="load fp"       run only these compressed classes of sail/extract.py
# EXPORT=<directory>      use the Sail exports of an earlier run
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -uo pipefail
export PYTHONDONTWRITEBYTECODE=1
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
model=$(realpath "$1") || exit 1
out=$(realpath -m "$2")
jobs=${3:-4}
srcs=$(realpath "${4:-$root/src}")
export here root model out srcs
mkdir -p "$out"

prove() {
  . "$here/lib.sh"
  local class=$1 start=$SECONDS
  export_sail "$class" pair || { report 1 "$class export" "$out/$class/*.log"; exit 1; }
  build "$class" decompress_equiv "-G CLASS=\"$class\"" "$out/$class/spec.sv" "$srcs/ifu/decompress.sv" "$here/decompress_equiv.sv" || exit 1
  step "$class" eq_ bitwuzla,certificate comb
  sail_asserts "$class"
  covers "$class" 1
  echo "     $class: $((SECONDS - start)) s"
  exit $failed
}
export -f prove
printf '%s\n' ${CLASSES:-$(python3 "$here/sail/extract.py" --list compressed)} | xargs -P "$jobs" -I{} bash -c 'prove {}'
