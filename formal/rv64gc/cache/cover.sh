#!/usr/bin/env bash
# cover.sh: show that the cases of a theorem are reached from reset, so that the proof is not vacuous
# usage: cover.sh <directory with the .il file> <top module> <depth> [select expression of the covers to keep] [name]
# TRACE=1 also writes a waveform of each cover, which takes longer than the search for a deep one
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -uo pipefail
out=$1; top=$2; depth=$3; keep=${4:-n:*cov_*}; name=${5:-cover}
yosys -q -p "read_rtlil $out/$top.il
  chformal -assert -remove
  select -set keep $keep
  delete t:\$cover @keep %d
  opt_clean -purge
  dffunmap
  write_smt2 -wires $out/$name.smt2" || { echo "FAIL $name: does not build"; exit 1; }
timeout ${TIMEOUT:-7200} yosys-smtbmc -s bitwuzla --presat -c -t "$depth" ${TRACE:+--dump-vcd "$out/$name%.vcd"} "$out/$name.smt2" > "$out/$name.log" 2>&1
code=$?
grep -oE '(Reached cover|Unreached cover).*' "$out/$name.log" | sort -u
if [ $code = 0 ]; then echo "PASS $name: all $(grep -c 'Reached cover' "$out/$name.log") reached"; else echo "FAIL $name: exit code $code, see $out/$name.log"; exit 1; fi
