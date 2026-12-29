#!/usr/bin/env bash
# tlb_pbmt.sh: prove tlb_pbmt.sv for the TLBs of loads and stores (0) and of fetches (1).  Usage: tlb_pbmt.sh <outdir> [src dir]
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
mkdir -p "$1"
out=$(cd "$1" && pwd) src=$(cd "${2:-$root/src}" && pwd) failed=0
say() { if [ "$1" = 0 ]; then echo "PASS $2"; else echo "FAIL $2: see $3"; failed=1; fi; }
for itlb in 0 1; do
  name=tlb_pbmt$itlb
  rm -f "$out/$name".*
  cat > "$out/$name.ys" << YS
plugin -i slang
read_slang --allow-genblk-reference --top tlb_pbmt -G ITLB=$itlb -I $root/config/rv64gc -I $root/config/shared $src/cvw.sv $(ls "$src"/mmu/tlb/*.sv "$src"/generic/*.sv "$src"/generic/flop/*.sv | tr '\n' ' ') $here/tlb_pbmt.sv
hierarchy -check -top tlb_pbmt
prep -top tlb_pbmt -flatten
memory_map
select -assert-none t:*dlatch*
async2sync
chformal -lower
setundef -undriven -anyseq
setundef -anyseq
opt -full
setundef -undriven -anyseq
setundef -anyseq
opt_clean
select -assert-count 2 t:\$assert
select -assert-count 1 t:\$assume
write_rtlil $out/$name.il
dffunmap
write_smt2 -wires $out/$name.smt2
YS
  yosys -q -l "$out/$name.log" "$out/$name.ys" > "$out/$name.build.txt" 2>&1
  say $? "$name build" "$out/$name.build.txt"
  yosys-smtbmc -s bitwuzla --presat -t 2 "$out/$name.smt2" > "$out/$name.base" 2>&1
  say $? "$name first cycles" "$out/$name.base"
  yosys-smtbmc -s bitwuzla --presat -i -t 1 "$out/$name.smt2" > "$out/$name.step" 2>&1
  say $? "$name induction" "$out/$name.step"
  yosys-smtbmc -s bitwuzla --presat -c -t 8 "$out/$name.smt2" > "$out/$name.cover" 2>&1
  say $? "$name covers" "$out/$name.cover"
  "$here/../../common/certify.sh" "$out/$name.il" 1 "$out/cert/$name" > "$out/$name.cert" 2>&1
  for part in base step; do
    grep -m1 " certificate $name.$part" "$out/$name.cert" || echo "FAIL certificate $name.$part: no result, see $out/$name.cert"
    grep -q "^CHECKED certificate $name.$part" "$out/$name.cert" || failed=1
  done
done
exit $failed
