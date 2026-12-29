#!/usr/bin/env bash
# mutants.sh: show that the claims of why.svh can fail.  Each mutant is one change to a scratch copy of the RTL that raises an exclusion for another reason
# Usage: mutants.sh <workdir> [name...]      BMCTIME=<s> bounds each search
# RESET: a program from reset breaks the claim.  TLB: tlb_pbmt.sh fails.  MISSED: neither; exit code 1
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "${CORE:-$here/../coreall}/../../.." && pwd)
work=$(mkdir -p "$1" && cd "$1" && pwd); shift
only=" $* " fail=0 caught=0
while IFS='|' read -r name file guide steps claim expr; do
  [ "$only" != "  " ] && [[ "$only" != *" $name "* ]] && continue
  d=$work/$name
  rm -rf "$d"; mkdir -p "$d"; cp -rL "$root/src" "$d/src"
  sed -i -E "$expr" "$d/src/$file"
  if cmp -s "$d/src/$file" "$root/src/$file"; then echo "ERROR $name: the change does not apply"; fail=1; continue; fi
  if [ "$guide" = tlb ]; then      # the TLB has its own proof
    "$here/tlb_pbmt.sh" "$d/tlb" "$d/src" > "$d/tlb.txt" 2>&1
    if grep -q "Assert failed.*$claim" "$d"/tlb/tlb_pbmt[01].step "$d"/tlb/tlb_pbmt[01].base; then echo "TLB $name: tlb_pbmt.sh fails"; caught=$((caught + 1)); else echo "MISSED $name"; fail=1; fi
    continue
  fi
  if ! WFI_BIT=$([ "$guide" = 92 ] && echo 3) DEFS="-D PMP_REAL -D GUIDE=$guide" "$here/build.sh" scope "$d/guided" "$d/src" > "$d/build.txt" 2>&1; then echo "ERROR $name: does not build"; fail=1; continue; fi
  yosys -q -p "read_rtlil $d/guided/refine.il
    delete t:\$cover
    select -set keep n:*${claim//,/* n:*}*
    delete t:\$assert @keep %d
    select -assert-min 1 t:\$assert
    opt_clean -purge
    dffunmap
    write_smt2 -wires $d/search.smt2" >> "$d/build.txt" 2>&1 || { echo "ERROR $name: no such claim"; fail=1; continue; }
  timeout "${BMCTIME:-3600}" yosys-smtbmc -s bitwuzla --presat -t "$steps" "$d/search.smt2" > "$d/bmc.log" 2>&1
  found=$(grep -o 'Assert failed in rv64gc_refine: .*' "$d/bmc.log" | sed 's/.*: //' | sort -u | head -1)
  step=$(grep -o 'Checking assertions in step [0-9]*' "$d/bmc.log" | tail -1 | grep -o '[0-9]*$')
  if [ -n "$found" ]; then echo "RESET $name: a program breaks $found in step $step"; caught=$((caught + 1)); else echo "MISSED $name: nothing found up to step ${step:-0}"; fail=1; fi
done <<'LIST'
stall_ifu|hazard/hazard.sv|80|45|thm_why_withdrawn|s/\(IFUStallF & ~FlushDCause\)/IFUStallF/
stall_lsu|hazard/hazard.sv|81|60|thm_why_spilllost|s/\(\(LSUStallM \| WaitM\) & ~FlushWCause\)/(LSUStallM | WaitM)/
stall_walk|hazard/hazard.sv|82|80|thm_why_lostfault|s/\(\(LSUStallM \| WaitM\) & ~FlushWCause\)/(LSUStallM | WaitM)/
fence_stays|ieu/controller.sv|90|90|thm_why_walkmoves|s/assign FenceD = SFenceVmaD \| /assign FenceD = /
fence_keeps|privileged/privdec.sv|91|100|thm_why_modemix|s/assign sfencevmaAllM = .*/assign sfencevmaAllM = 1'b0;/
wfi_always|privileged/privdec.sv|92|110|thm_why_wfilimit|s/\(STATUS_TW & PrivilegeModeW != P.M_MODE\)/(PrivilegeModeW != P.M_MODE)/
update_type|mmu/hptw.sv|93|90|thm_why_typelost|s/assign AccessedPTE = \{PTE\[P.XLEN-1:8\]/assign AccessedPTE = {PTE[P.XLEN-1:62], 1'b1, PTE[P.XLEN-4:8]/
line_type|mmu/tlb/tlbramline.sv|tlb|-|thm_typed|s/ptereg\[57:54\], 6'b0/ptereg[57], ptereg[57:55], 6'b0/
LIST
echo "$caught caught"
exit $fail
