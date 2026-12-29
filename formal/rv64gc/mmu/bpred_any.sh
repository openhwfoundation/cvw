#!/usr/bin/env bash
# bpred_any.sh: compare the ports and the freedom of bpred_any.sv, which stands for bpred.sv in ifu_walk.sv, with bpred.sv
# usage: bpred_any.sh <output directory> [src directory]
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
mkdir -p "$1"; out=$(realpath "$1")
src=${2:-$root/src}
code=0
read="plugin -i slang; read_slang --allow-genblk-reference --top bpred_free -I $root/config/rv64gc -I $root/config/shared $src/cvw.sv $(echo "$src"/generic/*.sv "$src"/generic/flop/*.sv)"
report() { if [ "$1" = 0 ]; then echo "PASS bpred: $2"; else echo "FAIL bpred: $2: see $3"; code=1; fi; }

# the model: each bit of each output except BPRedirectD is one bit of its own of an $anyseq cell
yosys -q -p "$read $here/../../rv32imc/core/any.sv $here/bpred_any.sv $here/bpred_free.sv
  hierarchy -check -top bpred_free; setundef -undriven -anyseq; prep -top bpred_free -flatten; opt_clean; write_json $out/model.json" > "$out/model.log" 2>&1 &&
python3 - "$out/model.json" >> "$out/model.log" 2>&1 <<'PY'
import json, sys
top = json.load(open(sys.argv[1]))["modules"]["bpred_free"]
free = {bit for c in top["cells"].values() if c["type"] == "$anyseq" for bit in c["connections"]["Y"]}
bits = [(name, bit) for name, port in top["ports"].items() if port["direction"] == "output" and name != "BPRedirectD" for bit in port["bits"]]
bad = sorted({name for name, bit in bits if bit not in free})
print(len(bits), "output bits;", "not free:", bad)
sys.exit(bool(bad) or len({bit for _, bit in bits}) != len(bits) or not bits)
PY
report $? "every output of the model but BPRedirectD is free in every cycle" "$out/model.log"

# the RTL: the cone of BPRedirectD is a constant, in any state
yosys -q -p "$read $(echo "$src"/ifu/bpred/*.sv "$src"/generic/mem/*.sv) $here/bpred_free.sv
  hierarchy -check -top bpred_free; prep -top bpred_free -flatten; opt_clean; write_json $out/rtl.json" > "$out/rtl.log" 2>&1 &&
python3 -c 'import json, sys; bits = json.load(open(sys.argv[1]))["modules"]["bpred_free"]["ports"]["BPRedirectD"]["bits"]; print(bits); sys.exit(bits != ["0"])' "$out/rtl.json" >> "$out/rtl.log" 2>&1
report $? "BPRedirectD is 0 in the RTL" "$out/rtl.log"
exit $code
