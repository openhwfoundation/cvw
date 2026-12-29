# shellcheck shell=bash
# lib.sh: steps shared by check.sh and enabled.sh.  Set out first.  The export, the solving and the certificates are those of ../../rv32imc/sail.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
mine=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
root=$(cd "$mine/../../.." && pwd)
here=$root/formal/rv32imc/sail
failed=0
limit="${LIMIT:-14400}"
CERTIFICATE_LIMIT="${CERTIFICATE_LIMIT:-7200}"          # seconds for the certificate of one assertion
calls='^(sf_args|no_call|no_exception|repeats|sail_.*)$' # assertions of fp that must not need the assumption softfloat
. "$here/lib.sh"
export PYTHONDONTWRITEBYTECODE=1
declare -A cut=([fdecode]='*/t:\$*ff*')              # flip-flops whose outputs become arbitrary, which only makes a proof harder

# build <name> <top> <files...>: make $out/<name>/design.il and design.smt2.  The last file is the property file.
# Like the one of ../../rv32imc/sail, with this configuration, and with memories for the vectors that Sail reads at a computed index.
build() {
  local name=$1 top=$2 dir=$out/$1 define=
  [ "$top" != pmp_equiv ] || define="-D PMP_REAL"
  [ -z "$(fpspec)" ] || define+=" -D FP_SPEC"
  shift 2
  rm -f "$dir/design.smt2" "$dir/design.il" "$dir/proof.log" "$dir/cover.log"      # never prove an old design after a failed build
  python3 -I "$mine/exceptions.py" "$dir" > "$dir/exceptions.log" || return 1
  # model_same is sail_same without the registers w_* of the stand-ins
  sed -nE '/^assign sail_same = /{s/ & \(in_w_\w+ == out_w_\w+\)//g; s/sail_same/model_same/; s/^/logic model_same;\n/; p}' "$dir/sail_state.svh" > "$dir/model_same.svh"
  # These proofs call Sail twice.  The second call has the names in2_* and out2_*, and same_start says that it starts from the same registers.
  case $top in access_equiv | fpaccess_equiv | fp_equiv)
    { sed -E 's/\b(in|out)_/\12_/g; s/\bsail_same\b/sail_same2/g; s/\bsail_have_exception\b/sail_have_exception2/g' "$dir/sail_state.svh"
      sed -E 's/\b(in|out)_/\12_/g; s/model_same/model_same2/g' "$dir/model_same.svh"
      grep -oE '\b(in|out)_\w+;' "$dir/sail_state.svh" | sed -E 's/^(in|out)_(.*);/.\1_\2(\12_\2), /' | sort -u | tr -d '\n' | sed 's/^/`define SECOND_PORTS /; s/, $/\n/'
      echo; printf 'logic same_start;\nassign same_start = 1'
      grep -oE '\bin_\w+;' "$dir/sail_state.svh" | tr -d ';' | grep -vxE 'in_w_(second|part)' | sed -E 's/^in_(.*)/ \& (in2_\1 == in_\1)/' | sort -u | tr -d '\n'; echo ';'; } > "$dir/sail_second.svh"
    sed -nE 's/^assign \{XIn(\[[0-9]+\]), .*(out)_(x[0-9]+)\};/assign XOut2\1 = \22_\3;/p; s/^assign XOut\[0\]/assign XOut2[0]/p' "$mine/xregs.svh" > "$dir/xregs2.svh"
    if [ "$top" = fp_equiv ]; then
      # the second run starts from other registers, so its x registers before the step have names too
      sed -E 's/\bXIn\b/XIn2/g; s/\bXOut\b/XOut2/g; s/\b(in|out)_/\12_/g' "$mine/xregs.svh" > "$dir/xregs2.svh"
    fi
    sed -E 's/\bFIn\b/FIn2/g; s/\bFOut\b/FOut2/g; s/\b(in|out)_/\12_/g' "$mine/fregs.svh" > "$dir/fregs2.svh"
  esac
  # fp_same: everything but the registers that fp_equiv.sv and fpaccess_equiv.sv compare by themselves
  sed -E 's/ & \(in_(f[0-9]+|x[0-9]+|mstatus|fcsr|nextPC) == out_\1\)//g; s/model_same/fp_same/g' "$dir/model_same.svh" > "$dir/fp_same.svh"
  sed -E 's/\b(in|out)_/\12_/g; s/fp_same/fp_same2/g' "$dir/fp_same.svh" > "$dir/fp_same2.svh"
  # one compilation unit, so that the property file can use Sail's types
  printf '`include "%s"\n' "$dir/spec.sv" "${!#}" > "$dir/unit.sv"
  cat > "$dir/build.ys" << EOF
read_slang --top $top $(cat "$dir/tops") $define -I $mine -I $dir -I $root/config/rv64gc -I $root/config/shared -I $(sail --dir)/lib/sv $root/src/cvw.sv ${*:1:$#-1} $dir/unit.sv
# wrap.py explains __box
delete =A:blackbox
write_rtlil $dir/modules.il
design -reset
exec -- sed -i s/__box//g $dir/modules.il
read_rtlil $dir/modules.il
hierarchy -check -top $top
proc
${cut[${top%_equiv}]:+delete ${cut[${top%_equiv}]}}
select -assert-none t:\$*dlatch* t:\$*ff*
${free[${top%_equiv}]:+delete */${free[${top%_equiv}]// / *\/}}
# before any opt, so that every reader of an undriven in_* signal sees the same arbitrary value
setundef -undriven -anyseq
setundef -anyseq
# each module once, before the copies
opt -full
flatten
opt_clean -purge
memory_map
select -assert-none t:\$*ff* t:\$mem*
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
    ! grep -q unconnected-input-port "$dir/build.out"            # an input added to the specification
}

# The version with floating point has a file more
fpspec() { [ ! -f "$spec/rv64gc_fpspec.sv" ] || echo "$spec/rv64gc_fpspec.sv "; }
# sources <part>: the design files of each proof.  Set spec first.
sources() {
  local rtl=$root/src
  case $1 in
    fdecode) echo "$rtl/generic/flop/flopenrc.sv $rtl/ifu/decompress.sv $rtl/fpu/fctrl.sv" ;;
    pmp) echo "$rtl/ifu/decompress.sv $rtl/mmu/pmpchecker.sv $rtl/mmu/pmpadrdec.sv $rtl/generic/onehotdecoder.sv $rtl/generic/priorityonehot.sv
      $rtl/generic/prioritythermometer.sv $(fpspec)$spec/rv64gc_spec.sv $spec/pmp_model.sv" ;;
    jump | prefetch | fp) echo "$rtl/ifu/decompress.sv $(fpspec)$spec/rv64gc_spec.sv $mine/pmp_free.sv" ;;
    fetch | access | fpaccess | atomic | cbo) echo "$rtl/ifu/decompress.sv $(fpspec)$spec/rv64gc_spec.sv $mine/pmp_lines.sv" ;;
    *) echo "$rtl/ifu/decompress.sv $(fpspec)$spec/rv64gc_spec.sv $spec/rv64gc_priv.sv $mine/pmp_free.sv" ;;
  esac
}

# sweep <part> <solver> <log> [options of sweep.py]: prove each assertion with its own query
sweep() {
  local dir=$out/$1 with=$2 log=$out/$1/$3
  shift 3
  timeout "$limit" python3 -I "$mine/sweep.py" "$dir/design.smt2" -s "$with" -t "$limit" -o "$log.txt" "$@" > "$log" 2>&1
}

# solve <part>: the proof and the covers.  These parts are too large for one query.
solve() {
  local dir=$out/$1
  case $1 in step | access | fpaccess | fp) ;; *) prove "$1"; return ;; esac
  sweep "$1" "$solver" proof.log -a '^eq_all$'
  report $? "sail $1" "$dir/proof.log"
  # The arguments of SoftFloat do not depend on its results, and no instruction calls two functions
  if [ "$1" = fp ]; then
    sweep fp "$solver" calls.log -d '^softfloat$' -k "$calls"
    report $? "sail fp calls" "$dir/calls.log"
  fi
  sweep "$1" "$solver" cover.log --cover
  report $? "sail $1 covers" "$dir/cover.log"
}

# gates <part> <group> [Yosys commands]: the gates of the assertions that remain after these commands, in $out/<part>/<group>
gates() {
  local dir=$out/$1/$2 from=$out/$1/design.il to=$out/$1/small.il
  [ "$2" != cells ] || from=$out/$1/cells.il to=$out/$1/cells.il
  rm -rf "$dir"
  mkdir -p "$dir"
  # a mark "keep" is only for reading counterexamples
  timeout "$limit" yosys -q -p "read_rtlil $from; setattr -unset keep w:*; ${3:-}; tee -o $dir/gates.names select -list t:\$assert
    design -reset; read_rtlil $to; check -assert; setattr -unset keep w:*; ${3:-}; chformal -cover -remove; opt_clean -purge; opt -full; opt_clean -purge
    techmap; opt; aigmap; opt_clean -purge; write_aiger -ascii -zinit -ywmap $dir/gates.map $dir/gates.aag" > "$dir/gates.log" 2>&1 < /dev/null && [ -s "$dir/gates.aag" ]
}

# check_bound <directory>: that small.il there is design.il with nothing but the cells of bound.py replaced
check_bound() {
  local status=0 file
  for file in design small; do
    timeout "$limit" yosys -q -p "read_rtlil $1/$file.il; setattr -unset src c:* w:*; write_json $1/$file.json" < /dev/null || status=1
  done
  [ $status = 0 ] && timeout "$limit" python3 -I "$mine/check_bound.py" "$1/design.json" "$1/small.json" || status=1
  rm -f "$1/design.json" "$1/small.json"
  return $status
}

# certificates <part>: one for each assertion, because the part is too large for one certificate
certificates() {
  local dir=$out/$1 group todo status=0
  local -A pick=([all]="")
  if [ "$1" = step ]; then
    # Yosys needs too much memory for all assertions of step together
    pick=([rest]="delete */eq_all */inv_out */eq_pmpaddr */eq_pmpcfg */eq_event */eq_hpm */eq_reg"
      [wide]="select -set w */eq_pmpaddr */eq_pmpcfg */eq_event; select -assert-count 3 @w; delete t:\$assert @w %d"
      [hpm]="select -set w */eq_hpm */eq_reg; select -assert-count 2 @w; delete t:\$assert @w %d"
      [inv]="select -set w */inv_out; select -assert-count 1 @w; delete t:\$assert @w %d"
      # eq_all from the assertions about its fields, for any SOut and X
      [whole]="select -set w */eq_all; select -assert-count 1 @w
        select -set f $(sed -n '/^ *eq_priv:/,/^ *eq_event:/p' "$mine/step_equiv.sv" | grep -oE '^ *eq_[a-z0-9]+:' | tr -d ' :' | sed 's/^/*\//' | xargs)
        delete t:\$assert @w @f %u %d; delete t:\$assume; cutpoint w:SOut w:X; chformal -assert2assume @f")
  fi
  python3 -I "$mine/bound.py" "$dir/design.il" "$dir/small.il" "$dir/cells.il" > "$dir/bound.log" 2>&1 &&
    check_bound "$dir" >> "$dir/bound.log" 2>&1 || { report 1 "certificate sail $1" "$dir/bound.log"; rm -f "$dir/small.il"; return; }
  : > "$dir/certificates.txt"
  : > "$dir/certificates.log"
  # the cells of bound.py, then the assertions
  touch "$out/cells.done"
  todo=$(sed -nE 's/^  cell \$assert \\(cell_\w+)$/\1/p' "$dir/cells.il" | grep -vxFf "$out/cells.done")
  pick[cells]="select -set w $(printf '*/%s ' $todo); select -assert-count $(wc -w <<< "$todo") @w; delete t:\$assert @w %d"
  for group in cells $(printf '%s\n' "${!pick[@]}" | grep -vx cells | sort); do
    # another part of this run has proved these cells
    if [ "$group" = cells ] && [ -z "$todo" ]; then continue; fi
    if gates "$1" "$group" "${pick[$group]:-}"; then
      timeout "$limit" python3 -I "$mine/certificates.py" "$dir/$group" -t "$CERTIFICATE_LIMIT" -o "$dir/$group/result.txt" >> "$dir/certificates.log" 2>&1 || status=1
      if [ "$group" = cells ]; then awk '$2 == "checked" || $2 == "constant" { print $1 }' "$dir/cells/result.txt" >> "$out/cells.done"
      else cat "$dir/$group/result.txt" >> "$dir/certificates.txt"; fi
      # The arguments of SoftFloat do not depend on its results, and no instruction calls two functions
      if [ "$1" = fp ] && [ "$group" = all ]; then
        timeout "$limit" python3 -I "$mine/certificates.py" "$dir/all" -t "$CERTIFICATE_LIMIT" -d '^softfloat$' -k "$calls" -o "$dir/calls.txt" > "$dir/calls.certificates.log" 2>&1
        report $? "certificate sail fp calls" "$dir/calls.certificates.log" | sed 's/^PASS/CHECKED/'
      fi
    else
      echo "FAIL the gates of $group" >> "$dir/certificates.log"; status=1
    fi
    rm -f "$dir/$group/gates.aag" "$dir/$group/gates.map"
  done
  rm -f "$dir/small.il"
  # every assertion of the design has a line
  yosys -q -p "read_rtlil $dir/design.il; tee -o $dir/assertions.txt select -list t:\$assert" > /dev/null
  one_solver "$1" > "$dir/one_solver.txt"
  [ ! -s "$dir/one_solver.txt" ] || status=1
  if [ $status = 0 ]; then echo "CHECKED certificate sail $1"; else report 1 "certificate sail $1" "$dir/certificates.log"; fi
}

# one_solver <part>: the assertions of the design without a certificate, which rest on the first solver only
one_solver() {
  sed -E 's#^[^/]*/##; s#^\\##; /[$]/s/.*/unnamed/' "$out/$1/assertions.txt" | sort -u |
    grep -vxFf <(awk '{ sub(/^sail_[0-9]+$/, "unnamed", $1) } $2 == "checked" || $2 == "constant" { good[$1] = 1; next } { bad[$1] = 1 }
      END { for (n in good) if (!(n in bad)) print n }' "$out/$1/certificates.txt")
}

# second <part>: the assertions again with another solver.  Unfinished is a failure of this step.
LARGE="fetch access atomic cbo prefetch step fp fpaccess"
second() {
  local status log=$out/$1/second.log
  limit=${SECOND_TOTAL:-360000} sweep "$1" yices second.log -t "${SECOND_LIMIT:-3600}" $([ "$1" != step ] || echo "-a ^eq_all$")
  status=$?
  if [ $status = 1 ] && grep -q '^OPEN .* timeout' "$log" && ! grep -qE '^FAIL|^OPEN .* error' "$log"; then
    echo "FAIL sail $1 with yices: unfinished, no counterexample, $(tail -1 "$log"), the others took too long"; failed=1
  else
    report $status "sail $1 with yices" "$log"
  fi
}

# confirm <part>: the certificates
confirm() {
  if [[ " $LARGE " == *" $1 "* ]]; then certificates "$1"; else certificate "$1"; fi
}
