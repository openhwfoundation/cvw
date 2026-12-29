#!/usr/bin/env bash
# check.sh: prove the specification of ../coreall equal to the official Sail model, for the rv64gc configuration
# usage: check.sh --steps | check.sh <sail-riscv 0.17.1 checkout> <output directory> [jobs]
# Follows the contract in formal/README.md: --steps prints the name of every result that a complete run reports, and a run fails if one is missing.
# ONLY="config enabled decode"   run only these parts
# SECOND=1            instead of all this, prove the assertions of the large parts again with yices: a run with steps of its own.
#                     An assertion that takes longer than SECOND_LIMIT seconds, 3600 by default, makes its step fail as unfinished.
# SPEC=<directory>    the specification: ../coreall by default.  The run prints the SHA-256 sums of the files that it compares.
# UNITS=<directory>   the units proof, whose classes and scripts arith.sh uses: ../units by default
# MMU=<directory>     the MMU proof, whose export of the official PMP check the part pmp uses: ../mmu by default
# REUSE=1             do not run Sail again if the output directory already holds what it wrote
# MUTANTS=1           also check that changes to the specification are caught; or name some of those in mutants.sh
# Exits 0 only if every step that ran passes.  README.md lists the tools, and what is assumed and trusted.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -uo pipefail
PARTS="config enabled decode fdecode reset jump arith pmp fetch access atomic cbo prefetch chain step fp fpaccess"
# the parts that are too large for one certificate; the others have no second solver
[ "${SECOND:-0}" = 0 ] || PARTS="fetch access atomic cbo prefetch step fp fpaccess"
# the classes of ../units/sail/extract.py; a run compares the two lists
CLASSES="upper itype addiw shifti shiftiw addsub slt logic shift addsubw shiftw zba rori rotw rot logicn minmax extend bytes cpop cpopw clz clzw
  ctz ctzw bitimm bit pack czero clmul clmulh clmulr xperm8 xperm4 aesenc aesdec aeskey sha256 sha512s sha512g"
only=" ${ONLY:-$PARTS} "
steps() { # the names of the results of the parts that run
  local part class
  for part in $PARTS; do
    [[ "$only" == *" $part "* ]] || continue
    [ "${SECOND:-0}" = 0 ] || { echo "sail $part with yices"; continue; }
    case $part in
      config | reset) echo "sail $part" ;;
      arith) for class in $CLASSES; do printf '%s\n' "sail arith $class" "certificate sail arith $class" "sail arith $class covers"; done ;;
      *) printf '%s\n' "sail $part" "sail $part covers" "certificate sail $part"
        [ $part != fp ] || printf '%s\n' "sail fp calls" "certificate sail fp calls" ;;
    esac
  done
}
if [ "${1:-}" = --steps ]; then steps; exit 0; fi
[ $# -ge 2 ] || { echo "usage: check.sh --steps | check.sh <sail-riscv 0.17.1 checkout> <output directory> [jobs]"; exit 1; }
checkout=$(realpath "$1") || exit 1
model=$checkout/model
mkdir -p "$2"
out=$(cd "$2" && pwd)
jobs=${3:-2}
. "$(dirname "$0")/lib.sh"
spec=$(realpath -m "${SPEC:-$mine/../coreall}")
compared="rv64gc_spec.sv rv64gc_priv.sv rv64gc_fpspec.sv pmp_model.sv"    # all that these proofs read there
for file in $compared; do [ -f "$spec/$file" ] || echo "There is no $spec/$file"; done
# shellcheck disable=SC2086
(cd "$spec" && sha256sum $compared) 2> /dev/null | tee "$out/spec.sha256"
mmu=$(realpath "${MMU:-$mine/../mmu}")
units=$(realpath "${UNITS:-$mine/../units}")

declare -A text=(
  [config]="that sail.json and config.vh describe the same processor"
  [enabled]="table.sail, which extensions are enabled"
  [decode]="which of all words are legal, and which instruction each one is"
  [fdecode]="which floating-point words are legal, for the RTL of fctrl.sv"
  [reset]="the first state: Sail's reset() gives a state that satisfies the invariant of step"
  [jump]="jumps, branches, fences and hints from any even PC"
  [arith]="integer instructions, in 40 classes"
  [pmp]="pmp_model.sv, which the other proofs replace by any answer"
  [fetch]="instruction fetch, its access and page faults, and the second half in another line or page"
  [access]="loads and stores, misaligned addresses, two pages, access and page faults, and the memory map"
  [atomic]="LR, SC and the AMOs"
  [cbo]="CBO.ZERO, CBO.CLEAN, CBO.FLUSH and CBO.INVAL"
  [prefetch]="that prefetches do nothing"
  [chain]="which CSRs exist, by the official function without extract.py's division into a chain"
  [fp]="floating-point instructions: registers read and written, flags and FS, for any arithmetic"
  [fpaccess]="floating-point loads and stores"
  [step]="CSR access, traps, MRET, SRET, interrupts, delegation and WFI"
)

export_part() { # part: extract the official model, and export wally_<part>
  local part=$1 project=$out/project/$1 top=wally_$1
  [ "$part" != chain ] || top=is_CSR_accessible
  if [ "${REUSE:-0}" = 0 ] || [ ! -f "$out/$part/wallyspec.sv" ]; then
    mkdir -p "$out/project"
    case $part in
      decode) python3 "$mine/decode.py" "$model" "$project" ;;
      pmp) python3 "$mmu/sail/extract.py" "$model" "$project" "$out/sail.json" ;;
      *) python3 "$mine/extract.py" "$model" "$project" "$part" "$out/sail.json" ;;
    esac > "$out/$part.extract.txt" 2>&1 || return 1
  fi
  export_sv "$part" "$project" "$top" || return 1
  [ "$part" != decode ] || cp "$project/clauses.svh" "$out/decode/"
}
run() { # part
  local part=$1 start=$SECONDS exported=0
  case $part in
    config) python3 "$mine/config_check.py" "$out/sail.json" "$root/config/rv64gc/config.vh" > "$out/config.log" 2>&1
      report $? "sail config" "$out/config.log"; return ;;
    enabled) "$mine/enabled.sh" "$checkout" "$out/enabled" || failed=1; return ;;
    reset) mkdir -p "$out/project"
      timeout "$limit" python3 "$mine/reset.py" "$model" "$out/project/reset" "$out/sail.json" > "$out/reset.log" 2>&1
      report $? "sail reset" "$out/reset.log"; return ;;
    arith) [ "$(python3 -B "$units/sail/extract.py" --list arith | xargs)" = "$(echo $CLASSES)" ] ||
        { echo "arith did not run: $units/sail/extract.py has other classes than check.sh"; failed=1; return; }
      # its names are those of ../units
      UNITS=$units SPEC=$spec "$mine/arith.sh" "$checkout" "$out/arith" "$jobs" | sed -uE 's/^(PASS|FAIL) (\w+) +\(bitwuzla\)/\1 sail arith \2/
        s/^CHECKED (\w+) *$/CHECKED certificate sail arith \1/; s/^FAIL (\w+) +\(certificate\)/FAIL certificate sail arith \1/; s/^(PASS|FAIL) (\w+) covers/\1 sail arith \2 covers/
        s/^FAIL (build|arith) (\w+)( export)?:/FAIL sail arith \2: export or build,/; s/^FAIL (\w+) +build:/FAIL sail arith \1: build,/'
      [ "${PIPESTATUS[0]}" = 0 ] || failed=1
      return ;;
    fdecode) mkdir -p "$out/fdecode" && cp "$out/decode"/{spec.sv,tops,*.svh} "$out/fdecode/" || { report 1 "sail fdecode" "the export of decode"; return; } ;;
    fp*) [ -n "$(fpspec)" ] || { echo "FAIL sail $part: the specification has no rv64gc_fpspec.sv"; failed=1; return; } ;;&
    *) export_part "$part" || { report 1 "sail $part" "the export in $out/$part.extract.txt and $out/$part/sail.log"; return; } ;;
  esac
  exported=$((SECONDS - start))
  # shellcheck disable=SC2046
  build "$part" "${part}_equiv" $(sources "$part") "$mine/${part}_equiv.sv" || { report 1 "sail $part" "the build in $out/$part/build.out"; return; }
  if [ "${SECOND:-0}" != 0 ]; then second "$part"; else solve "$part"; confirm "$part"; fi
  echo "     $part: Sail export $exported s, everything $((SECONDS - start)) s"
}

# no step can use an old result
rm -f "$out/cells.done"
for part in $PARTS; do
  [[ "$only" != *" $part "* ]] || [ "${REUSE:-0}" != 0 ] || rm -rf "${out:?}/$part" "$out/project/$part" "$out/$part.extract.txt"
done

main() {
  python3 "$here/config.py" "$root/config/rv64gc/act/sail.json" "$out/sail.json" || exit 1
  (cd "$mine" && grep -nE '\bassume *\(' ./*.sv ./*.svh | grep -vE '^[^:]*:[0-9]*: *//' | sed 's/^\.\//ASSUME /')
  # arith has jobs of its own, and fdecode uses the export of decode, so they run by themselves
  pids=()
  for part in config fetch prefetch jump chain decode enabled reset pmp cbo access atomic fpaccess fp step; do
    [[ "$only" == *" $part "* ]] || continue
    while [ "$(jobs -rp | wc -l)" -ge "$jobs" ]; do sleep 1; done
    echo "== $part, ${text[$part]}"
    (run $part; exit $failed) &
    pids+=($!)
  done
  for pid in "${pids[@]}"; do wait $pid || failed=1; done
  for part in fdecode arith; do
    [[ "$only" == *" $part "* ]] || continue
    echo "== $part, ${text[$part]}"
    run $part
  done
  return $failed
}
main | tee "$out/steps.log"
failed=${PIPESTATUS[0]}

# nobody changed the specification during the run
(cd "$spec" && sha256sum --quiet -c "$out/spec.sha256") || { echo "The specification has changed during this run"; failed=1; }

# what rests on the first solver only
if [ "${SECOND:-0}" = 0 ]; then
  for part in $LARGE; do
    [[ "$only" == *" $part "* ]] || continue
    if [ -f "$out/$part/one_solver.txt" ]; then sed "s/^/ONE SOLVER sail $part: /" "$out/$part/one_solver.txt"; else echo "ONE SOLVER sail $part: at most, no certificates were made"; fi
  done
fi

# every step has exactly one result
sed -nE 's/^(PASS|CHECKED|FAIL) ([^:]+).*/\2/p' "$out/steps.log" | sort > "$out/steps.done"
while read -r step; do
  case $(grep -cxF -- "$step" "$out/steps.done") in
    1) ;;
    0) echo "FAIL $step: no result"; failed=1 ;;
    *) echo "FAIL $step: more than one result"; failed=1 ;;
  esac
done < <(steps)
while read -r step; do echo "FAIL $step: not in the list of steps"; failed=1; done < <(steps | grep -vxFf - "$out/steps.done" | sort -u)
! grep -q '^FAIL ' "$out/steps.log" || failed=1

if [ "${MUTANTS:-0}" != 0 ]; then . "$mine/mutants.sh"; fi
exit $failed
