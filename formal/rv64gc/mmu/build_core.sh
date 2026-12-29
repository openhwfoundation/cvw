#!/usr/bin/env bash
# build_core.sh: translate core_ctl.sv with yosys-slang, after comparing its copied lines with the RTL
# usage: build_core.sh core_ctl <output directory> [src directory]
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
top=$1
out=$2
src=${3:-$root/src}
mkdir -p "$out"
rm -f "$out/$top".*
# each line marked "copy <file>" is in that file, apart from spaces and comments
plain() { sed 's://.*::' | tr -d ' \t'; }
while IFS= read -r line; do
  file=${line##*// copy }
  if ! plain < "$src/$file" | grep -qF -- "$(plain <<< "$line")"; then echo "build_core.sh: not in $file: $line"; exit 1; fi
done < <(grep '// copy ' "$here/$top.sv")
files=$(ls "$src"/ieu/*.sv "$src"/ieu/*/*.sv "$src"/privileged/*.sv "$src"/hazard/hazard.sv "$src"/fpu/{fctrl,fhazard}.sv "$src"/fpu/fdivsqrt/fdivsqrtfsm.sv "$src"/ifu/decompress.sv \
  "$src"/generic/*.sv "$src"/generic/flop/*.sv | tr '\n' ' ')
cat > "$out/build.ys" <<YS
plugin -i slang
read_slang --allow-genblk-reference -Werror=unconnected-input-port --top $top -I $here -I $root/config/rv64gc -I $root/config/shared $src/cvw.sv $files $here/core_rules.sv $here/$top.sv
hierarchy -check -top $top
logger -werror "is used but has no driver"
check
setundef -undriven -anyseq
prep -top $top -flatten
memory_map
select -assert-none t:*dlatch*
select -assert-none t:\$mem*
async2sync
chformal -lower
setundef -undriven -anyseq
setundef -anyseq
opt -full
setundef -undriven -anyseq
setundef -anyseq
opt_clean
check -assert
stat
write_rtlil $out/$top.il
dffunmap
write_smt2 -wires $out/$top.smt2
# the theorem without the helper invariants, to look for real failures from reset
delete t:*assert* n:*inv_* %i
select -assert-min 1 t:*assert* n:*thm_* %i
write_smt2 -wires $out/$top.theorem.smt2
YS
yosys -l "$out/build.log" -q "$out/build.ys"
