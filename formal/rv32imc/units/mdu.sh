#!/usr/bin/env bash
# mdu.sh: prove src/mdu/mul.sv and src/mdu/div.sv for 32 bits and IDIV_BITSPERCYCLE = 2
# usage: mdu.sh <output directory> [src directory]
# README.md explains the steps.  Exits 0 only if every step passes.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -euo pipefail
out=$(realpath -m "$1")
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
. "$here/lib.sh"
srcs=$(realpath "${2:-$root/src}")
export out here root srcs limit

g=$srcs/generic
mul="$g/flop/flopenrc.sv $srcs/mdu/mul.sv"
div="$g/flop/flopen.sv $g/mux.sv $g/neg.sv $g/adder.sv $srcs/mdu/divstep.sv $srcs/mdu/div.sv"

echo "== Lemmas on arithmetic"
build ring mul_ring "" "$here/mul_ring.sv"
ladder ring ring_expand:yices,z3
build unique div_unique "" "$here/div_unique.sv"
ladder unique unique_result:cvc5int
covers unique 1
for solver in z3 cvc5; do
  code=0
  [ "$(timeout "$limit" $solver "$here/div_unique.smt2" 2>&1)" = unsat ] || code=1
  report $code "unique on integers ($solver)" "$here/div_unique.smt2"
done

build width udiv_width "" "$here/sdiv_lemma.sv"
ladder width width_:cvc5int
build sdiv sdiv_lemma "" "$here/sdiv_lemma.sv"
ladder sdiv width_:lemma step1_quot:bitwuzla step2_rem:bitwuzla step3_:uf_bitwuzla,uf_yices step4_thm:uf_bitwuzla,uf_yices
covers sdiv 1
build low low_half "" "$here/mdu_lemmas.sv"
ladder low low_same:bitwuzla,yices,z3
build bound quot_bound "" "$here/mdu_lemmas.sv"
ladder bound bound_quot:bitwuzla,yices,z3

echo "== Multiplier"
build mul mul_equiv "" $mul "$here/mul_equiv.sv"
ladder mul step1_load:cvc5,uf_bitwuzla,uf_yices step2_stall:cvc5,uf_bitwuzla,uf_yices step3_terms:bitwuzla,cvc5 step4_thm:bitwuzla,z3 step5_hold:bitwuzla,yices
covers mul 4
for step in step3_terms step4_thm; do certificate mul $step; done
onecase() {
  . "$here/lib.sh"
  build "mul_case$1" mul_case "-G CASE=$1" $2 "$here/mul_product.sv" "$here/mul_ring.sv" "$here/mul_case.sv"
  ladder "mul_case$1" ring_expand:lemma step1_split:yices,cvc5 step2_sum:bitwuzla,yices step3_thm:bitwuzla,yices
  covers "mul_case$1" 1
  exit $failed
}
export -f onecase
seq 0 15 | xargs -P "${JOBS:-4}" -I{} bash -c 'onecase {} "$0"' "$mul" || failed=1

echo "== Divider"
build ghost div_ghost "-D GHOST_PROPERTIES=1" "$here/mul_ring.sv" "$here/div_unique.sv" "$here/div_ghost.sv"
ladder ghost ring_expand:lemma unique_result:lemma step1_unit:bitwuzla,cvc5 step2_:bitwuzla,uf_yices step3_bit:cvc5,z3 \
  step4_start:cvc5,z3 step5_go:cvc5,z3 step6_go:uf_bitwuzla,uf_yices step7_hold:cvc5,z3 step8_product:uf_bitwuzla,uf_yices step9_thm:bitwuzla,cvc5 step10_quotient:bitwuzla,cvc5
covers ghost 20
for step in step1_unit step2_; do certificate ghost $step; done
build div div_equiv "" $div "$here/mdu_result.sv" "$here/mul_product.sv" "$here/div_ghost.sv" "$here/div_equiv.sv"
ladder div inv_:bitwuzla sign_:bitwuzla,yices thm_busy:bitwuzla thm_ends:bitwuzla step10_quotient:lemma thm_result:uf_bitwuzla,uf_yices
covers div 22
for step in inv_ sign_ thm_busy thm_ends; do certificate div $step; done
exit $failed
