#!/usr/bin/env bash
# mul.sh: prove src/mdu/mul.sv for 64 bits: the product, and the cycle in which it takes the operands
#   and that MUL, MULH, MULHSU, MULHU and MULW of the official Sail model write that product
# usage: mul.sh <sail-riscv 0.17.1 checkout> <output directory> [jobs] [src directory]
# The property files are those of ../../rv32imc/units, with XLEN = 64.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
model=$(realpath "$1") || exit 1
out=$(realpath -m "$2")
jobs=${3:-4}
srcs=$(realpath "${4:-$root/src}")
export PYTHONDONTWRITEBYTECODE=1
small=$root/formal/rv32imc/units
export here root model out srcs small
. "$here/lib.sh"

build ring mul_ring "-G W=128" "$small/mul_ring.sv" && step ring ring_expand yices,z3 comb
if build timing mul_equiv "-G XLEN=64" "$srcs/generic/flop/flopenrc.sv" "$srcs/mdu/mul.sv" "$small/mul_equiv.sv"; then
  step timing step1_load uf_bitwuzla,uf_yices ind
  step timing step2_stall uf_bitwuzla,uf_yices ind step1_load
  step timing step3_terms bitwuzla,certificate ind step1_load step2_stall
  step timing step4_thm bitwuzla,certificate ind step1_load step2_stall step3_terms
  step timing step5_hold bitwuzla,yices ind step1_load step2_stall step3_terms step4_thm
  covers timing 4
fi
if build mdu mdu_equiv "" "$srcs"/generic/flop/*.sv "$srcs/mdu/mdu.sv" "$here/mul_result.sv" "$here/mdu_equiv.sv"; then
  step mdu step1_ certificate ind
  step mdu step2_ certificate ind step1_
  step mdu step3_ certificate ind step1_ step2_
  step mdu busy certificate comb
  covers mdu 4
fi
if ! export_sail mul single; then report 1 "mul export" "$out/mul/*.log"
else
  # export_sail uses $out/mul, which holds the timing proof, so that proof is in $out/timing
  if build sailmul mul_sail "" "$out/mul/spec.sv" "$small/mul_product.sv" "$here/mul_result.sv" "$here/mul_sail.sv"; then
    step sailmul low_ bitwuzla,yices comb
    step sailmul eq_ ufr_bitwuzla,ufr_z3 comb low_     # ufr_: Sail multiplies with 256 bits
    sail_asserts sailmul
    covers sailmul 1
  fi
fi
onecase() {
  . "$here/lib.sh"
  build "case$1" mul_case "-G XLEN=64 -G CASE=$1" "$srcs/generic/flop/flopenrc.sv" "$srcs/mdu/mul.sv" "$small/mul_product.sv" "$small/mul_ring.sv" "$small/mul_case.sv" || exit 1
  step "case$1" step1_split yices,cvc5 comb ring_expand
  step "case$1" step2_sum bitwuzla,yices comb ring_expand step1_split
  step "case$1" step3_thm bitwuzla,yices comb ring_expand step1_split step2_sum
  covers "case$1" 1
  exit $failed
}
export -f onecase
seq 0 15 | xargs -P "$jobs" -I{} bash -c 'onecase {}' || failed=1
exit $failed
