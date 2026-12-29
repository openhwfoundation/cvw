#!/usr/bin/env bash
# idiv.sh: prove integer divide and remainder in src/fpu/fdivsqrt: the results, the W forms, the special cases and the timing,
#   and that DIV, DIVU, REM, REMU and their W forms of the official Sail model write these results
# usage: idiv.sh <sail-riscv 0.17.1 checkout> <output directory> [src directory]
# EXPORT=<directory>      use the Sail exports of an earlier run
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -uo pipefail
export PYTHONDONTWRITEBYTECODE=1
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
model=$(realpath "$1") || exit 1
out=$(realpath -m "$2")
srcs=$(realpath "${3:-$root/src}")
small=$root/formal/rv32imc/units
f=$srcs/fpu/fdivsqrt
. "$here/lib.sh"
parts=" ${PARTS:-lemmas digit start divide fpu sail} "      # run only some of the parts

if [[ $parts == *" lemmas "* ]]; then            # facts about whole numbers, for all values
  build facts mul_facts "" "$here/idiv_final.sv" && step facts ring_ yices,z3 comb
  build power mul_power "" "$here/idiv_final.sv" && step power power_thm bitwuzla,yices comb
  build times mul_digit "" "$here/idiv_final.sv" && step times scale_ yices,z3,bitwuzla comb
  build chain eqn_digit "" "$here/idiv_final.sv" && step chain chain_ yices,z3 comb
  for k in 0 1 2 3 4 5 6 7 8; do build "linear$k" eqn_step "-G K=$k" "$here/idiv_final.sv" && step "linear$k" linear bitwuzla,yices,z3 comb; done
  build def div_def "" "$here/idiv_final.sv" && step def def_div cvc5int comb
  if build unique quot_rem "" "$here/idiv_final.sv"; then
    step unique u0_ ufr_bitwuzla,ufr_yices comb
    step unique u1_ uf_bitwuzla,uf_yices comb def_div u0_
    step unique u2_ bitwuzla,yices comb
    step unique u3_ ufr_bitwuzla,ufr_yices comb
    step unique unique_result uf_bitwuzla,uf_yices comb def_div ring_ u0_ u1_ u2_ u3_
    covers unique 1
  fi
  if build final idiv_final "" "$here/idiv_final.sv"; then
    step final f1_ uf_bitwuzla,uf_yices comb ring_ power_
    step final f3_ uf_bitwuzla,uf_yices comb ring_ power_
    step final f2_ uf_bitwuzla,uf_yices comb f1_
    step final f4_ uf_bitwuzla,uf_yices comb f1_ f2_ f3_
    step final f5_ ufr_bitwuzla,ufr_yices comb
    step final f6_ uf_bitwuzla,uf_yices comb f1_ f2_ f3_ f4_
    step final f7_ uf_bitwuzla,uf_yices comb unique_result f1_ f2_ f3_ f4_ f5_ f6_
    covers final 1
  fi
fi

if [[ $parts == *" digit "* ]] &&                # one radix-4 digit
   build stage srt_stage "" "$f/fdivsqrtstage4.sv" "$f/fdivsqrtuslc4cmp.sv" "$f/fdivsqrtfgen4.sv" "$f/fdivsqrtuotfc4.sv" "$srcs/generic/csa.sv" "$here/srt_step.sv" "$here/srt_stage.sv"; then
  step stage digit bitwuzla,certificate comb
  step stage est_range bitwuzla,certificate comb digit
  step stage sel_range bitwuzla,certificate comb digit est_range
  step stage thm_ bitwuzla,certificate comb digit est_range sel_range
  covers stage 1
fi

if [[ $parts == *" start "* ]] &&                # the operands are aligned
   build pre idiv_pre "" "$f"/*.sv "$srcs"/generic/*.sv "$srcs"/generic/flop/*.sv "$here/idiv_start.sv" "$here/idiv_pre.sv"; then
  step pre s_ bitwuzla,certificate comb
  covers pre 1
fi

if [[ $parts == *" divide "* ]] &&               # the whole divider
   build idiv idiv_equiv "" "$f"/*.sv "$srcs"/generic/*.sv "$srcs"/generic/flop/*.sv "$small/mul_product.sv" "$small/mdu_result.sv" \
     "$here/srt_step.sv" "$here/idiv_start.sv" "$here/idiv_final.sv" "$here/idiv_result.sv" "$here/idiv_equiv.sv"; then
  step idiv ctl_ bitwuzla,certificate ind s_
  split idiv inv_ "inv_low inv_uhigh inv_end inv_c inv_usize inv_u inv_range" bitwuzla,certificate s_ ctl_ digit thm_step thm_range thm_low thm_first thm_u thm_c
  step idiv eq0_ bitwuzla,yices comb ctl_ inv_uhigh
  step idiv eq1_ uf_bitwuzla,uf_yices comb ctl_ inv_ ring_ scale_
  step idiv eq2_ bitwuzla,certificate comb ctl_ inv_
  step idiv eq3_ uf_bitwuzla,uf_yices comb ctl_ inv_ ring_ power_ eq2_
  step idiv dig1_ bitwuzla,certificate comb ctl_ inv_ digit thm_step thm_range
  step idiv dig2_ bitwuzla,certificate comb dig1_
  step idiv dig3_ yices,certificate comb dig2_ chain_
  step idiv eq4_ uf_bitwuzla,uf_yices comb eq1_ dig3_
  step idiv stp1_ uf_bitwuzla,uf_yices comb eq3_
  step idiv stp2_ uf_yices,free_certificate comb eq4_ stp1_
  step idiv stp3_ uf_bitwuzla,uf_yices comb
  step idiv eq5_ uf_bitwuzla,uf_yices comb stp2_ stp3_ linear
  split idiv eqn_ eqn_sum uf_bitwuzla,uf_yices ctl_ inv_ eq0_ eq5_
  step idiv end0_ ufr_bitwuzla,ufr_yices comb
  step idiv end1_ bitwuzla,certificate comb ctl_ inv_
  step idiv end2_ uf_bitwuzla,uf_yices comb ctl_ inv_ ring_ power_ end1_
  step idiv end3_ bitwuzla,certificate comb ctl_ inv_
  step idiv end4_ uf_bitwuzla,uf_yices comb ctl_ inv_ eqn_ end0_ end1_ end2_ end3_
  step idiv end5_ ufr_bitwuzla,ufr_yices comb
  step idiv end6_ uf_bitwuzla,uf_yices comb ctl_ inv_ ring_ power_ end1_ end3_ end4_ end5_ f7_
  step idiv end7_ bitwuzla,certificate comb ctl_ inv_ end1_ end3_ end6_
  step idiv thm_result uf_bitwuzla,uf_yices comb ctl_ inv_ end4_ end6_ end7_ f7_ unique_result
  step idiv time_ bitwuzla,certificate ind ctl_
  covers idiv 14
fi

if [[ $parts == *" fpu "* ]]; then               # how the FPU, the decoder and the hazard unit use it
  files=$(ls "$srcs"/ieu/*.sv "$srcs"/ieu/*/*.sv "$srcs"/generic/*.sv "$srcs"/generic/flop/*.sv "$srcs"/fpu/*.sv "$srcs"/fpu/*/*.sv | grep -v fpu/fregfile.sv)
  if build fpu idiv_fpu "" $files "$srcs/hazard/hazard.sv" "$here/fregfile_any.sv" "$here/idiv_fpu.sv"; then
    step fpu hz_ bitwuzla,certificate comb
    step fpu use_ bitwuzla,certificate ind
    step fpu top_ bitwuzla,certificate comb use_
    covers fpu 10
  fi
fi

if [[ $parts == *" sail "* ]]; then              # Sail
  build width udiv_width "" "$here/sdiv_lemma.sv" && step width width_ cvc5int comb
  if build sdiv sdiv_lemma "" "$here/sdiv_lemma.sv"; then
    step sdiv step1_quot bitwuzla comb           # the definition of signed division; yices, z3, cvc5 and a certificate did not finish
    step sdiv step2_rem bitwuzla comb
    step sdiv step3_ uf_bitwuzla,uf_yices comb width_
    step sdiv step4_thm uf_bitwuzla,uf_yices comb width_ step1_ step2_ step3_
    covers sdiv 1
  fi
  build bound quot_bound "-G N=64" "$small/mdu_lemmas.sv" && step bound bound_quot bitwuzla,yices,z3 comb
  for class in div rem divw; do
    export_sail "$class" single || { report 1 "$class export" "$out/$class/*.log"; continue; }
    build "sail$class" idiv_sail "-G CLASS=\"$class\"" "$out/$class/spec.sv" "$small/mdu_result.sv" "$small/mdu_lemmas.sv" "$here/idiv_result.sv" "$here/idiv_sail.sv" || continue
    sail_asserts "sail$class"
    step "sail$class" eq_ uf_bitwuzla,uf_z3 comb bound_quot
    covers "sail$class" 1
  done
fi
exit $failed
