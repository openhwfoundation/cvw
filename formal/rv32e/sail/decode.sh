#!/usr/bin/env bash
# decode.sh: prove that extract.py and rv32e_spec.sv leave out no instruction that the whole Sail decoder accepts
# usage: decode.sh <output directory> <sail-riscv checkout>
# extract.py copies only some decode clauses, so sail.sh cannot see an instruction that both it and rv32e_spec.sv forgot.
# Prints PASS or FAIL for "sail enabled" and "sail decode" and their covers, and CHECKED for their certificates.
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
one() { # name, property file
  if build "$1" "$(basename "$2" .sv)" "$own/../rv32e_spec.sv" "$2"; then prove "$1"; certificate "$1"
  else report 1 "sail $1" "$out/$1/build.out"; fi
}
python3 "$here/extract.py" "$model" "$out/project/enabled" enabled "$out/sail.json" "$table" > "$out/enabled.extract.txt" &&
  export_sv enabled "$out/project/enabled" wally_enabled && one enabled "$here/enabled_equiv.sv" || report 1 "sail enabled" "$out/enabled.extract.txt"
export_decode "$out/project/decode" && one decode "$own/rv32e_decode_equiv.sv" || report 1 "sail decode" "$out/decode.extract.txt"
exit $failed
