#!/usr/bin/env bash
# mutants.sh: show that the proofs can fail.  Each mutant is one change to a scratch copy of the RTL, or with "model:" of a model that stands for RTL.
# usage: mutants.sh <sail-riscv checkout> <output directory of check.sh> <jobs> [name...]      uses the exports of check.sh
# Results, strongest first:
#   RESET      a run from reset breaks a theorem, or the proof has no state and an input breaks it
#   INDUCTION  only the induction fails, which may start from a state that no run reaches
#   MISSED     everything passes.  Exit code 1
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -uo pipefail
cd "$(dirname "$0")" || exit 1
model=$(realpath "$1")/model; base=$(realpath "$2"); jobs=$3; shift 3
only=" $* "
work=$base/mutants
mkdir -p "$work"
. ./lib.sh
. ./sail.sh
limit=${BMCTIME:-1800}
broken() { grep -ao 'Assert failed in [a-z_]*: .*' "$1" | sed 's/.*: //; s/ (.*//' | sort -u; }

mutant() { # name, proof, file, sed expression
  local name=$1 proof=$2 file=$3 d=$work/$1 top script smt2 claim ind dir=. from=$root/src to
  rm -rf "$d"; mkdir -p "$d"; cp -rL "$root/src" "$d/src"      # -L: never a link to the real files
  if [ -L "$d/src" ] || [ "$d/src/cvw.sv" -ef "$root/src/cvw.sv" ]; then echo "ERROR $name: not a copy"; return; fi
  to=$d/src
  if [[ $file = model:* ]]; then                                # the proof files are copied too, and used from there
    file=${file#model:}; dir=$d/formal/rv64gc/mmu; from=$here; to=$dir
    mkdir -p "$dir"; cp -L "$here"/*.sv "$here"/*.svh "$here"/*.sh "$dir/"
    ln -s "$root/config" "$d/config"; ln -s "$root/formal/rv32imc" "$d/formal/rv32imc"
  fi
  sed -i -E "$4" "$to/$file"
  if cmp -s "$to/$file" "$from/$file"; then echo "ERROR $name: the change does not apply"; return; fi
  if [ $proof = bpred ]; then
    "$dir/bpred_any.sh" "$d/proof" "$d/src" > "$d/build.txt" 2>&1
    if grep -q '^PASS' "$d/build.txt" && grep -q '^FAIL' "$d/build.txt" && ! grep -q ERROR "$d"/proof/*.log; then echo "RESET $name: breaks $(sed -n 's/^FAIL bpred: \(.*\): see.*/\1/p' "$d/build.txt")"
    elif grep -q '^FAIL' "$d/build.txt"; then echo "ERROR $name: does not build"; else echo "MISSED $name"; fi
    rm -rf "$d/src" "$d/formal"; return
  fi
  if [[ $proof = wally_* ]]; then
    out=$base; SRC=$d/src DIR=$d/proof compare $proof > "$d/build.txt" 2>&1
  else
    top=$proof; script=build.sh; DEFS=""
    case $proof in
      tlb_refine) DEFS=-DSAMEMODE ;;
      tlb_on)     top=tlb_refine; DEFS="-DSAMEMODE -DONMODEL" ;;
      pmp_any)    top=pmp_any_refine ;;
      *_walk)     script=build_walk.sh ;;
      moves)      script=build_walk.sh; top=ifu_walk; DEFS=-DMOVES ;;
      core_ctl)   script=build_core.sh ;;
      bus_time)   script=build_bus.sh ;;
    esac
    DEFS=$DEFS "$dir/$script" $top "$d/proof" "$d/src" > "$d/build.txt" 2>&1
  fi
  rm -rf "$d/src" "$d/formal"
  smt2=$(ls "$d"/proof/*.smt2 2> /dev/null | grep -v theorem | head -1); bmc=$smt2
  [ ! -f "${smt2%.smt2}.theorem.smt2" ] || bmc=${smt2%.smt2}.theorem.smt2       # only the theorems count from reset
  if [ -z "$smt2" ]; then echo "ERROR $name: does not build"; return; fi
  smt bitwuzla "$bmc" "$d/run.log" -t "${CYCLES:-$(case $proof in hptw_refine) echo 18 ;; lsu_walk) echo 17 ;; ifu_walk) echo 18 ;; core_ctl) echo 15 ;; moves) echo 10 ;; *) echo 5 ;; esac)}"
  claim=$(broken "$d/run.log" | grep -E '(^|\.)(thm|req)_' | head -1)       # a req_ that is asserted is a rule of the cache contract
  [ -n "$claim" ] || [ "$bmc" != "$smt2" ] || claim=$(broken "$d/run.log" | head -1)       # no state: every assertion is a theorem
  if [ -n "$claim" ]; then echo "RESET $name: breaks $claim"; return; fi
  smt bitwuzla "$smt2" "$d/ind.log" -i -t 1
  ind=$(broken "$d/ind.log" | tr '\n' ' ')
  if [ -n "$ind" ]; then echo "INDUCTION $name: $ind"
  elif grep -aq 'Status: PASSED' "$d/ind.log" && grep -aq 'Status: PASSED' "$d/run.log"; then echo "MISSED $name"
  else echo "ERROR $name: no answer"; fi
}
running=0
while IFS='|' read -r name proof file expr; do
  [ "$only" != "  " ] && [[ "$only" != *" $name "* ]] && continue
  if [ $running -ge "$jobs" ]; then wait -n; running=$((running - 1)); fi
  mutant "$name" "$proof" "$file" "$expr" > "$work/$name.txt" 2>&1 < /dev/null &
  echo "$name" >> "$work/names.$$"
  running=$((running + 1))
done < mutants.txt
wait
code=0
while read -r name; do
  cat "$work/$name.txt"
  grep -qE '^(RESET|INDUCTION) ' "$work/$name.txt" || code=1
done < "$work/names.$$"
rm -f "$work/names.$$"
exit $code
