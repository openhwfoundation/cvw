#!/usr/bin/env bash
# mutants.sh: plant errors in src/ebu and show that the proof finds each one, in a run from reset and by the induction
# usage: mutants.sh <output directory> [mutant name...]
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../../.." && pwd)
out=$1; shift
mkdir -p "$out"
out=$(cd "$out" && pwd)
fail=0; caught=0; total=0
broken() { tr '\r' '\n' < "$1" | grep -ao 'Assert failed in ebu_refine: [a-z_]*' | sed 's/.*: //' | sort -u; }
while IFS='|' read -r name file change; do
  [ $# = 0 ] || [[ " $* " == *" $name "* ]] || continue
  total=$((total + 1)); d=$out/$name
  rm -rf "$d"; mkdir -p "$d"; cp -r "$root/src" "$d/src"
  sed -i -E "$change" "$d/src/ebu/$file"
  if cmp -s "$root/src/ebu/$file" "$d/src/ebu/$file"; then echo "ERROR $name: the edit does not match"; fail=1; continue; fi
  if ! "$here/build.sh" "$d" "$d/src" > "$d/build.txt" 2>&1; then echo "ERROR $name: does not build"; fail=1; continue; fi
  rm -rf "$d/src"
  timeout 1800 yosys-smtbmc -s bitwuzla --presat -i -t 1 "$d/ebu_refine.smt2" > "$d/ind.log" 2>&1
  timeout 1800 yosys-smtbmc -s bitwuzla --presat -t 24 "$d/ebu_refine.theorem.smt2" > "$d/bmc.log" 2>&1
  claim=$(broken "$d/bmc.log" | grep thm_ | tr '\n' ' ')
  if [ -n "$claim" ] && [ -n "$(broken "$d/ind.log")" ]; then echo "RESET $name: breaks $claim"; caught=$((caught + 1))
  else echo "MISSED $name: from reset: ${claim:-nothing}; induction: $(broken "$d/ind.log" | tr '\n' ' ')"; fail=1; fi
done <<'LIST'
no_save|ebufsmarb.sv|s/assign IFUSave = .*/assign IFUSave = 1'b0;/
save_always|ebufsmarb.sv|s/assign IFUSave = .*/assign IFUSave = both;/
no_restore|ebufsmarb.sv|s/assign IFURestore = .*/assign IFURestore = 1'b0;/
ifu_not_held|ebufsmarb.sv|s/assign IFUDisable = .*/assign IFUDisable = 1'b0;/
lsu_not_held|ebufsmarb.sv|s/assign LSUDisable = .*/assign LSUDisable = 1'b0;/
lsu_held_long|ebufsmarb.sv|s/assign LSUDisable = .*/assign LSUDisable = IFUReqDelay;/
exit_no_wait|ebufsmarb.sv|s/if \(HREADY & ~both\)/if (~both)/
exit_early|ebufsmarb.sv|s/if \(HREADY & ~both\)/if (HREADY)/
no_arbitrate|ebufsmarb.sv|s/if \(both\) /if (1'b0) /
ifu_select|ebufsmarb.sv|s/assign IFUSelect = .*/assign IFUSelect = 1'b0;/
lsu_select|ebufsmarb.sv|s/assign LSUSelect = .*/assign LSUSelect = LSUReq \& ~IFUReq;/
req_delay|ebufsmarb.sv|s/IFUReq, IFUReqDelay\)/LSUReq, IFUReqDelay)/
ready_free|controllerinput.sv|s/assign HREADYOut = .*/assign HREADYOut = ~Disable;/
restore_order|controllerinput.sv|s/\{HWRITESave, HSIZESave, HBURSTSave, HTRANSSave, HADDRSave\},/{HWRITESave, HBURSTSave, HSIZESave, HTRANSSave, HADDRSave},/
adr_first|ebu.sv|s/assign HADDR = .*/assign HADDR = IFUReq ? IFUHADDROut : LSUHADDROut;/
size_ifu|ebu.sv|s/assign HSIZE = .*/assign HSIZE = LSUSelect ? LSUHSIZEOut : 3'b010;/
burst_lsu|ebu.sv|s/assign HBURST = .*/assign HBURST = LSUHBURSTOut;/
write_ifu|ebu.sv|s/assign HWRITE = .*/assign HWRITE = LSUHWRITEOut;/
adr_bit|ebu.sv|s/assign HADDR = LSUSelect \? LSUHADDROut/assign HADDR = LSUSelect ? {LSUHADDROut[P.PA_BITS-1:1], 1'b0}/
strobe|ebu.sv|s/assign HWSTRB = .*/assign HWSTRB = '1;/
wdata|ebu.sv|s/assign HWDATA = .*/assign HWDATA = {LSUHWDATA[31:0], LSUHWDATA[63:32]};/
reset_idle|ebu.sv|s/assign HTRANS = reset \? 2'b00 : /assign HTRANS = /
prot|ebu.sv|s/assign HPROT = .*/assign HPROT = {3'b001, ~LSUSelect};/
LIST
echo "$caught of $total caught from reset"
exit $fail
