#!/usr/bin/env bash
# check.sh: prove rv32imc_priv and rv32imc_spec equal to the official Sail model
# usage: check.sh <sail-riscv 0.17.1 model directory> <output directory> [jobs]
# ONLY="decode enabled jump arith muldiv reset step access fetch chain"   run only these parts
# REUSE=1      do not run Sail again if the output directory already holds what it wrote
# MUTANTS=1    also check that changes to the specification are caught; or name some of those in mutants.sh
# Exits 0 only if every step that ran passes.  README.md lists the tools, and what is assumed and trusted.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -uo pipefail
export PYTHONDONTWRITEBYTECODE=1
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
model=$(cd "$1" && pwd)
mkdir -p "$2"
out=$(cd "$2" && pwd)
jobs=${3:-4}
failed=0
. "$here/lib.sh"
core=$here/../core units=$here/../units

# sources <part>: the design files of each proof, with the specification from $core
sources() {
  case $1 in
    decode) echo "$root/src/ifu/decompress.sv $core/rv32imc_spec.sv $core/rv32imc_priv.sv" ;;
    muldiv) echo "$root/src/ifu/decompress.sv $core/rv32imc_spec.sv $units/mul_product.sv $units/mdu_result.sv" ;;
    step) echo "$root/src/ifu/decompress.sv $core/rv32imc_spec.sv $core/rv32imc_priv.sv" ;;
    enabled) ;;
    chain) echo "$core/rv32imc_priv.sv" ;;
    *) echo "$root/src/ifu/decompress.sv $core/rv32imc_spec.sv" ;;
  esac
}
declare -A text=(
  [decode]="which of all 2^32 words are legal, and the M, CSR, load and store classes"
  [enabled]="table.sail, which extensions are enabled"
  [jump]="jumps, branches, LUI and AUIPC from any even PC"
  [arith]="integer instructions and FENCE with all of x1-x31, and that M instructions change no other state"
  [muldiv]="the choice of an M result (compared with ../units, not with Sail)"
  [reset]="the first state, that Sail's reset() gives a state that satisfies the invariant of the next step"
  [step]="CSR access, traps, MRET, interrupts and WFI"
  [access]="loads, stores, misaligned addresses, access faults and the memory map"
  [fetch]="instruction fetch and its access faults"
  [chain]="which CSRs exist, by the official function without extract.py's division into a chain"
)
declare -A top=([enabled]=wally_enabled [chain]=is_CSR_accessible [jump]=wally_jump [arith]=wally_arith [step]=wally_step [access]=wally_access [fetch]=wally_fetch)
declare -A project=([enabled]=enabled [chain]=whole [jump]=jump [arith]=arith [step]=step [access]=memory [fetch]=memory)
only=" ${ONLY:-decode enabled jump arith muldiv reset step access fetch chain} "

"$here/config.py" "$root/config/rv32imc/act/sail.json" "$out/sail.json" || exit 1
# the unmodified simulator has to accept both; the export does not check them
sail_riscv_sim --config "$root/config/rv32imc/act/sail.json" --validate-config > "$out/configuration.log" 2>&1 &&
  sail_riscv_sim --config "$out/sail.json" --validate-config >> "$out/configuration.log" 2>&1
report $? "sail configuration" "$out/configuration.log"
run() { # part
  local part=$1 start=$SECONDS exported
  if [ $part = reset ]; then
    timeout "$limit" python3 "$here/reset.py" "$model" "$out/project/reset" "$out/sail.json" > "$out/reset.log" 2>&1
    report $? "sail reset" "$out/reset.log"
    return
  fi
  if [ $part = decode ]; then
    export_decode "$out/project/decode"
  elif [ $part = muldiv ]; then
    mkdir -p "$out/muldiv" && : > "$out/muldiv/spec.sv" && : > "$out/muldiv/tops"
  else
    python3 "$here/extract.py" "$model" "$out/project/$part" "${project[$part]}" "$out/sail.json" > "$out/$part.extract.txt" &&
      export_sv $part "$out/project/$part" "${top[$part]}"
  fi || { report 1 "sail $part" "$out/$part/sail.log"; return; }
  exported=$((SECONDS - start))
  # shellcheck disable=SC2046
  build $part ${part}_equiv $(sources $part) "$here/${part}_equiv.sv" || { report 1 "sail $part" "$out/$part/build.out"; return; }
  prove $part
  certificate $part
  echo "     $part: Sail export $exported s, everything $((SECONDS - start)) s"
}
# step takes longest, so it starts first
pids=()
for part in step access arith decode fetch chain reset enabled jump muldiv; do
  [[ "$only" == *" $part "* ]] || continue
  while [ "$(jobs -rp | wc -l)" -ge "$jobs" ]; do sleep 1; done
  echo "== $part, ${text[$part]}"
  (run $part; exit $failed) &
  pids+=($!)
done
for pid in "${pids[@]}"; do wait $pid || failed=1; done

if [ "${MUTANTS:-0}" != 0 ]; then . "$here/mutants.sh"; fi

exit $failed
