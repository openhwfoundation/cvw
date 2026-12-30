# shellcheck shell=bash
# lib.sh: functions for the scripts of this directory.  Source it; set here, root, out and srcs first.
# Every answer is printed as PASS, CHECKED or FAIL, and failed=1 is set on any failure.
# It follows ../../rv32imc/units/lib.sh.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
failed=0
limit=${LIMIT:-7200}                 # seconds for each solver run
common=$root/formal/common

# quiet: remove the progress spinner of yosys-smtbmc.  It ends in backspaces, not in a new line, so the next message is on its line.
quiet() { sed -e 's/^.*\x08##/##/' | grep -v 'seconds)'; }

report() { # exit code, name, log
  if [ "$1" = 0 ]; then echo "PASS $2"; else echo "FAIL $2: see $3"; failed=1; fi
  # a mutant is caught by its first counterexample
  if [ "$1" != 0 ] && [ -n "${MUTANT:-}" ] && grep -qs "Assert failed" $3; then exit 1; fi
}

# export_sail <class> <kind>: SystemVerilog for one class of Sail instructions, in $out/<class>/spec.sv
export_sail() {
  local class=$1 dir=$out/$1
  rm -rf "$dir"
  mkdir -p "$dir"
  if [ -n "${EXPORT:-}" ]; then
    cp "$EXPORT/$class/wallyspec.sv" "$dir/" || return 1
  else
    python3 -B "$here/sail/extract.py" "$model" "$dir/model" "$class" > "$dir/sail.log" 2>&1 || return 1
    (cd "$dir/model" && timeout "$limit" sail --no-warn --strict-var --memo-z3-path "$dir/z3" --config sail.json \
      --sv --sv-comb --sv-inregs --sv-outregs --sv-no-strings --sv-nomem --sv-no-write-flush \
      --sv-global-prefix sail_globals --sv-toplevel wally_step --Oconstant-fold ${SAILFLAGS:-} \
      --sv-output-dir "$dir" -o wallyspec $(cat wally.files)) >> "$dir/sail.log" 2>&1 || return 1
  fi
  python3 -B "$here/sail/wrap.py" "$dir/wallyspec.sv" "$dir" "$2" > "$dir/wrap.log" 2>&1
}

# build <name> <top> <slang options> <files...>: elaborate the design into $out/<name>/design.il
build() {
  local name=$1 dir=$out/$1 top=$2 options=$3
  shift 3
  mkdir -p "$dir"
  rm -f "$dir"/design.* "$dir"/*.log.*
  cat > "$dir/build.ys" << EOF
read_slang --top $top $options -I $root/config/rv64gc -I $root/config/shared -I $(sail --dir)/lib/sv $srcs/cvw.sv $*
hierarchy -check -top $top
proc
flatten
select -assert-none t:*dlatch*
# lookup tables, such as the AES S-boxes, become multiplexers of constants
memory_collect
memory_map -rom-only
select -assert-none t:\$mem*
# before any other pass, so that every reader of an undriven signal sees the same arbitrary value
setundef -undriven -anyseq
setundef -anyseq
opt_clean -purge
async2sync
chformal -lower
opt -full -noff
# opt can leave undefined bits, which write_smt2 would read as 0; make them arbitrary too
setundef -undriven -anyseq
setundef -anyseq
opt_clean
check -assert
write_rtlil $dir/design.il
EOF
  if ! timeout "$limit" yosys -q -m slang -l "$dir/build.log" "$dir/build.ys" > "$dir/build.out" 2>&1; then
    echo "FAIL build $name: see $dir/build.out"
    failed=1
    return 1
  fi
}

# smt <solver> <file> <log> <smtbmc options...>
smt() {
  local solver=$1 file=$2 log=$3
  shift 3
  case $solver in uf_* | ufr_* | ufs_*) solver=${solver#*_} file=${file%.smt2}.uf.smt2 ;; esac
  # two solvers that calculate with whole numbers instead of bits, each with a translation of its own
  if [ "$solver" = cvc5int ]; then set -- -S --solve-bv-as-int=sum "$@"; solver=cvc5; fi
  if [ "$solver" = z3int ]; then set -- -S sat.smt=true -S smt.bv.solver=2 "$@"; solver=z3; fi
  timeout "$limit" yosys-smtbmc -s "$solver" --presat "$@" "$file" 2>&1 | quiet > "$log"
  grep -q "Status: PASSED" "$log"
}

# uninterpreted <prefix> [reduce|signed]: write <prefix>.uf.smt2, in which *, / and % are uninterpreted functions (see uf.v)
# signed: signed / and % are first written with the unsigned ones, by sdiv_def.v.
# If any product is wider than 128 bits, all of them use the wide function, so that equal products are equal whatever width Yosys gives them.
uninterpreted() {
  cat > "$1.uf.ys" << EOF
read_verilog $here/uf_cells.v
read_rtlil $1.il
wreduce t:\$mul
opt_clean
techmap -map $here/sdiv_def.v
techmap -map $here/uf.v
opt_clean
select -assert-none t:\$mul t:\$div t:\$mod
dffunmap
write_smt2 -wires -tpl $here/uf.tpl $1.uf.smt2
EOF
  local wide=""
  # wreduce drops the upper bits of a short product.  That is what the solvers named ufr_ need, and it would hide equal products from the others.
  [ "${2:-}" = reduce ] || sed -i "/^wreduce/d" "$1.uf.ys"
  [ "${2:-}" = signed ] || sed -i "/sdiv_def/d" "$1.uf.ys"
  yosys -q -p "read_rtlil $1.il; select -assert-none t:\$mul r:Y_WIDTH>128 %i" > /dev/null 2>&1 || wide="-D UF_WIDE=1"
  sed -i "s/^techmap -map/techmap $wide -map/" "$1.uf.ys"
  yosys -q "$1.uf.ys" > "$1.uf.out" 2>&1
}

# named <prefix>: the Yosys selection of the assertions whose own name, after the last instance name, starts with the prefix.
# An instance whose name starts with it does not count: that could turn an assertion which nobody proved into an assumption.
named() { echo "t:\$assert */$1* */*.* %d */*.$1* */*.$1*.* %d %u %i"; }

# enabled <name> <prefix> <solver> <yosys commands before> <selection of the goal> <cycles>
# A step that starts in an arbitrary state must not be empty: under its assumptions, the solver must reach a state in which the assertions count.
enabled() {
  local file=$out/$1/$2.enabled reached total solver=bitwuzla smt2
  [ -z "${MUTANT:-}" ] || return 0
  smt2=$file.smt2
  cat > "$file.ys" << EOF
$4
$5
chformal -assert -coverenable @goal
delete t:\$assert
opt_clean -purge
opt -full -noff
setundef -undriven -anyseq
setundef -anyseq
opt_clean -purge
write_rtlil $file.il
dffunmap
write_smt2 -wires $file.smt2
EOF
  case $3 in uf_* | ufr_*) smt2=$file.uf.smt2 ;; esac
  if yosys -q "$file.ys" > "$file.out" 2>&1 && { [ $smt2 = "$file.smt2" ] || uninterpreted "$file"; }; then
    timeout "$limit" yosys-smtbmc -s $solver -c -t "$6" "$smt2" 2>&1 | quiet > "$file.log"
  else cp "$file.out" "$file.log"; fi
  reached=$(grep -c "Reached cover" "$file.log")
  total=$((reached + $(grep -c "Unreached cover" "$file.log")))
  if [ "$reached" = 0 ]; then report 1 "$1 $2 is empty: no assertion is ever enabled" "$file.log"
  elif [ "$reached" != $total ]; then echo "NOTE $1 $2: $reached of $total assertions can be enabled, see $file.log"; fi
}

# step <name> <prefix> <solvers separated by commas> <ind|comb> <prefixes to assume...>
# Prove the assertions whose names (after the last instance name) start with the prefix, assuming those that start with the other prefixes.
#   ind    one-step induction from the initial state
#   comb   every register is replaced by an arbitrary value, so the assertions hold in any state that satisfies the assumptions
# The solver "certificate" is CaDiCaL, whose proof cake_lpr checks.
step() {
  local dir=$out/$1 name=$1 prefix=$2 solvers=$3 kind=$4 code solver before="" p
  [ -z "${MUTANT_STEP:-}" ] || [ "$MUTANT_STEP" = "$prefix" ] || return 0       # mutants.sh: only this step
  shift 4
  # mutants.sh sets MUTANT: one solver that can show a counterexample
  [ -z "${MUTANT:-}" ] || { solvers=${solvers%%,*}; solvers=${solvers/certificate/bitwuzla}; }
  for p in "$@"; do
    before="$before
select -set lemma $(named $p)
select -assert-min 1 @lemma
chformal -assert2assume @lemma"
  done
  # The init attributes must go too: write_smt2 would still give those wires their initial values, and leave out every other state
  [ "$kind" = ind ] || before="$before
delete t:\$dff t:\$sdff t:\$dffe t:\$sdffe t:\$sdffce t:\$adff
setattr -unset init w:*
setundef -undriven -anyseq
select -assert-none t:\$*ff*"
  cat > "$dir/$prefix.ys" << EOF
read_rtlil $dir/design.il
delete t:\$cover
$before
# there must be something to prove
select -set goal $(named $prefix)
select -assert-min 1 @goal
select -set others t:\$assert @goal %d
delete @others
opt_clean -purge
opt -full -noff
setundef -undriven -anyseq
setundef -anyseq
opt_clean -purge
write_rtlil $dir/$prefix.il
dffunmap
write_smt2 -wires $dir/$prefix.smt2
EOF
  if ! yosys -q "$dir/$prefix.ys" > "$dir/$prefix.out" 2>&1; then
    report 1 "$name $prefix build" "$dir/$prefix.out"
    return
  fi
  [ "$kind" = ind ] || enabled "$name" "$prefix" "${solvers%%,*}" "read_rtlil $dir/design.il
delete t:\$cover
$before" "select -set goal $(named $prefix)" 1
  for solver in ${solvers//,/ }; do
    code=0
    if [ "$solver" = certificate ] || [ "$solver" = free_certificate ]; then
      # free_: every product is any value, which only makes the claim harder
      cp "$dir/$prefix.il" "$dir/$prefix.cert.il"
      [ "$solver" = certificate ] || yosys -q -p "read_rtlil $dir/$prefix.il; techmap -map $here/free.v; opt_clean; select -assert-none t:\$mul; write_rtlil $dir/$prefix.cert.il" > "$dir/$prefix.free.out" 2>&1 || rm "$dir/$prefix.cert.il"
      if timeout "$limit" "$common/certify.sh" "$dir/$prefix.cert.il" 1 "$dir/$prefix.cert" > "$dir/$prefix.cert.log" 2>&1; then echo "CHECKED $name $prefix"
      else report 1 "$name $prefix (certificate)" "$dir/$prefix.cert.log"; fi
      rm -f "$dir/$prefix.cert".*.lrat "$dir/$prefix.cert".*.cnf "$dir/$prefix.cert.il"
      continue
    fi
    case $solver in uf_*) uninterpreted "$dir/$prefix" || code=1 ;; ufr_*) uninterpreted "$dir/$prefix" reduce || code=1 ;; ufs_*) uninterpreted "$dir/$prefix" signed || code=1 ;; esac
    [ $code = 1 ] || smt "$solver" "$dir/$prefix.smt2" "$dir/$prefix.$solver.base" -t 1 || code=1
    if [ "$kind" = ind ] && [ $code = 0 ]; then smt "$solver" "$dir/$prefix.smt2" "$dir/$prefix.$solver.step" -i -t 1 || code=1; fi
    report $code "$name $prefix ($solver)" "$dir/$prefix.$solver.*"
  done
}

# split <name> <group> "<goals>" <solvers> <prefixes to assume...>
# Prove the invariants whose names start with <group> together, by one-step induction, but with one solver run for each goal prefix:
# if all of the group holds in an arbitrary state, the goal holds in the next one.  The goals must cover the group.
split() {
  local dir=$out/$1 name=$1 group=$2 goals=$3 solvers=$4 before="" rest="" goal solver p code
  [ -z "${MUTANT_STEP:-}" ] || return 0
  shift 4
  [ -z "${MUTANT:-}" ] || { solvers=${solvers%%,*}; solvers=${solvers/certificate/bitwuzla}; }
  for p in "$@"; do
    before="$before
select -set lemma $(named $p)
select -assert-min 1 @lemma
chformal -assert2assume @lemma"
  done
  for goal in $goals; do rest="$rest $(named $goal) %d"; done
  before="read_rtlil $dir/design.il
delete t:\$cover
$before
select -set group $(named $group)
select -assert-min 1 @group
select -set others t:\$assert @group %d
delete @others"
  cat > "$dir/$group.first.ys" << EOF
$before
select -assert-none @group $rest
opt_clean -purge
dffunmap
write_smt2 -wires $dir/$group.first.smt2
EOF
  if ! yosys -q "$dir/$group.first.ys" > "$dir/$group.first.out" 2>&1; then
    report 1 "$name $group build" "$dir/$group.first.out"
    return
  fi
  for solver in bitwuzla yices; do
    [ -z "${MUTANT:-}" ] || [ $solver = bitwuzla ] || continue
    code=0
    smt $solver "$dir/$group.first.smt2" "$dir/$group.first.$solver.base" -t 1 || code=1
    report $code "$name $group first state ($solver)" "$dir/$group.first.$solver.base"
  done
  for goal in $goals; do
    cat > "$dir/$goal.ys" << EOF
$before
select -set goal @group $(named $goal) %i
select -assert-min 1 @goal
select -set rest @group @goal %d
setattr -unset init w:*
techmap -max_iter 1 -map $here/split.v @rest
techmap -max_iter 1 -D GOAL -map $here/split.v @goal
opt_clean -purge
opt -full -noff
setundef -undriven -anyseq
setundef -anyseq
opt_clean -purge
write_rtlil $dir/$goal.il
dffunmap
write_smt2 -wires $dir/$goal.smt2
EOF
    if ! yosys -q "$dir/$goal.ys" > "$dir/$goal.out" 2>&1; then
      report 1 "$name $goal build" "$dir/$goal.out"
      continue
    fi
    enabled "$name" "$goal" "${solvers%%,*}" "read_rtlil $dir/$goal.il" "select -set goal t:\$assert" 2
    for solver in ${solvers//,/ }; do
      code=0
      if [ "$solver" = certificate ]; then
        if timeout "$limit" "$common/certify.sh" "$dir/$goal.il" 2 "$dir/$goal.cert" > "$dir/$goal.cert.log" 2>&1; then echo "CHECKED $name $goal"
        else report 1 "$name $goal (certificate)" "$dir/$goal.cert.log"; fi
        rm -f "$dir/$goal.cert".*.lrat "$dir/$goal.cert".*.cnf
        continue
      fi
      case $solver in uf_*) uninterpreted "$dir/$goal" || code=1 ;; ufr_*) uninterpreted "$dir/$goal" reduce || code=1 ;; esac
      [ $code = 1 ] || smt "$solver" "$dir/$goal.smt2" "$dir/$goal.$solver.base" -t 2 || code=1
      report $code "$name $goal ($solver)" "$dir/$goal.$solver.*"
    done
  done
}

# sail_asserts <name> <prefixes to assume...>: no assertion of the Sail model itself can fail.  Yosys has already removed those that are constant.
sail_asserts() {
  if grep -q 'cell \$assert .*sail_ok' "$out/$1/design.il"; then step "$1" sail_ok bitwuzla,certificate comb "${@:2}"
  else echo "PASS $1 sail_ok: nothing left to prove"; fi
}

# covers <name> <cycles> [solver]: every cover statement must be reachable from the initial state, so that the proof is not empty
covers() {
  local dir=$out/$1 code=0
  cat > "$dir/cover.ys" << EOF
read_rtlil $dir/design.il
delete t:\$assert
select -assert-min 1 t:\$cover
opt_clean -purge
dffunmap
write_smt2 -wires $dir/cover.smt2
EOF
  yosys -q "$dir/cover.ys" > "$dir/cover.out" 2>&1 || code=1
  timeout "$limit" yosys-smtbmc -s "${3:-bitwuzla}" -c -t "$2" "$dir/cover.smt2" 2>&1 | quiet > "$dir/cover.log"
  grep -q "Status: PASSED" "$dir/cover.log" || code=1
  report $code "$1 covers" "$dir/cover.log"
}
