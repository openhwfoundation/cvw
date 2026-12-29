#!/usr/bin/env bash
# pipe.sh: prove that an FP instruction in the pipeline does what it does alone (pipe_equiv.sv)
# usage: pipe.sh <output directory> [src directory]
# KINDS chooses some of the runs 0 to 4
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
. "$(dirname "$0")/lib.sh"
mkdir -p "$1"
out=$(realpath "$1")
src=$(realpath "${2:-$root/src}")
REGFILE=$here/fregfile_free.sv
# the flip-flops of b, which are those that do not have the clock clk, step with what they have as their clock: Tick
MORE="async2sync
dffunmap
opt_clean
select -set bff t:\$dff w:clk %co1:+[CLK] %d
select -assert-min 30 @bff
techmap -map $here/tick.v @bff
opt_clean
select -assert-min 30 t:\$ff
select -assert-none t:\$dff w:clk %co1:+[CLK] %d"
names=(addmul divide root convert other)
for k in ${KINDS:-0 1 2 3 4}; do
  name=pipe.${names[$k]}
  if build "$name" pipe_equiv "-D KIND=$k" "$src" $(rtl "$src") "$here/pipe_equiv.sv"; then
    if [ $k = 0 ]; then
      # the arithmetic of the FMA block does not matter for the proof: any function will do.  The covers use the real one.
      # It has to be a function, so it must have no state.
      if grep -rqE 'always_ff|always_latch|always *@|flop' "$src/fpu/fma"; then report 1 "$name.any build" "src/fpu/fma, which has state"; continue; fi
      if build "$name.any" pipe_equiv "-D KIND=$k -D FMA_ANY" "$src" $(WITHOUT=fma.sv rtl "$src") "$here/fma_any.sv" "$here/pipe_equiv.sv"; then
        induction "$name.any" 1 "${SOLVERS:-bitwuzla,certificate}"
      fi
    else induction "$name" 1 "${SOLVERS:-bitwuzla,certificate}"; fi
    covers "$name" 20
  fi
done
exit $failed
