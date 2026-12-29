#!/usr/bin/env bash
# regs.sh: prove that FP instructions read and write the FP registers in program order (regs_equiv.sv)
# usage: regs.sh <output directory> [src directory]
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
. "$(dirname "$0")/lib.sh"
mkdir -p "$1"
out=$(realpath "$1")
src=$(realpath "${2:-$root/src}")
# the search for mutants is faster with an arbitrary FMA block, and that only allows more
[ -z "${BMC:-}" ] || { export WITHOUT=fma.sv; any=$here/fma_any.sv; }
if build regs regs_equiv "" "$src" $(rtl "$src") "$here/fp_class.sv" ${any:-} "$here/regs_equiv.sv"; then
  induction regs 1 "${SOLVERS:-bitwuzla,certificate}"
  covers regs 14
fi
exit $failed
