#!/usr/bin/env bash
# in_reset.sh: while reset is 1, nothing compares cache_model.sv and tlb_on_model.sv with the RTL, nor all outputs of pmp_any.sv.  So the proofs that use them must hold
# whatever these models give in such a cycle.  Here all their outputs are arbitrary then, and the first cycle
# and the cycle after each cycle with reset are proved again
# pmp_any.sv remembers two answers, also from a cycle in reset, where its rules (one kind of access, no NA4) may not hold.  The last three steps prove that
# it is right in every later cycle all the same: pmp_any_refine.sv of ../mmu with both rules, and the claim, only while reset is 0
# coreall and why prove the same for themselves (their steps "with any model outputs in reset"), so they are not here
# usage: in_reset.sh --steps | in_reset.sh <output directory of order.sh> <output directory> <../mmu> <build directory of pmp_any_refine.sv>
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -uo pipefail
if [ "${1:-}" = --steps ]; then
  for t in lsu ifu; do echo "in reset: $t build"; for s in "" "certificate "; do echo "${s}in reset: $t first cycle"; echo "${s}in reset: $t"; done; done
  printf 'in reset: pmp_any.sv after such a cycle: %s\n' build "first cycle" induction
  printf 'certificate in reset: pmp_any.sv after such a cycle: %s\n' "first cycle" induction
  exit
fi
here=$(cd "$(dirname "$0")" && pwd)
order=$(realpath "$1") || exit 1
mkdir -p "$2"
out=$(realpath "$2")
failed=0
# the copies of order.sh have X = CutX ? free : model.  Here CutX is reset, and the step that is proved comes after a cycle with reset
for m in cache tlb_on; do
  sed 's/assume (~\(Cut[A-Za-z]*\));/assume (\1 == reset);/' "$order/${m}_model.sv" > "$out/${m}_model.sv"
  grep -c 'assume (Cut[A-Za-z]* == reset);' "$out/${m}_model.sv" > "$out/$m.count"
done
[ "$(cat "$out/cache.count") $(cat "$out/tlb_on.count")" = "7 5" ] || { echo "FAIL in reset: the copies have another form"; exit 1; }
python3 - "$out/cache_model.sv" << 'E'
import sys
text = open(sys.argv[1]).read()
end = text.rindex("endmodule")
open(sys.argv[1], "w").write(text[:end] + """  logic ResetBefore, Second;
  always_ff @(posedge clk) {ResetBefore, Second} <= {reset, 1'b1};
  always_comb after_reset: assume (~Second | ResetBefore);
""" + text[end:])
E
free_outputs() { # copy a model and give every output any value while reset is 1
  python3 - "$1" "$2" << 'E'
import re
import sys
text = open(sys.argv[1]).read()
start = re.search(r"^module .*?\) *;", text, re.S | re.M).end()
head, body = text[:start], text[start:]
ports = re.findall(r"output +logic +(\[[^\]]*\] *)?([\w, \n]+?)(?=,\s*(?:input|output|//)|\s*\);|\s*//)", head)
extra = ""
for width, names in ports:
    for name in re.findall(r"\w+", names):
        body = re.sub(rf"\b{name}\b", f"Kept_{name}", body)
        extra += f"  logic {width}Kept_{name}, Free_{name};\n  any #($bits({name})) free_{name}(Free_{name});\n  assign {name} = reset ? Free_{name} : Kept_{name};\n"
print(len(re.findall(r"  assign ", extra)))
open(sys.argv[2], "w").write(head + "\n" + extra + body)
E
}
pmp=$(grep -o "[^ ]*/pmp_any\.sv" "$order/lsu/build.ys" | head -1)
count=$(free_outputs "$pmp" "$out/pmp_any.sv")
sed -i 's/= reset ?/= `WALKTOP.reset ?/' "$out/pmp_any.sv"          # it has no input for reset
[ "$count" = 3 ] || { echo "FAIL in reset: not every output of the PMP model is free"; exit 1; }
certificate() { python3 "$here/certificate.py" "$@" || failed=1; }
for t in lsu ifu; do
  mkdir -p "$out/$t"
  sed "s#[^ ]*/cache_model\.sv#$out/cache_model.sv#; s#[^ ]*/tlb_on_model\.sv#$out/tlb_on_model.sv#; s#[^ ]*/pmp_any\.sv#$out/pmp_any.sv#
    s#\(write_.*\) [^ ]*/\([^/ ]*\)\$#\1 $out/$t/\2#" "$order/$t/build.ys" > "$out/$t/build.ys"
  if ! "$here/own_writes.sh" "$out/$t/build.ys" "$out/$t" > "$out/$t/build.log" || ! yosys -q "$out/$t/build.ys" > "$out/$t/build.log" 2>&1; then echo "FAIL in reset: $t build: see $out/$t/build.log"; failed=1; continue; fi
  echo "PASS in reset: $t build"
  design=$out/$t/${t}_walk
  if timeout 3600 yosys-smtbmc -s bitwuzla --presat -t 1 "$design.smt2" > "$out/$t/first.log" 2>&1; then echo "PASS in reset: $t first cycle"; else echo "FAIL in reset: $t first cycle: see $out/$t/first.log"; failed=1; fi
  if timeout 7200 yosys-smtbmc -s bitwuzla --presat -i -t 1 "$design.smt2" > "$out/$t/induction.log" 2>&1; then echo "PASS in reset: $t"; else echo "FAIL in reset: $t: see $out/$t/induction.log"; failed=1; fi
  certificate "in reset: $t first cycle" "$out/cert/$t.first" "$design.il" base:1
  certificate "in reset: $t" "$out/cert/$t" "$design.il" step:1
done
p=$out/pmp_any
mkdir -p "$p"
python3 - "$3/pmp_any_refine.sv" "$p/pmp_any_refine.sv" << 'E' && sed -e "s#[^ ]*/pmp_any_refine\.sv#$p/pmp_any_refine.sv#g" -e "s#^\(write_.*\) [^ ]*/\([^/ ]*\)\$#\1 $p/\2#" "$4/build.ys" > "$p/build.ys" && "$here/own_writes.sh" "$p/build.ys" "$p" > "$p/build.log" && yosys -q "$p/build.ys" > "$p/build.log" 2>&1
import sys
text = open(sys.argv[1]).read()
for old, new in [
    (".reset(1'b0), .ExecuteAccessF", ".reset, .ExecuteAccessF"),
    ("req_presented: assume (", "if (~reset) req_presented: assume ("),
    ("== |Faults[2] & (&Presented[1]) & (&Presented[2]));", "== |Faults[2]);"),
    ("thm_same:      assert", "if (~reset) thm_same: assert"),
    ("inv_last:      assert (model.LastFault == |Faults[1] & (&Presented[1]));", "if (&Presented[1]) inv_last: assert (model.LastFault == |Faults[1]);"),
    ("inv_kept:      assert (model.KeptFault == |Faults[2] & (&Presented[2]));", "if (&Presented[2]) inv_kept: assert (model.KeptFault == |Faults[2]);"),
]:
    if text.count(old) != 1:
        sys.exit(f"pmp_any_refine.sv has another form: {old}")
    text = text.replace(old, new)
open(sys.argv[2], "w").write(text)
E
report() { if [ "$1" = 0 ]; then echo "PASS in reset: pmp_any.sv after such a cycle: $2"; else echo "FAIL in reset: pmp_any.sv after such a cycle: $2: see $p"; failed=1; fi; }
report $? build
timeout 3600 yosys-smtbmc -s bitwuzla --presat -t 1 "$p/pmp_any_refine.smt2" > "$p/first.log" 2>&1; report $? "first cycle"
timeout 3600 yosys-smtbmc -s bitwuzla --presat -i -t 1 "$p/pmp_any_refine.smt2" > "$p/induction.log" 2>&1; report $? induction
certificate "in reset: pmp_any.sv after such a cycle: first cycle" "$out/cert/pmp_any.first" "$p/pmp_any_refine.il" base:1
certificate "in reset: pmp_any.sv after such a cycle: induction" "$out/cert/pmp_any" "$p/pmp_any_refine.il" step:1
exit $failed
