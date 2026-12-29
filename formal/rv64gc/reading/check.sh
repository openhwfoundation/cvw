#!/usr/bin/env bash
# check.sh: show that ACL2's VL and yosys-slang read the RTL of the FPU as the same machine
# usage: check.sh --steps | check.sh <sail-riscv checkout> <output directory> <jobs>
# Follows the contract in formal/README.md.  No step here compares with Sail, so the first argument is not used.
# Needs ACL2 and the certified books of the FPU proofs, which formal/fp/acl2/check.sh and formal/fp/acl2-divsqrt/check.sh leave behind;
#   ACL2_DIR=<directory with sbcl and bld/acl2-8.7>  BOOKS=<BUILD of acl2/check.sh>  BOOKS_DIVSQRT=<BUILD of acl2-divsqrt/check.sh>  FP=<formal/fp>, default ../../fp
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
limit=${LIMIT:-600}          # seconds for each solver run

# A changed line of RTL on one side has to be found, in the signal where it shows first: name@file@sed command@signal
mutants=$(cat << 'EOF'
digit table@fdivsqrt/fdivsqrtuslc4cmp@s/mks2\[1\] = 14/mks2[1] = 15/@iterations[1].stage.fdivsqrtstage.udigit
multiple of the divisor@fdivsqrt/fdivsqrtstage4@s/4'b0010: Dsel = D;/4'b0010: Dsel = D2;/@iterations[1].stage.fdivsqrtstage.WS
digit conversion@fdivsqrt/fdivsqrtuotfc4@s/UNext  = UM | K3/UNext  = UM | K1/@iterations[1].stage.fdivsqrtstage.U
term of the square root@fdivsqrt/fdivsqrtfgen4@s/(C & ~(C << 3))/(C \& ~(C << 2))/@iterations[1].stage.fdivsqrtstage.WS
enable of a register@fdivsqrt/fdivsqrtiter@s/ creg(clk, FDivBusyE/ creg(clk, 1'b1/@fdivsqrtiter.creg
number of cycles@fdivsqrt/fdivsqrtcycles@s|/(P.RK) + 1;|/(P.RK) + 2;|@fdivsqrtfsm.step
exponent@fdivsqrt/fdivsqrtexpcalc@s/+ {3'b0, Bias})/- {3'b0, Bias})/@fdivsqrtpreproc.expreg
end of the division@fdivsqrt/fdivsqrtfsm@s/step == 1 |/step == 2 |/@fdivsqrtfsm.state
sticky bit@fdivsqrt/fdivsqrtpostproc@s/~WZeroM & ~SpecialCaseM/~WZeroM | ~SpecialCaseM/@SetFflagsM
signed shift@fdivsqrt/fdivsqrtpostproc@s/\$signed(SumTrunc) >>>/SumTrunc >>>/@MWRegIntDivRes
operand of the square root@fdivsqrt/fdivsqrtpreproc@s/{5'b00, Xnorm/{5'b01, Xnorm/@fdivsqrtiter.wsreg
carry of the FMA@fma/fmaadd@s/(~ASticky | KillProd) & InvA/(ASticky | KillProd) \& InvA/@fma.add.PreSum
EOF
)
# the first ones of these also on the side of ACL2, which takes longer
on_acl2="multiple of the divisor
signed shift"

steps() {
  local top name
  for top in fpu_div_top fpu_top; do
    printf '%s\n' "$top: the ACL2 book has the RTL of now, and ACL2 wrote one cycle of it" "$top: netlist of yosys-slang" "$top: same inputs, outputs and registers; the cuts have an order" \
      "$top: no bit is always X in ACL2" "certificate $top: divider" "certificate $top: rest of the FPU"
  done
  printf '%s\n' "fregfile: both readings" "certificate fregfile" "fmamult: the same product on both sides"
  while IFS=@ read -r name _; do echo "control: $name, changed for yosys"; done <<< "$mutants"
  while read -r name; do echo "control: $name, changed for ACL2"; done <<< "$on_acl2"
}
if [ "${1:-}" = --steps ]; then steps; exit; fi

[ $# = 3 ] || { echo "usage: check.sh --steps | check.sh <sail-riscv checkout> <output directory> <jobs>"; exit 1; }
for tool in yosys cadical cake_lpr python3; do
  command -v $tool > /dev/null || { echo "check.sh: $tool is not on PATH"; exit 1; }
done
out=$(realpath -m "$2") jobs=$3
rm -rf "$out"/{fpu_div_top,fpu_top,fregfile,fmamult,control}
mkdir -p "$out"/{fpu_div_top,fpu_top,fregfile,fmamult,control}
failed=0
report() { # exit code, step, log
  if [ "$1" != 0 ]; then echo "FAIL $2: see $3"; failed=1
  elif [[ $2 = certificate* ]]; then echo "CHECKED $2"
  else echo "PASS $2"; fi
}
prove() { # directory, step, log, parts of names: a line for each signal in the log, and all of them equal
  local dir=$1 step=$2 log=$3 code=0
  shift 3
  python3 "$here/solve.py" "$dir/m" "$limit" "$jobs" "$@" > "$log" 2>&1 || code=1
  grep -q '^EQUAL' "$log" || code=1
  report $code "$step" "$log"
}
pair() { (cd "$1" && python3 "$here/pair.py" acl2.aig acl2.vars signals.lsp gates.json "$2" m) > "$1/pair.log" 2>&1; }

for top in fpu_div_top fpu_top; do
  dir=$out/$top acl2=1
  # the netlist comes first, because its registers are the list of signals
  "$here/netlist.sh" $top "$dir" > "$dir/netlist.out" 2>&1; code=$?
  [ $code != 0 ] || { "$here/acl2.sh" book $top "$dir" > "$dir/acl2.out" 2>&1; acl2=$?; }
  report $acl2 "$top: the ACL2 book has the RTL of now, and ACL2 wrote one cycle of it" "$dir/acl2.log"
  report $code "$top: netlist of yosys-slang" "$dir/netlist.out"
  pair "$dir" $top; report $? "$top: same inputs, outputs and registers; the cuts have an order" "$dir/pair.log"
  python3 "$here/known.py" "$dir/m" 8192 > "$dir/known.log" 2>&1; report $? "$top: no bit is always X in ACL2" "$dir/known.log"
  prove "$dir" "certificate $top: divider" "$dir/divider.log" fpu.fdivsqrt.
  prove "$dir" "certificate $top: rest of the FPU" "$dir/rest.log" --not fpu.fdivsqrt.
done

# The register file, which is written when the clock falls, alone
dir=$out/fregfile
"$here/netlist.sh" fregfile "$dir" > "$dir/netlist.out" 2>&1 && "$here/acl2.sh" fresh fpu_div_top "$dir" "$root/src" fregfile > "$dir/acl2.out" 2>&1 && pair "$dir" fregfile &&
  python3 "$here/known.py" "$dir/m" 4096 > "$dir/known.log" 2>&1
report $? "fregfile: both readings" "$dir/*.log"
prove "$dir" "certificate fregfile" "$dir/proof.log"

# The product: both sides have one multiplication of the same two unsigned nets
dir=$out/fmamult
"$here/acl2.sh" fresh fpu_div_top "$dir" "$root/src" fmamult > "$dir/acl2.out" 2>&1 &&
  grep -qF 'ASSIGN ((((106 . "Pm")) (ZEROX 106 (* (ZEROX 53 "Xm") (ZEROX 53 "Ym"))) . 6))' "$dir/acl2.log" &&
  python3 "$here/product.py" "$out/fpu_div_top/words.json" fpu_div_top > "$dir/product.log" 2>&1 && python3 "$here/product.py" "$out/fpu_top/words.json" fpu_top >> "$dir/product.log" 2>&1
report $? "fmamult: the same product on both sides" "$dir/*.log"

# Controls
change() { # file, sed command, directory: a copy of the RTL with one line changed
  mkdir -p "$3"
  cp -R "$root/src" "$3/src"
  sed -i "$2" "$3/src/fpu/$1.sv"
  [ "$(diff "$root/src/fpu/$1.sv" "$3/src/fpu/$1.sv" | grep -c '^>')" = 1 ]
}
found() { # directory, signal: the change shows there
  pair "$1" fpu_div_top && { python3 "$here/solve.py" "$1/m" "$limit" "$jobs" "$2" > "$1/proof.log" 2>&1; grep -qF "DIFFERENT" "$1/proof.log"; }
}
n=0
while IFS=@ read -r name file command signal; do
  n=$((n + 1)) dir=$out/control/$n
  change "$file" "$command" "$dir" && "$here/netlist.sh" fpu_div_top "$dir" "$dir/src" > "$dir/netlist.out" 2>&1 && cp "$out/fpu_div_top"/acl2.{aig,vars} "$dir" &&
    cmp -s "$dir/signals.lsp" "$out/fpu_div_top/signals.lsp" && found "$dir" "$signal"
  report $? "control: $name, changed for yosys" "$dir"
  if grep -qxF "$name" <<< "$on_acl2"; then
    dir=$out/control/$n.acl2
    change "$file" "$command" "$dir" && cp "$out/fpu_div_top"/{signals.lsp,gates.json} "$dir" && "$here/acl2.sh" fresh fpu_div_top "$dir" "$dir/src" > "$dir/acl2.out" 2>&1 && found "$dir" "$signal"
    report $? "control: $name, changed for ACL2" "$dir"
  fi
  rm -rf "$out/control"/*/{src,gates.json,words.json,m.aag}
done <<< "$mutants"
exit $failed
