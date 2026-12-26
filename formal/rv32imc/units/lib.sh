# lib.sh: functions for mdu.sh and sail.sh.  Source it; set here, root and out first.
# Every solver answer is printed as PASS or FAIL, and failed=1 is set on any failure.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
failed=0
limit=${LIMIT:-1800}                 # seconds for each solver run
srcs=$root/src

report() { # exit code, name, log
  if [ "$1" = 0 ]; then echo "PASS $2"; else echo "FAIL $2: see $3"; failed=1; fi
}

# build <name> <top> <slang options> <files...>: elaborate the design into $out/<name>/design.il
build() {
  local dir=$out/$1 top=$2 options=$3
  shift 3
  rm -rf "$dir"
  mkdir -p "$dir"
  cat > "$dir/build.ys" <<EOF
plugin -i slang
read_slang --top $top $options -I $root/config/rv32imc -I $root/config/shared $srcs/cvw.sv $*
hierarchy -check -top $top
proc
flatten
# no undriven nets: passes before setundef could give each reader of one a different value
check -assert
prep -top $top
select -assert-none t:*dlatch*
async2sync
chformal -lower
setundef -undriven -anyseq
setundef -anyseq
# -noff keeps the next-state logic as written, so that the solver sees the same terms on both sides
opt -full -noff
# opt can leave undefined bits, which write_smt2 would read as 0; make them arbitrary too
setundef -undriven -anyseq
setundef -anyseq
opt_clean
check -assert
write_rtlil $dir/design.il
dffunmap
write_smt2 -wires $dir/design.smt2
EOF
  if ! yosys -q -l "$dir/build.log" "$dir/build.ys" > "$dir/build.out" 2>&1; then
    echo "FAIL build $1: see $dir/build.out"
    failed=1
    return 1
  fi
}

# smt <solver> <file> <log> <smtbmc options...>
smt() {
  local solver=$1 file=$2 log=$3
  shift 3
  if [ "${solver#uf_}" != "$solver" ]; then solver=${solver#uf_} file=${file%.smt2}.uf.smt2; fi
  if [ "$solver" = cvc5int ]; then set -- -S --solve-bv-as-int=sum "$@"; solver=cvc5; fi
  timeout "$limit" yosys-smtbmc -s "$solver" --presat "$@" "$file" > "$log" 2>&1 && grep -q "Status: PASSED" "$log"
}

# uninterpreted <prefix>: write <prefix>.uf.smt2, in which *, / and % are uninterpreted functions (see uf.v)
uninterpreted() {
  cat > "$1.uf.ys" <<EOF
read_verilog $here/uf_cells.v
read_rtlil $1.il
wreduce t:\$mul
opt_clean
techmap -map $here/uf.v
opt_clean
select -assert-none t:\$mul t:\$div t:\$mod
dffunmap
write_smt2 -wires -tpl $here/uf.tpl $1.uf.smt2
EOF
  yosys -q "$1.uf.ys" > "$1.uf.out" 2>&1
}

# ladder <name> <step>...: prove the assertions whose names start with each step, assuming those of the steps before it.
# A step is <prefix>:<solvers separated by commas>.  The solver "lemma" means that the prefix is a module that was
# proved by itself, for all inputs, so here it is only assumed.  The step "all" is every assertion that is left,
# with or without a name.  Each step is proved by one-step induction.
ladder() {
  local dir=$out/$1 name=$1 before="" step prefix solvers solver code pattern
  shift
  for step in "$@"; do
    prefix=${step%%:*} solvers=${step#*:}
    pattern="*/*$prefix*"
    [ "$prefix" != all ] || pattern="*/*"
    if [ "$solvers" != lemma ]; then
      cat > "$dir/$prefix.ys" <<EOF
read_rtlil $dir/design.il
delete t:\$cover
$before
# there must be something to prove
select -assert-min 1 t:\$assert $pattern %i
select -set others t:\$assert $pattern %d
delete @others
opt_clean
write_rtlil $dir/$prefix.il
dffunmap
write_smt2 -wires $dir/$prefix.smt2
EOF
      if ! yosys -q "$dir/$prefix.ys" > "$dir/$prefix.out" 2>&1; then
        report 1 "$name $prefix build" "$dir/$prefix.out"
        continue
      fi
      for solver in ${solvers//,/ }; do
        code=0
        if [ "${solver#uf_}" != "$solver" ]; then uninterpreted "$dir/$prefix" || code=1; fi
        smt "$solver" "$dir/$prefix.smt2" "$dir/$prefix.$solver.base" -t 1 || code=1
        [ $code = 1 ] || smt "$solver" "$dir/$prefix.smt2" "$dir/$prefix.$solver.step" -i -t 1 || code=1
        report $code "$name $prefix ($solver)" "$dir/$prefix.$solver.*"
      done
    fi
    before="$before
select -assert-min 1 t:\$assert $pattern %i
chformal -assert2assume $pattern"
  done
}

# covers <name> <cycles>: every cover statement must be reachable, so that the proof is not empty
covers() {
  local dir=$out/$1 code=0
  grep -q "yosys-smt2-cover" "$dir/design.smt2" || code=1
  timeout "$limit" yosys-smtbmc -s bitwuzla -c -t "$2" "$dir/design.smt2" > "$dir/cover.log" 2>&1 || code=1
  report $code "$1 covers" "$dir/cover.log"
}

# certificate <name> <step>: solve the step again with CaDiCaL and check its proof with cake_lpr
certificate() {
  local dir=$out/$1 cert="certificate $1 $2"
  if timeout "$limit" "$here/../../common/certify.sh" "$dir/$2.il" 1 "$dir/$2.cert" > "$dir/$2.cert.log" 2>&1; then echo "CHECKED $cert"
  else report 1 "$cert" "$dir/$2.cert.log"; fi
}
