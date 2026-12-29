#!/usr/bin/env bash
# int.sh: prove the integer instructions of src/ieu against the official Sail model, from the instruction word to the result
# usage: int.sh <sail-riscv 0.17.1 checkout> <output directory> [jobs] [src directory]
# CLASSES="itype clmul"   run only these classes of sail/extract.py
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
  local class=$1 start=$SECONDS files
  files=$(ls "$srcs"/ieu/*.sv "$srcs"/ieu/*/*.sv "$srcs"/generic/*.sv "$srcs"/generic/flop/*.sv | grep -v ieu/regfile.sv)
  export_sail "$class" single || { report 1 "$class export" "$out/$class/*.log"; exit 1; }
  local exported=$((SECONDS - start))
  build "$class" int_equiv "--allow-genblk-reference -G CLASS=\"$class\"" "$out/$class/spec.sv" $files "$here/regfile_any.sv" "$here/int_equiv.sv" || exit 1
  step "$class" step1_ certificate ind
  step "$class" step2_ certificate comb step1_
  step "$class" step3_ certificate comb step1_
  step "$class" step4_ "$(solvers "$class")" comb step1_
  case $class in clmul* | xperm* | aes* | sha*) step "$class" step5_ bitwuzla,certificate comb step1_ ;; esac
  sail_asserts "$class" step1_
  covers "$class" 3
  echo "     $class: Sail export $exported s, everything $((SECONDS - start)) s"
  exit $failed
}
solvers() {
  case $1 in
    aeskey | aesdec) echo certificate ;; # too hard for bitwuzla
    *) echo bitwuzla,certificate ;;
  esac
}
export -f prove solvers
. "$here/lib.sh"
if [ -z "${CLASSES:-}" ] && build free aes_free "" "$srcs"/generic/mux.sv "$srcs"/ieu/aes/*.sv "$srcs"/ieu/kmu/zknde64.sv "$here/aes_free.sv"; then
  step free free_ bitwuzla,certificate comb
  covers free 1
fi
printf '%s\n' ${CLASSES:-$(python3 "$here/sail/extract.py" --list arith)} | xargs -P "$jobs" -I{} bash -c 'prove {}' || failed=1
exit $failed
