#!/usr/bin/env bash
# certify.sh: prove a design by k-induction again with CaDiCaL, and check its proofs with cake_lpr
# usage: certify.sh [-r] <design.il> <k> <output prefix>
# It is ../../common/certify.sh for large designs and for designs with the uninterpreted PMP function, whose rule uf_cnf.py adds.
# -r             the step part has only the steps with reset = 1 in one of their cycles, as in induct.py -r
# Prints CHECKED or FAIL with a reason for "certificate <name>.base" and for "certificate <name>.step", also when it stops early.
# DISK=<GiB>     largest proof file, default 100.  This much must be free, and ulimit holds the proof to it.  The proofs are deleted at the end
# SOLVETIME=<s>, CHECKTIME=<s>  limits for one run of CaDiCaL (default 4 h) and of cake_lpr (default 2 h)
# HEAP=<MiB>     heap of cake_lpr, default 8000.  Its own default of 4096 is too small for the core with floating point
# SHARES=<n>     prove the step in n shares, each for a part of the claims.  JOBS of them run at a time (default 1), but only one cake_lpr
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
only=()
if [ "${1:-}" = -r ]; then only=(-r); shift; fi
[ $# = 3 ] || { echo "usage: certify.sh [-r] <design.il> <k> <output prefix>"; exit 1; }
il=$1 k=$2 out=$(realpath -m "$3")
name=$(basename "$out")
shares=${SHARES:-1} jobs=${JOBS:-1} disk=${DISK:-100} heap=${HEAP:-8000} solvetime=${SOLVETIME:-14400} checktime=${CHECKTIME:-7200}
proofs=$out.proof                              # next to the results, because /tmp may be small
declare -A said=()
why="certify.sh stopped early"

finish() { # each part gets its line, whatever happens
  local part
  for part in base step; do [ -n "${said[$part]:-}" ] || echo "FAIL certificate $name.$part: $why"; done
  rm -rf "$proofs"
  rm -f "$out".{base,step}.cnf.*
}
trap finish EXIT
trap 'why="stopped by a signal"; kill $(jobs -p) 2> /dev/null; exit 1' INT TERM HUP
stop() { why=$1; exit 1; }

# one <cnf> <logs>: refute one CNF file and check the proof; on failure the reason is in <logs>.why
one() {
  local cnf=$1 log=$2 proof code=0 start=$SECONDS solved size
  proof=$proofs/$(basename "$log").lrat
  { (ulimit -c 0; ulimit -f $((disk * 1024 * 1024)); exec timeout "$solvetime" cadical -q --lrat --no-binary "$cnf" "$proof") > "$log.log" 2>&1 || code=$?; } 2> /dev/null
  solved=$((SECONDS - start))
  case $code in
    20) ;;
    10) echo "cadical finds a counterexample, see $log.log" > "$log.why"; return 1 ;;
    124) echo "cadical gives no answer in $solvetime s" > "$log.why"; return 1 ;;
    153) echo "the proof is larger than $disk GiB" > "$log.why"; return 1 ;;
    *) echo "cadical exit $code, see $log.log" > "$log.why"; return 1 ;;
  esac
  size=$(stat -c %s "$proof") start=$SECONDS code=0
  (flock 9; exec timeout "$checktime" cake_lpr --CML_HEAP_SIZE="$heap" "$cnf" "$proof") 9> "$proofs/lock" > "$log.check" 2>&1 || code=$?
  rm -f "$proof"
  if [ "$code" = 124 ]; then echo "cake_lpr gives no answer in $checktime s" > "$log.why"; return 1; fi
  if [ "$code" != 0 ] || ! grep -qx "s VERIFIED UNSAT" "$log.check"; then
    echo "cake_lpr exit $code: $(tail -1 "$log.check" | cut -c1-120), see $log.check" > "$log.why"; return 1
  fi
  echo "cadical $solved s, proof $((size / 1000000)) MB, cake_lpr with its wait $((SECONDS - start)) s" > "$log.times"
}

for tool in yosys cadical cake_lpr python3 flock; do command -v $tool > /dev/null || stop "$tool is not on PATH"; done
mkdir -p "$(dirname "$out")"
rm -rf "$proofs"
rm -f "$out".{aag,ys,yosys.log,cnf.log} "$out".{base,step}.*
mkdir "$proofs" || stop "cannot write next to $out"
atonce=$((jobs < shares ? jobs : shares))
free=$(df --output=avail -k "$proofs" | tail -1)
[ "$free" -ge $((disk * atonce * 1024 * 1024)) ] || stop "$((free / 1024 / 1024)) GiB of disk are free and $((disk * atonce)) are needed, see DISK"
cat > "$out.ys" << EOF
read_rtlil $il
chformal -cover -remove
expose w:*UfKey w:*UfRes
dffunmap
techmap
dffunmap
aigmap
opt_clean -purge
write_aiger -ascii -symbols $out.aag
EOF
yosys -q -s "$out.ys" > "$out.yosys.log" 2>&1 || stop "yosys failed, see $out.yosys.log"
{ python3 "$here/../../common/induct.py" "$out.aag" "$k" "$out.base.cnf" "$out.step.cnf" &&
  python3 "$here/uf_cnf.py" "$out.aag" "$k" "$out.base.cnf" &&
  python3 "$here/uf_cnf.py" "$out.aag" $((k + 1)) "$out.step.cnf" "${only[@]}" -s "$shares"; } > "$out.cnf.log" 2>&1 || stop "cannot write the CNF files, see $out.cnf.log"
sed "s/^/  /" "$out.cnf.log"

for part in base step; do
  # without the goal there must be a solution, or a contradiction in the assumptions would prove everything
  code=0
  timeout "$solvetime" cadical -q -n "$out.$part.cnf.0" > "$out.$part.free.log" 2>&1 || code=$?
  [ "$code" = 10 ] || stop "$part: cadical exit $code in place of 10 for the assumptions alone"
  if [ $part = base ] || [ "$shares" = 1 ]; then one "$out.$part.cnf" "$out.$part"
  else
    for i in $(seq "$shares"); do
      while [ "$(jobs -rp | wc -l)" -ge "$jobs" ]; do wait -n; done
      one "$out.step.cnf.$i" "$out.step.$i" &
    done
    wait
  fi
  bad=$(cat "$out.$part".why "$out.$part".*.why 2> /dev/null | head -1)
  count=$(cat "$out.$part".times "$out.$part".*.times 2> /dev/null | wc -l)
  if [ -n "$bad" ] && [ $part = base ]; then
    echo "FAIL certificate $name.base: $bad"
    said[base]=1
    bad="not run, because the base part failed"
  fi
  [ -z "$bad" ] || stop "$bad"
  [ "$count" = "$([ $part = base ] && echo 1 || echo "$shares")" ] || stop "$part: $count parts have a result"
  sed "s/^/  $name.$part: /" "$out.$part".times "$out.$part".*.times 2> /dev/null
  echo "CHECKED certificate $name.$part"
  said[$part]=1
done
