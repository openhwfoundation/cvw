#!/usr/bin/env bash
# commit.sh: prove what FP instructions do to the integer registers, fflags, frm, mstatus.FS and memory accesses (commit_equiv.sv)
# usage: commit.sh <output directory> [src directory]
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
. "$(dirname "$0")/lib.sh"
mkdir -p "$1"
out=$(realpath "$1")
src=$(realpath "${2:-$root/src}")
REGFILE=$here/fregfile_any.sv
ieu=$(find "$src/ieu" -name '*.sv' ! -name regfile.sv ! -name controller.sv ! -name bmuctrl.sv | sort | tr '\n' ' ')
# the search for mutants is faster with an arbitrary FMA block, and that only allows more
[ -z "${BMC:-}" ] || { export WITHOUT=fma.sv; any=$here/fma_any.sv; }
if build commit commit_equiv "" "$src" $(rtl "$src") $ieu "$here/regfile_any.sv" "$src/privileged/csru.sv" "$src/privileged/csrsr.sv" "$here/fp_class.sv" ${any:-} "$here/commit_equiv.sv"; then
  induction commit 1 "${SOLVERS:-bitwuzla,certificate}"
  covers commit 14
fi
exit $failed
