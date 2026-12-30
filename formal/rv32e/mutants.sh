#!/usr/bin/env bash
# mutants.sh: show that the core proof can fail.  Each mutant is one change to a scratch copy of the RTL.
# usage: mutants.sh <output directory> [name...]
# Each has to break a theorem in a program that starts from reset, and the unchanged RTL must not break any in the first cycles.
# The induction in check.sh is the real control: it shows that the unchanged RTL breaks none in any number of cycles.
# A change of the kind ASSUME adds an assumption to the RTL instead.  No program can show that; ../common/assumptions.py has to.
# Prints CAUGHT or FAIL for "mutant <name>".
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
src=$here/../../src
out=$(mkdir -p "$1" && cd "$1" && pwd); shift
only=" $* "
steps=17                              # cycles to search
control=14                            # for the unchanged RTL, where each further cycle takes many minutes
failed=0
report() { if [ "$1" = 0 ]; then echo "CAUGHT mutant $2"; else echo "FAIL mutant $2"; failed=1; fi; }
while IFS='|' read -r name file kind change; do
  [ "$only" != "  " ] && [[ "$only" != *" $name "* ]] && continue
  d=$out/$name
  rm -rf "$d"; mkdir -p "$d"; cp -r "$src" "$d/src"
  if [ "$name" != unchanged ]; then
    sed -i -E "$change" "$d/src/$file"
    if cmp -s "$d/src/$file" "$src/$file"; then report 1 "$name: the change does not apply"; continue; fi
  fi
  depth=$steps; [ "$name" != unchanged ] || depth=$control
  [ "$kind" != ASSUME ] || depth=1
  (cd "$here" && SRC=$d/src DEPTH=$depth sby -f --prefix "$d/sby" rv32e.sby core_theorem) > "$d/sby.log" 2>&1
  sby=$d/sby_core_theorem
  rm -rf "$d/src"
  if [ ! -f "$sby/model/design_prep.il" ]; then report 1 "$name: does not build, see $d/sby.log"; continue; fi
  if [ "$kind" = ASSUME ]; then
    if "$here/../common/assumptions.py" "$here/assumptions.txt" "$d" "$sby/model/design_prep.il" > "$d/assumptions.log"; then report 1 "$name: assumptions.py does not see it"
    else report 0 "$name: $(grep -m1 -o "assume at .*/$file:[0-9]*" "$d/assumptions.log" | sed 's/at .*src/at src/')"; fi
    continue
  fi
  claim=$(grep -m1 -o 'Assert failed in rv32e_refine: .*' "$sby/logfile.txt" | sed 's/.*: //')
  step=$(grep -o 'Checking assertions in step [0-9]*' "$sby/logfile.txt" | tail -1 | grep -o '[0-9]*$')
  if [ "$name" = unchanged ]; then
    if grep -qs '^PASS 0 ' "$sby/status"; then echo "CONTROL: the unchanged RTL breaks nothing in the first $control cycles"
    else report 1 "$name: the unchanged RTL fails, or there is no answer, see $sby/logfile.txt"; fi
  elif [ -n "$claim" ]; then report 0 "$name: a program breaks $claim in step $step"
  else report 1 "$name: nothing found up to step ${step:-0}, see $sby/logfile.txt"; fi
done <<'LIST'
unchanged|||
fetch_byte|ifu/ifu.sv||s/assign IFUHSIZE = AHBWSIZE;/assign IFUHSIZE = 3'b000;/
fetch_byte_saved|ebu/controllerinput.sv||s/^( *\{HWRITESave, )HSIZESave(.*\},)$/\13'b000\2/
fetch_address|ebu/controllerinput.sv||s/^( *\{HWRITESave, .*, )HADDRSave(\},)$/\1HADDRSave ^ 34'h4\2/
load_word|lsu/lsu.sv||s/assign LSUHSIZE = LSUSizeM;/assign LSUHSIZE = MemRWM[1] ? 3'b010 : LSUSizeM;/
load_byte|lsu/lsu.sv||s/assign LSUHSIZE = LSUSizeM;/assign LSUHSIZE = MemRWM[1] ? 3'b000 : LSUSizeM;/
store_size|lsu/lsu.sv||s/assign LSUHSIZE = LSUSizeM;/assign LSUHSIZE = MemRWM[0] ? 3'b010 : LSUSizeM;/
store_strobe|ebu/ahbinterface.sv||s/HWSTRBReg\(HCLK, ByteMask,/HWSTRBReg(HCLK, {(XLEN\/8){1'b1}},/
lb_sign|lsu/subwordread.sv||s/\{\(P.LLEN-8\)\{ByteM\[7\]/{(P.LLEN-8){ByteM[6]/
fwd_m|ieu/controller.sv||s/ForwardAE = 2'b10/ForwardAE = 2'b00/
load_stall|ieu/controller.sv||s/assign LoadStallD = .*/assign LoadStallD = 1'b0;/
assume_nostall|hazard/hazard.sv|ASSUME|s/^endmodule/  always_comb assume (!ExternalStall);\nendmodule/
LIST
exit $failed
