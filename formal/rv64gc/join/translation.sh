#!/usr/bin/env bash
# translation.sh: the claims of ../coreall/translation.svh fail if a TLB gets another address, address space or fence than the instruction that uses its answer
# usage: translation.sh --steps | translation.sh <coreall> <cache> <mmu> <fpu source directories> <output directory>
# The claims were written here, and ../coreall proves them with all others.  These three changes of the RTL are not among its mutants
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
if [ "${1:-}" = --steps ]; then printf 'translation: %s\n' "an ITLB that keeps global entries fails" "an ITLB that does not see the ASID fails" "an ITLB with the address of the first half fails"; exit; fi
core=$(realpath "$1") || exit 1
cache=$2 mmu=$3 fpu=$4
mkdir -p "$5"
out=$(realpath "$5")
root=$(cd "$here/../../.." && pwd)
failed=0
report() { if [ "$1" = 0 ]; then echo "PASS $2"; else echo "FAIL $2: see $3"; failed=1; fi; }
mutant() { # name, file, pattern, replacement, assertion that must fail in the induction, step
  local m=$out/$1
  rm -rf "$m"; mkdir -p "$m"
  cp -R "$root/src" "$m/src"
  sed -i "s/$3/$4/" "$m/src/$2"
  ! cmp -s "$m/src/$2" "$root/src/$2" && CACHE=$cache MMU=$mmu FPU=$fpu "$core/build.sh" "$m" "$m/src" > "$m/build.txt" 2>&1 &&
    { python3 "$core/induct.py" "$m/refine.smt2" -j 1 -t 1800 -k "^$5\$" > "$m/induction.txt" 2>&1; grep -q "^FAIL $5 sat" "$m/induction.txt"; }
  report $? "translation: $6" "$m"
}
mutant global ifu/ifu.sv 'assign TLBFlushAll = sfencevmaAllM \& ~StallMQ;' "assign TLBFlushAll = 1'b0;" inv_fenced "an ITLB that keeps global entries fails"
mutant asid ifu/ifu.sv 'immu(.clk, .reset, .SATP_REGW,' "immu(.clk, .reset, .SATP_REGW({SATP_REGW[63:60], 16'b0, SATP_REGW[43:0]})," thm_seen_i "an ITLB that does not see the ASID fails"
mutant half ifu/ifu.sv "assign PCFExt = {2'b00, PCSpillF};" "assign PCFExt = {2'b00, PCF};" inv_ask_i "an ITLB with the address of the first half fails"
exit $failed
