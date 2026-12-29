#!/usr/bin/env bash
# netlist.sh: read the same FPU with yosys-slang, as the pipeline proofs do, and write it as gates
# usage: netlist.sh <fpu_div_top|fpu_top|fregfile> <directory> [src directory]
# Writes words.json (before any gate is made), signals.lsp and gates.json
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
top=$1 out=$(realpath "$2") src=$(realpath "${3:-$root/src}")
fp=${FP:-$here/../../fp}
files=$(find "$src/fpu" "$src/hazard" "$src/generic" -name '*.sv' ! -path '*/generic/mem/*' | sort | tr '\n' ' ')
case $top in
  fpu_div_top) files="$files $fp/acl2-divsqrt/fpu_div_top.sv" ;;
  fpu_top) files="$files $fp/acl2/fpu_top.sv" ;;
esac
# The register file is a module of its own here; in the FPU it is cut at its read ports.
cut="select -assert-count 1 t:\$mem_v2 r:MEMID=\\fpu.fregfile.rf %i
delete t:\$mem_v2 r:MEMID=\\fpu.fregfile.rf %i"
[ "$top" != fregfile ] || cut=
cat > "$out/netlist.ys" << EOF
plugin -i slang
read_slang --allow-genblk-reference -Werror=unconnected-input-port --top $top $([ "$top" != fregfile ] || echo -G FLEN=64) -I $root/config/rv64gc -I $root/config/shared $src/cvw.sv $files
hierarchy -check -top $top
# undriven nets and x values are arbitrary; do this first, before any pass can choose a value for them
setundef -undriven -anyseq
setundef -anyseq
prep -top $top -flatten
select -assert-none t:*dlatch* t:*adff* t:*sdff* t:*dffe* t:*aldff* t:*dffsr*
setattr -set keep 1 t:\$dff
write_json $out/words.json
$cut
memory_map
dffunmap
opt_clean
techmap
dffunmap
aigmap
setundef -undriven -anyseq
setundef -anyseq
opt_clean
write_json $out/gates.json
EOF
yosys -q -l "$out/netlist.log" "$out/netlist.ys"
python3 "$here/signals.py" "$out/words.json" "$top" > "$out/signals.lsp"
