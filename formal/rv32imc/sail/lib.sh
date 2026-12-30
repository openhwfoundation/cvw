# shellcheck shell=bash
# lib.sh: steps shared by check.sh and ../../rv32e/sail/decode.sh.  Needs $here, which is this directory, $out and $root.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
limit="${LIMIT:-7200}"             # seconds for each command
solver="${SOLVER:-bitwuzla}"
config="${config:-rv32imc}"             # directory of config.vh
table="${table:-$here/table.sail}"
DEFINES="${DEFINES:-}"          # Verilog macros for the property files
declare -A free=([arith]='t:\$mul t:\$div t:\$mod')      # cells whose results become arbitrary, which only makes a proof harder

report() { # exit status, name, log
  if [ "$1" = 0 ]; then echo "PASS $2"; else echo "FAIL $2: see $3"; failed=1; fi
}

# export_sv <name> <project> <function> <slice roots>: SystemVerilog for one Sail function, in $out/<name>/spec.sv
export_sv() {
  local dir=$out/$1 model=$2 top=$3
  mkdir -p "$dir"
  rm -f "$dir/spec.sv"
  if [ "${REUSE:-0}" = 0 ] || [ ! -f "$dir/wallyspec.sv" ]; then run_sail; fi
  [ -f "$dir/wallyspec.sv" ] && python3 "$here/wrap.py" "$dir/wallyspec.sv" "$dir" "$(sail --dir)/lib/sv" >> "$dir/sail.log" 2>&1
}

run_sail() { # with the variables of export_sv
  rm -f "$dir/wallyspec.sv"
  # Slicing first keeps only what the function needs.  The other names are ones that later rewrites look up.
  printf '%s\n' ":slice_roots $top $ROOTS" ":slice" ":rewrites systemverilog" ":target systemverilog, wallyspec" ":quit" > "$dir/script"
  (cd "$model" && timeout "$limit" sail --no-warn --strict-var --memo-z3-path "$dir/z3" --config "$out/sail.json" --project riscv.sail_project wally \
    --sv-comb --sv-inregs --sv-outregs --sv-no-strings --sv-nomem --sv-no-write-flush --sv-global-prefix sail_globals --sv-toplevel "$top" \
    --Oconstant-fold --sv-disable-optimizations --sv-output-dir "$dir" -o wallyspec --is "$dir/script") > "$dir/sail.log" 2>&1 || true
}
ROOTS="hartSupports_measure currentlyEnabled_measure eq_string eq_bool eq_unit eq_int eq_bits eq_bit neq_bool neq_int neq_bits and_bool or_bool \
bitvector_update plain_vector_update bitvector_access plain_vector_access bitvector_length vector_length add_bits sub_bits add_atom sub_atom"

# unit <name> <property file>: one compilation unit, so that the property file can use Sail's types
unit() {
  printf '`include "%s"\n' "$out/$1/spec.sv" "$2" > "$out/$1/unit.sv"
}

# build <name> <top> <files...>: make $out/<name>/design.smt2.  The last file is the property file.
build() {
  local name=$1 top=$2 dir=$out/$1
  shift 2
  rm -f "$dir/design.smt2" "$dir/design.il" "$dir/proof.log" "$dir/cover.log"      # never prove an old design after a failed build
  unit "$name" "${!#}"
  cat > "$dir/build.ys" << EOF
read_slang --top $top $(cat "$dir/tops") $DEFINES -I $dir -I $root/config/$config -I $root/config/shared -I $(sail --dir)/lib/sv $root/src/cvw.sv ${*:1:$#-1} $dir/unit.sv
# wrap.py explains __box
delete =A:blackbox
write_rtlil $dir/modules.il
design -reset
exec -- sed -i s/__box//g $dir/modules.il
read_rtlil $dir/modules.il
hierarchy -check -top $top
proc
select -assert-none t:\$*dlatch* t:\$*ff*
${free[${top%_equiv}]:+delete */${free[${top%_equiv}]// / *\/}}
# before any opt, so that every reader of an undriven in_* signal sees the same arbitrary value
setundef -undriven -anyseq
setundef -anyseq
# each module once, before the copies
opt -full
flatten
opt_clean -purge
chformal -lower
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
  timeout "$limit" yosys -q -m slang -l "$dir/build.log" "$dir/build.ys" > "$dir/build.out" 2>&1 < /dev/null && [ -f "$dir/design.smt2" ] &&
    ! grep -q unconnected-input-port "$dir/build.out"            # an input added to rv32imc_priv or rv32imc_spec
}

# prove <name>: every assertion holds, and every cover is reached
prove() {
  local dir=$out/$1 status=0
  timeout "$limit" yosys-smtbmc -s "$solver" --presat -t 1 --dump-vcd "$dir/bug.vcd" "$dir/design.smt2" > "$dir/proof.log" 2>&1 || true
  grep -q "Status: PASSED" "$dir/proof.log" || status=1
  report $status "sail $1" "$dir/proof.log"
  status=0
  timeout "$limit" yosys-smtbmc -s "$solver" -c -t 1 "$dir/design.smt2" > "$dir/cover.log" 2>&1 || true
  grep -q "Status: PASSED" "$dir/cover.log" || status=1
  report $status "sail $1 covers" "$dir/cover.log"
}

# certificate <name> [design]: solve it again with CaDiCaL, and check that proof with the verified checker cake_lpr.
# The steps are those of ../../common/certify.sh.  A design without state needs only its first formula: no assertion fails in one cycle.
certificate() {
  local cert=$out/$1/cert design=${2:-$out/$1/design.il} status=0
  rm -f "$cert".*
  cat > "$cert.ys" << EOF
read_rtlil $design
chformal -cover -remove
dffunmap
techmap
dffunmap
aigmap
opt_clean -purge
write_aiger -ascii -symbols $cert.aag
EOF
  timeout "$limit" yosys -q -s "$cert.ys" > "$cert.log" 2>&1 &&
    python3 "$here/../../common/induct.py" "$cert.aag" 1 "$cert.cnf" "$cert.unused.cnf" >> "$cert.log" 2>&1 &&
    grep -q ', 0 state bits$' "$cert.log" || status=1
  rm -f "$cert.unused.cnf"
  if [ $status = 0 ]; then
    timeout "$limit" cadical -q --lrat --no-binary "$cert.cnf" "$cert.lrat" >> "$cert.log" 2>&1
    [ $? = 20 ] || status=1                                      # 20 is unsatisfiable
  fi
  if [ $status = 0 ]; then
    timeout "$limit" cake_lpr "$cert.cnf" "$cert.lrat" > "$cert.check" 2>&1 || true
    grep -qx "s VERIFIED UNSAT" "$cert.check" || status=1
  fi
  rm -f "$cert.lrat" "$cert.cnf" "$cert.aag"
  if [ $status = 0 ]; then echo "CHECKED certificate sail $1"; else report 1 "certificate sail $1" "$cert.log"; fi
}

# export_decode <project>: which clauses of the official decoder match a word
export_decode() {
  python3 "$here/decode.py" "$model" "$1" "$table" > "$out/decode.extract.txt" && export_sv decode "$1" wally_decode && cp "$1/clauses.svh" "$out/decode"
}
