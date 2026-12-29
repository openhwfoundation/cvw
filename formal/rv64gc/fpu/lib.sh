# lib.sh: what the scripts of this directory share: build a design, prove it by induction, cover it
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -uo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
root=$(cd "$here/../../.." && pwd)
common=$root/formal/common
limit=${LIMIT:-7200}          # seconds for each solver run
failed=0

report() { # exit code, step, log
  if [ "$1" = 0 ]; then echo "PASS $2"; else echo "FAIL $2: see $3"; failed=1; fi
}
# without the spinner of yosys-smtbmc, which can share its line with a message
quiet() { sed -E 's/^.*\x08(##)/\1/' | grep -vE 'seconds\)' || true; }

# rtl <src>: the whole FPU, except its register file, with what surrounds it
rtl() {
  find "$1/fpu" "$1/generic" -name '*.sv' ! -name fregfile.sv ! -name "${WITHOUT:-none}" ! -path '*/generic/mem/*' | sort | tr '\n' ' '
  find "$1/ieu" -name 'controller.sv' -o -path '*/ieu/bmu/bmuctrl.sv' | tr '\n' ' '
  echo "$1/hazard/hazard.sv $here/any.sv $here/fpu_env.sv ${REGFILE:-$here/fregfile_model.sv $here/fregfile_shim.sv}"
}

# build <name> <top> <options of read_slang> <src> <files...>: elaborate to $out/<name>/design.il and design.smt2
build() {
  local name=$1 top=$2 opts=$3 src=$4 dir=$out/$1 files='' f
  shift 4
  mkdir -p "$dir"
  for f in $*; do
    # a mutant has to break a theorem, not only a helper invariant or an observation
    if [ -n "${BMC:-}" ] && [[ $f = *_equiv.sv ]]; then
      sed -E 's/((inv|obs)_[A-Za-z0-9]+: *)assert/\1cover/' "$f" > "$dir/$(basename "$f")"
      f=$dir/$(basename "$f")
    fi
    files="$files $f"
  done
  rm -f "$dir"/design.*
  cat > "$dir/build.ys" << EOF
plugin -i slang
read_slang --allow-genblk-reference -Werror=unconnected-input-port --top $top $opts -I $root/config/rv64gc -I $root/config/shared -I $here $src/cvw.sv $files
hierarchy -check -top $top
# undriven nets and x values are arbitrary; do this first, before any pass can choose a value for them
setundef -undriven -anyseq
setundef -anyseq
prep -top $top -flatten
${MORE:-}
memory_map
select -assert-none t:*dlatch* t:*ff* r:CLK_POLARITY=0 %i %u
select -assert-none t:\$mem*
async2sync
chformal -lower
setundef -undriven -anyseq
setundef -anyseq
opt -full
# opt can leave undefined bits, which write_smt2 would read as 0; make them arbitrary too
setundef -undriven -anyseq
setundef -anyseq
opt_clean
check -assert
write_rtlil $dir/design.il
dffunmap
write_smt2 -wires $dir/design.smt2
EOF
  if yosys -q -l "$dir/build.log" "$dir/build.ys" > "$dir/build.out" 2>&1; then return 0; fi
  report 1 "$name build" "$dir/build.out"
  return 1
}

# induction <name> <k> <solvers separated by commas>: from the first state, and from any state in which everything held for k cycles
induction() {
  local dir=$out/$1 solver code
  if [ -n "${BMC:-}" ]; then bmc "$1"; return; fi
  for solver in ${3//,/ }; do
    code=0
    if [ "$solver" = certificate ]; then
      timeout "$limit" "$common/certify.sh" "$dir/design.il" "$2" "$dir/cert.$1" 2>&1 | sed '/^CHECKED/b;/^FAIL/b;d'
      [ "${PIPESTATUS[0]}" = 0 ] || failed=1
      rm -f "$dir"/cert.*.lrat "$dir"/cert.*.cnf
      continue
    fi
    timeout "$limit" yosys-smtbmc -s "$solver" --presat -t "$2" "$dir/design.smt2" 2>&1 | quiet > "$dir/base.$solver.log"
    grep -q 'Status: PASSED' "$dir/base.$solver.log" || code=1
    if [ $code = 0 ]; then
      timeout "$limit" yosys-smtbmc -s "$solver" --presat -i -t "$2" "$dir/design.smt2" 2>&1 | quiet > "$dir/step.$solver.log"
      grep -q 'Status: PASSED' "$dir/step.$solver.log" || code=1
    fi
    report $code "$1 induction ($solver)" "$dir/*.$solver.log"
  done
}

# bounded <name> <cycles> <solvers>: from the first state, for that many cycles.  For harnesses that count cycles and claim nothing later.
bounded() {
  local dir=$out/$1 solver code
  if [ -n "${BMC:-}" ]; then bmc "$1"; return; fi
  for solver in ${3//,/ }; do
    code=0
    if [ "$solver" = certificate ]; then
      # only the base case: all states of the first cycles
      timeout "$limit" bash -c '. "$0"; certify_base "$1" "$2" "$3"' "$here/lib.sh" "$dir/design.il" "$2" "$dir/cert.$1" > "$dir/cert.log" 2>&1 || code=1
      if [ $code = 0 ]; then echo "CHECKED certificate $1"; else report 1 "certificate $1" "$dir/cert.log"; fi
      rm -f "$dir"/cert.*.lrat "$dir"/cert.*.cnf
      continue
    fi
    timeout "$limit" yosys-smtbmc -s "$solver" --presat -t "$2" "$dir/design.smt2" 2>&1 | quiet > "$dir/base.$solver.log"
    grep -q 'Status: PASSED' "$dir/base.$solver.log" || code=1
    report $code "$1 ($solver)" "$dir/base.$solver.log"
  done
}

# certify_base <design.il> <cycles> <prefix>: the base case of formal/common/certify.sh alone
certify_base() {
  printf 'read_rtlil %s\nchformal -cover -remove\ndffunmap\ntechmap\ndffunmap\naigmap\nopt_clean -purge\nwrite_aiger -ascii -symbols %s.aag\n' "$1" "$3" > "$3.ys"
  yosys -q -s "$3.ys" || return 1
  python3 "$common/induct.py" "$3.aag" "$2" "$3.base.cnf" "$3.step.cnf" || return 1
  cadical -q --lrat --no-binary "$3.base.cnf" "$3.base.lrat"
  [ $? = 20 ] || return 1
  cake_lpr "$3.base.cnf" "$3.base.lrat" | tee "$3.check"
  grep -qx 's VERIFIED UNSAT' "$3.check"
}

# bmc <name>: for mutants.sh.  Look for a run from the first state, of up to $BMC cycles, that breaks an assertion
bmc() {
  local dir=$out/$1
  timeout "$limit" yosys-smtbmc -s bitwuzla --presat -t "$BMC" "$dir/design.smt2" 2>&1 | quiet > "$dir/bmc.log"
  if grep -q 'Assert failed' "$dir/bmc.log"; then
    echo "CAUGHT $1 $(grep -o 'Assert failed in .*' "$dir/bmc.log" | sed 's/.*: //; s/ .*//' | sort -u | tr '\n' ' ')"
  elif grep -q 'Status: PASSED' "$dir/bmc.log"; then echo "MISSED $1"
  else echo "UNFINISHED $1"; fi
}

# covers <name> <cycles>: every cover is reached from the first state
covers() {
  local dir=$out/$1 code=0
  [ -z "${BMC:-}" ] || return 0
  timeout "$limit" yosys-smtbmc -s bitwuzla -c -t "$2" "$dir/design.smt2" 2>&1 | quiet > "$dir/cover.log"
  grep -q 'Status: PASSED' "$dir/cover.log" || code=1
  # and the log names each of them
  [ "$(grep -c 'Reached cover' "$dir/cover.log")" = "$(grep -c 'cell \$cover ' "$dir/design.il")" ] || code=1
  report $code "$1 covers" "$dir/cover.log"
}
