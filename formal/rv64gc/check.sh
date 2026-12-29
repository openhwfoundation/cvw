#!/usr/bin/env bash
# check.sh: run every part of the rv64gc proof from source, then the comparison of the parts, and print the assumptions that are left
# usage: check.sh --steps | check.sh <sail-riscv 0.17.1 checkout> <output directory> <jobs>
# Follows the contract in formal/README.md.  README.md says what the parts prove together.  Every part reads the files of this tree.
# A part that is not in this tree fails, so the whole does not pass before all of them are here.
# ACL2_DIR=<dir>   has ACL2 8.7 (sbcl, bld/acl2-8.7); default: acl2 beside the sail-riscv checkout
# MUTANTS=1        also check that changes to the RTL and to the specification are caught, which takes many hours
# RESUME=1         go on after a run of this command that was interrupted.  A part is kept only if it had passed as a whole, all parts before it are kept, and its sources,
#                  the tools and every file of its output are as they were.  Each kept step says so, with the time of its run, and so does the last line
# ONLY="fpu join"  run only these parts and keep the outputs of the others.  This is for work on one part, and always ends with an error
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
export PYTHONDONTWRITEBYTECODE=1
# In this order: reading/ needs the certified books of fp, and join/ the outputs of all others.
parts="fp cache mmu units fpu coreall why sail reading join"
books=("every book on arithmetic, comparison and conversion" "every book on division and square root")     # the steps of fp

is_here() { if [ "$1" = fp ]; then [ -x "$here/../fp/acl2/check.sh" ] && [ -x "$here/../fp/acl2-divsqrt/check.sh" ]; else [ -x "$here/$1/check.sh" ]; fi; }
part_steps() { if [ "$1" = fp ]; then printf '%s\n' "${books[@]}"; else "$here/$1/check.sh" --steps; fi; }

if [ "${1:-}" = --steps ]; then
  list=$(mktemp)
  trap 'rm -f "$list"' EXIT
  echo "tree is as collected"
  for p in $parts; do
    echo "$p is in this tree"
    if is_here "$p"; then part_steps "$p" > "$list"; python3 "$here/steps.py" --names "$p" "$list"; echo "$p ends without an error"; fi
  done
  printf '%s\n' "every build reads only this tree" "inputs did not change during the run"
  exit
fi

[ $# = 3 ] || { echo "usage: check.sh --steps | check.sh <sail-riscv 0.17.1 checkout> <output directory> <jobs>"; exit 1; }
for tool in yosys yosys-smtbmc bitwuzla yices-smt2 z3 cvc5 sail cadical cake_lpr python3; do
  command -v $tool > /dev/null || { echo "check.sh: $tool is not on PATH"; exit 1; }
done
sail=$(realpath "$1") || exit 1
out=$(realpath -m "$2")
jobs=$3
only=" ${ONLY:-$parts} "
[ -n "${ONLY:-}" ] && partial=1 || partial=0
resume=${RESUME:-0}
[ "$resume" = 0 ] || [ $partial = 0 ] || { echo "check.sh: RESUME and ONLY do not go together"; exit 1; }
MUTANTS=${MUTANTS:-0}
export ACL2_DIR=${ACL2_DIR:-$sail/../acl2}
# Settings of the parts that would leave something out, use something again, or take a file from another place
unset ONLY RESUME REUSE EXPORT CLASSES PARTS PART KINDS SOLVER DEFINES DEFS GROUPS_ LIMIT SECOND_LIMIT SPEC UNITS SRC CONFIG DIRS FP TRACE ONLY1 ONLY2 BMC BMC_COMMIT \
  SAILFLAGS SMALL_DCACHE FREE_IN_RESET GUIDE VECTORS MUTANT MUTANT_STEP CYCLES DIR EXTRA INDUCT KEEP MORE NOIND PROBE REGFILE SECOND SHARE SOLVERS TIMEOUT WITHOUT \
  JOBS ACL2 TOOLS BUILD SBCL_HOME CORE WFI_BIT CHECKTIME SOLVETIME CERTIFICATE_LIMIT SECOND_TOTAL
export MUTANTS BMCTIME=${BMCTIME:-10800}       # seconds for one search.  walk_blame of coreall/ took 90 minutes, and the defaults of the parts are shorter
export CACHE=$here/cache MMU=$here/mmu FPU=$here/fpu                       # coreall has copies of its own, which it does not use then
export BOOKS=$out/fp/acl2 BOOKS_DIVSQRT=$out/fp/acl2-divsqrt               # what acl2/check.sh and acl2-divsqrt/check.sh leave for reading/
mkdir -p "$out/result"
# every program that this starts holds the lock too, so nothing of an old run can still write here
exec 8> "$out/result/lock"
flock -n 8 || { echo "check.sh: another run, or a program that it left behind, still works in $out"; exit 1; }
# the parts read each other's outputs there, and a link could lead a build into somebody else's files
[ -z "$(find "$out" -maxdepth 2 -type l -print -quit)" ] || { echo "check.sh: there are links in $out"; exit 1; }
failed=0
report() { # exit code, step, reason
  if [ "$1" = 0 ]; then echo "PASS $2"; else echo "FAIL $2: $3"; failed=1; fi
}
inputs() {
  (cd "$root" && find src config formal -type f -not -path '*/work/*' -not -name '*.md' -not -name '*.pyc' -print0 | sort -z | xargs -0 sha256sum
   cd "$sail/model" && find . -name '*.sail*' -type f -print0 | sort -z | xargs -0 sha256sum) | sha256sum
}
tools() { # the programs and what they say about their version
  local t f w
  for t in yosys yosys-smtbmc bitwuzla yices-smt2 z3 cvc5 sail cadical cake_lpr python3; do
    f=$(realpath "$(command -v $t)")
    w=$(LC_ALL=C sed -n '2s/^exec "\([^"]*\)".*/\1/p' "$f")                   # a script that only starts the program
    sha256sum "$f" ${w:+"$w" "$(dirname "$w")/../libexec/$t"}
  done
  for t in yosys bitwuzla yices-smt2 z3 cvc5 sail cadical python3; do $t --version 2>&1 | head -2; done
  sha256sum "$ACL2_DIR"/bld/acl2-8.7/saved_acl2*
}
outputs() { # part: every file and link that it left, and its log
  (cd "$out" && { find "$1" -type f -print0; printf '%s\0' "result/$1.log" "result/$1.steps"; } | LC_ALL=C sort -z | xargs -0 sha256sum && find "$1" -type l -printf '%p %l\n' | LC_ALL=C sort) | sha256sum
}
stamp() { printf 'inputs %s\ntools %s\nmutants %s\noutputs %s\n' "$before" "$programs" "$MUTANTS" "$(outputs "$1")"; }     # part
run_part() { # part
  case $1 in
    fp)
      failed=0
      mkdir -p "$BOOKS" "$BOOKS_DIVSQRT"
      export JOBS=$jobs
      TOOLS=$ACL2_DIR ACL2=$ACL2_DIR/bld/acl2-8.7/saved_acl2 BUILD=$BOOKS "$here/../fp/acl2/check.sh" > "$out/fp/acl2.log" 2>&1 && grep -qx 'PASS: all steps' "$out/fp/acl2.log"
      report $? "${books[0]}" "see $out/fp/acl2.log"
      TOOLS=$ACL2_DIR ACL2=$ACL2_DIR/bld/acl2-8.7/saved_acl2 BUILD=$BOOKS_DIVSQRT "$here/../fp/acl2-divsqrt/check.sh" > "$out/fp/acl2-divsqrt.log" 2>&1 && grep -qx 'PASS: all steps' "$out/fp/acl2-divsqrt.log"
      report $? "${books[1]}" "see $out/fp/acl2-divsqrt.log"
      [ $failed = 0 ] ;;
    # why/ changes models in its own copy of coreall/, and these three would put the unchanged ones back
    why) env -u CACHE -u MMU -u FPU CORE="$here/coreall" "$here/why/check.sh" "$sail" "$out/why" "$jobs" ;;
    sail) SPEC=$here/coreall "$here/sail/check.sh" "$sail" "$out/sail" "$jobs" ;;
    join) DIRS=$out/result/dirs.txt "$here/join/check.sh" "$sail" "$out/join" "$jobs" ;;
    *) "$here/$1/check.sh" "$sail" "$out/$1" "$jobs" ;;
  esac
}
# where the outputs and the sources of each part are, for join/
write_dirs() {
  local p sub
  echo "# written by check.sh: proof   output directory | directory of its sources"
  for p in cache mmu "units idiv mul decompress enabled int" fpu "coreall core pmp regfile" "why tlb scope program reset" sail "join models pmp_on spec_on"; do
    # shellcheck disable=SC2086 # the words are the part and its output directories
    set -- $p
    p=$1; shift
    [ -d "$here/$p" ] || continue
    if [ $# = 0 ]; then echo "$p $out/$p | $here/$p"; else for sub; do echo "$p $out/$p/$sub | $here/$p"; done; fi
  done
}

if [ -f "$root/SHA256SUMS" ]; then
  echo "== The parts of this tree (VERSIONS.txt)"
  cat "$root/VERSIONS.txt"
  (cd "$root" && sha256sum --check --quiet SHA256SUMS) > "$out/result/tree" 2>&1
  report $? "tree is as collected" "see $out/result/tree"
else
  report 0 "tree is as collected"
  echo "NOTE there is no SHA256SUMS to compare this tree with"
fi
before=$(inputs)
programs=$(tools 2> /dev/null | sha256sum)
started=$(date '+%F %H.%M.%S')
kept=" "
keep=$resume
for p in $parts; do
  [[ "$only" == *" $p "* ]] || continue
  if [ "$keep" = 1 ] && [ -f "$out/result/$p.done" ] && [ "$(sed 1d "$out/result/$p.done")" = "$(stamp "$p" 2> /dev/null)" ]; then kept+="$p "; continue; fi
  keep=0
  rm -rf "${out:?}/$p" "${out:?}/$p-mutants" "$out/result/$p".{done,steps,log}      # so that no step can use an old result
done
[ "$resume" = 0 ] || echo "NOTE this run goes on after an earlier one.  Kept from it:${kept% }.  All other parts run from nothing"
write_dirs > "$out/result/dirs.txt"
for p in $parts; do
  echo "######## $p"
  if ! is_here "$p"; then report 1 "$p is in this tree" "the part is missing"; continue; fi
  report 0 "$p is in this tree"
  if [[ "$kept" == *" $p "* ]]; then
    when=$(head -1 "$out/result/$p.done")
    python3 "$here/steps.py" "$p" "$out/result/$p.steps" < "$out/result/$p.log" | sed -E "s/^((PASS|CHECKED) [^:]*)(: (.*))?\$/\1: kept, $when\3/"
    [ "${PIPESTATUS[0]}" = 0 ] || failed=1
    echo "PASS $p ends without an error: kept, $when"
    continue
  fi
  part_steps "$p" > "$out/result/$p.steps"
  if [[ "$only" != *" $p "* ]]; then
    report 1 "$p ends without an error" "it did not run, because of ONLY"
    continue
  fi
  start=$SECONDS
  run_part "$p" 2>&1 | tee "$out/result/$p.log" | python3 "$here/steps.py" "$p" "$out/result/$p.steps"
  codes=("${PIPESTATUS[@]}")
  [ "${codes[2]}" = 0 ] || failed=1
  report "${codes[0]}" "$p ends without an error" "exit code ${codes[0]}, see $out/result/$p.log"
  echo "######## $p took $((SECONDS - start)) s"
  if [ "${codes[0]}${codes[2]}" = 00 ] && [ "$(inputs)" = "$before" ]; then
    { echo "from the run that started $started"; stamp "$p"; } > "$out/result/$p.part" && sync "$out/result/$p.part" && mv "$out/result/$p.part" "$out/result/$p.done"
  fi
done
if [ "$MUTANTS" = 1 ] && is_here fpu && [[ "$only" == *" fpu "* ]]; then       # the other parts run their mutants themselves
  echo "######## mutants of fpu"
  if "$here/fpu/mutants.sh" "$sail" "$out/fpu-mutants" 2>&1 | tee "$out/result/fpu-mutants.log" | sed -E 's/^PASS mutant/CAUGHT fpu/; s/^PASS control/fpu control/'; then :; else failed=1; fi
fi

echo "######## the whole"
tools=$(for t in yosys yosys-smtbmc bitwuzla yices-smt2 z3 cvc5 sail cadical cake_lpr; do d=$(dirname "$(realpath "$(command -v $t)")"); echo "$d"; [ "${d##*/}" != bin ] || dirname "$d"; done | sort -u)
# shellcheck disable=SC2086 # several directories
python3 "$here/inside.py" "$root" "$out" $tools > "$out/result/inside" 2>&1
report $? "every build reads only this tree" "see $out/result/inside"
[ "$(inputs)" = "$before" ]; report $? "inputs did not change during the run" "they did"

if [ -f "$here/join/ledger.txt" ]; then
  echo "== Assumptions that are left: classes c, d and e of join/ledger.txt.  README.md has the reasons"
  awk '/^[^ #]/ { on = /^[cde] /; head = $0 } on && /^    =/ { sub(/^    = /, ""); print "LEFT " head ": " $0 }' "$here/join/ledger.txt"
  echo "== What nobody proves, and what is an argument on paper (OPEN and PAPER in the ledger)"
  awk '/^[^ #]/ { head = $0; says = "" } /^    =/ { says = substr($0, 7) } /^    ~ (OPEN|PAPER)/ { word = $2; sub(/:.*/, "", word); print word " " head (says ? ": " says : "") }' "$here/join/ledger.txt"
fi
echo "== Steps that rest on one solver: no certificate, and no second solver.  README.md has the numbers"
for p in $parts; do
  [ -f "$out/result/$p.steps" ] || continue
  if [ "$p" = sail ]; then grep '^ONE SOLVER ' "$out/result/sail.log"      # single assertions of a step, which only sail/check.sh knows
  else python3 "$here/steps.py" --one "$p" "$out/result/$p.steps" | grep .; fi
done
[ "$partial" = 0 ] || { echo "NOTE this was only a part of the check, because ONLY was set"; failed=1; }
if [ $failed = 0 ] && [ "$kept" != " " ]; then echo "ALL STEPS PASSED, but not in one run.  Kept from an earlier run:${kept% }"
elif [ $failed = 0 ]; then echo "ALL STEPS PASSED"; else echo "SOME STEPS FAILED"; fi
exit $failed
