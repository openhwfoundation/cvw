#!/usr/bin/env bash
# decode.sh: export the whole Sail decoder, to prove that extract.py and rv32e_spec.sv leave out no instruction that it accepts
# usage: decode.sh <output directory> <sail-riscv checkout>
# extract.py copies only some decode clauses, so sail.sh cannot see an instruction that both it and rv32e_spec.sv forgot.
# Writes enabled/ and decode/, which ../rv32e.sby compares with the specification.  unit.sv joins the export and the property file.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -uo pipefail
own=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$own/../../.." && pwd)
here=$own/../../rv32imc/sail          # its scripts export the decoder of the whole model
mkdir -p "$1"
out=$(cd "$1" && pwd)
model=$(cd "$2/model" && pwd)
config=rv32e table=$own/table.sail failed=0
. "$here/lib.sh"

python3 "$here/config.py" "$own/rv32e.json" "$out/sail.json" && sail_riscv_sim --config "$out/sail.json" --validate-config || exit 1
python3 "$here/extract.py" "$model" "$out/project/enabled" enabled "$out/sail.json" "$table" > "$out/enabled.extract.txt" &&
  export_sv enabled "$out/project/enabled" wally_enabled && unit enabled "$here/enabled_equiv.sv" || failed=1
export_decode "$out/project/decode" && unit decode "$own/rv32e_decode_equiv.sv" || failed=1
exit $failed
