#!/usr/bin/env bash
# check.sh: check every part of the rv64gc cache proof from source, and print what it assumes
# usage: check.sh --steps | check.sh <sail-riscv checkout> <output directory> <jobs>
# Follows the contract in formal/README.md.  No step here compares with Sail, so the first argument is not used.
# MUTANTS=1    also run mutants.sh, which takes hours
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
certify=$here/../../common/certify.sh
tops="dcache icache fencei ebu"

if [ "${1:-}" = --steps ]; then
  for size in tag dcache icache; do
    printf "array $size %s\n" "base (bitwuzla)" "induction (bitwuzla)" "cover (bitwuzla)" "base (yices)" "induction (yices)"
  done
  for top in $tops; do printf "$top %s\n" build "first cycles" induction; done
  printf '%s\n' "dcache covers" "dcache FENCE.I cover" "icache covers" "icache deep covers" "fencei covers, small cache" \
    "fencei fails without the flush, small cache" "fencei fails without the invalidation, small cache" "ebu covers" "ebu mutants" \
    "ebu assumes of the managers only what both caches prove"
  for top in $tops; do printf "certificate $top.%s\n" base step; done
  exit
fi

[ $# = 3 ] || { echo "usage: check.sh --steps | check.sh <sail-riscv checkout> <output directory> <jobs>"; exit 1; }
for tool in yosys yosys-smtbmc bitwuzla yices-smt2 cadical cake_lpr python3; do
  command -v $tool > /dev/null || { echo "check.sh: $tool is not on PATH"; exit 1; }
done
out=$(realpath -m "$2")
jobs=$3
cd "$here" || exit 1
mkdir -p "$out"
rm -rf "$out"/{mem,dcache,icache,fencei,ebu,ebumutants,guide,small,noflush,noinval,cert,result}   # so that no step can use an old result
mkdir -p "$out/result"

step() { # name, log file, command
  local name=$1 log=$2
  shift 2
  mkdir -p "$(dirname "$log")"
  if "$@" > "$log" 2>&1; then echo "PASS $name"; else echo "FAIL $name: see $log"; return 1; fi
}
smt() { timeout 7200 yosys-smtbmc -s bitwuzla --presat "$@"; }
covers() { TIMEOUT=14400 ./cover.sh "$@"; }
certificate() { # certify.sh stops at the first part that fails, so report every part
  timeout 14400 "$certify" "$out/$1/$1_refine.il" 1 "$out/cert/$1" > "$out/result/cert.$1" 2>&1
  local part line code=0
  for part in base step; do
    line=$(grep -m1 " certificate $1.$part" "$out/result/cert.$1") || line="FAIL certificate $1.$part: no result"
    echo "$line"; [[ $line = CHECKED* ]] || code=1
  done
  return $code
}
# the proof without one half of FENCE.I has to break the theorem in a run from reset
fails() { # output directory, macro
  DEFS="-DSMALL -D$2" ./build.sh fencei_refine "$1" || return 1
  smt -t 20 "$1/fencei_refine.theorem.smt2" > "$1/bmc.log" 2>&1
  grep -a 'Assert failed in fencei_refine: .*thm_' "$1/bmc.log"
}

# build.sh makes thm_man_* of each cache from the text of ebu_refine.sv.  Here the built designs are compared, by name
names() { sed -n "s/^ *cell [\$]$1 .*# *//p" "$2" | sort; }          # kind of cell, design
managers() {
  local cache manager rule missing=0
  names assume "$out/ebu/ebu_refine.il" | grep -v '^.req_reset$' > "$out/result/managers.ebu"
  [ "$(wc -l < "$out/result/managers.ebu")" = 14 ] || { echo "not 7 rules for each of 2 managers"; return 1; }
  while IFS=. read -r manager rule; do
    cache=dcache; [ "$manager" = '\ifu' ] && cache=icache
    names assert "$out/$cache/${cache}_refine.il" | grep -qxF "\\man.thm_man_${rule#req_}" || { echo "${cache}_refine.sv does not prove $manager.$rule"; missing=1; }
  done < "$out/result/managers.ebu"
  return $missing
}

echo "== Build"
for top in dcache icache fencei; do step "$top build" "$out/$top/build.txt" ./build.sh ${top}_refine "$out/$top" || touch "$out/result/failed"; done
step "ebu build" "$out/ebu/build.txt" ebu/build.sh "$out/ebu" || touch "$out/result/failed"
step "ebu assumes of the managers only what both caches prove" "$out/result/managers" managers || touch "$out/result/failed"
DEFS=-DGUIDE ./build.sh dcache_refine "$out/guide" > "$out/result/guide.txt" 2>&1
DEFS=-DSMALL ./build.sh fencei_refine "$out/small" > "$out/result/small.txt" 2>&1

# the steps are independent now: run at most $jobs of them at a time
running=0
job() {
  if [ $running -ge "$jobs" ]; then wait -n; running=$((running - 1)); fi
  { "$@" || touch "$out/result/failed"; } &
  running=$((running + 1))
}
echo "== The cache arrays of the RTL do what ram_model.sv allows"
job ./mem.sh "$out/mem"
echo "== The caches, the bus interface, FENCE.I with both caches, and ebu"
for top in $tops; do
  job step "$top first cycles" "$out/$top/base.log" smt -t 5 "$out/$top/${top}_refine.smt2"
  job step "$top induction" "$out/$top/induction.log" smt -i -t 1 "$out/$top/${top}_refine.smt2"
done
echo "== Covers: the cases of the theorems are reached from reset"
job step "dcache covers" "$out/result/dcache.cover" covers "$out/dcache" dcache_refine 40 'n:*cov_* n:*cov_fencei* %d'
job step "dcache FENCE.I cover" "$out/result/guide.cover" covers "$out/guide" dcache_refine 300 'n:*cov_fencei*' fencei
job step "icache covers" "$out/result/icache.cover" covers "$out/icache" icache_refine 40 'n:*cov_* n:*cov_evict* %d'
job step "icache deep covers" "$out/result/icache.deep" covers "$out/icache" icache_refine 75 'n:*cov_evict*' deep
job step "fencei covers, small cache" "$out/result/fencei.cover" covers "$out/small" fencei_refine 60
job step "fencei fails without the flush, small cache" "$out/result/noflush" fails "$out/noflush" NOFLUSH
job step "fencei fails without the invalidation, small cache" "$out/result/noinval" fails "$out/noinval" NOINVAL
job step "ebu covers" "$out/result/ebu.cover" covers "$out/ebu" ebu_refine 24
job step "ebu mutants" "$out/result/ebu.mutants" ebu/mutants.sh "$out/ebumutants"
echo "== Second solver, with proofs checked by cake_lpr"
for top in $tops; do job certificate $top; done
if [ "${MUTANTS:-0}" = 1 ]; then job ./mutants.sh "$out/mutants"; fi
wait

echo "== Assumptions in the proof files"
grep -nE '\bassume\b|`CACHE_REQ \(' *.sv *.svh ebu/*.sv | grep -vE '^[^:]*:[0-9]*: *//' | sed 's/^/ASSUME /'
echo "== Everything else that is trusted is listed in README.md"
if [ -e "$out/result/failed" ]; then echo "SOME STEPS FAILED"; exit 1; fi
echo "ALL STEPS PASSED"
