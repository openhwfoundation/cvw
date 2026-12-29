# shellcheck shell=bash
# lib.sh: the steps shared by check.sh and mutants.sh.  Source it and set out first.
# Prints PASS, CHECKED or FAIL for each step, and sets failed=1 after any FAIL.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
failed=0
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
root=$(cd "$here/../../.." && pwd)
limit=${LIMIT:-14400}                # seconds for each solver run
# cake_lpr runs with its default heap of 4 GB and stack of 4 GB, which is enough for the proofs here

report() { # exit code, name, log
  if [ "$1" = 0 ]; then echo "PASS $2"; else echo "FAIL $2: see $3"; failed=1; fi
}

quiet() { sed -e 's/^.*\x08##/##/' | grep -v 'seconds)'; }    # drop the progress spinner of yosys-smtbmc

smt() { # solver, smt2 file, log, options of yosys-smtbmc
  local solver=$1 file=$2 log=$3
  shift 3
  timeout "$limit" yosys-smtbmc -s "$solver" --presat "$@" "$file" 2>&1 | quiet > "$log"
  grep -q 'Status: PASSED' "$log"
}

build() { # name, top
  local script=build.sh
  [[ $2 != *_walk ]] || script=build_walk.sh
  [ $2 != core_ctl ] || script=build_core.sh
  [ $2 != bus_time ] || script=build_bus.sh
  "$here/$script" "$2" "$out/$1" ${SRC:+"$SRC"} > "$out/$1.build.txt" 2>&1
  report $? "$1 build" "$out/$1.build.txt"
}

# comb: every assertion holds in any state and for any inputs, so no induction is needed.  All registers start with arbitrary values.
comb() { # name, top, solver
  smt "$3" "$out/$1/$2.smt2" "$out/$1/comb.$3" -i -t 1
  report $? "$1 any state ($3)" "$out/$1/comb.$3"
}

induct() { # name, top, solver, cycles of the base case
  smt "$3" "$out/$1/$2.smt2" "$out/$1/base.$3" -t "$4"
  report $? "$1 first cycles ($3)" "$out/$1/base.$3"
  smt "$3" "$out/$1/$2.smt2" "$out/$1/induction.$3" -i -t 1
  report $? "$1 induction ($3)" "$out/$1/induction.$3"
}

covers() { # name, top, cycles
  smt bitwuzla "$out/$1/$2.smt2" "$out/$1/cover" -c -t "$3"
  report $? "$1 covers" "$out/$1/cover"
}

certificate() { # name, top
  local part line
  timeout "$limit" "$here/../../common/certify.sh" "$out/$1/$2.il" 1 "$out/$1/cert/$1" > "$out/$1/cert.log" 2>&1
  for part in base step; do
    line=$(grep -m1 " certificate $1.$part" "$out/$1/cert.log") || line="FAIL certificate $1.$part: no result, see $out/$1/cert.log"
    echo "$line"
    [[ $line = CHECKED* ]] || failed=1
  done
}
