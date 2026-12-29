# shellcheck shell=bash
# sail.sh: export Sail functions and compare them with SystemVerilog.  Source lib.sh first, and set model to the sail-riscv model directory.
# It uses the functions of ../../rv32imc/sail/lib.sh; only the build differs, because of the configuration.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
sail32=$root/formal/rv32imc/sail
mmu=$here

# sail_project: the changed model and its configuration, in $out/project and $out/sail.json
sail_project() {
  python3 -B "$sail32/config.py" "$root/config/rv64gc/act/sail.json" "$out/sail.json" > "$out/config.log" 2>&1 &&
    python3 -B "$mmu/sail/extract.py" "$model" "$out/project" "$out/sail.json" > "$out/extract.log" 2>&1
  report $? "sail project" "$out/extract.log"
}

# sail_export <function>: its SystemVerilog, in $out/<function>/spec.sv
sail_export() (
  here=$sail32
  . "$sail32/lib.sh"
  mkdir -p "$out/$1"
  [ ! -f "$out/z3" ] || cp "$out/z3" "$out/$1/z3"        # answers of z3 to the type checker, only to save time
  if export_sv "$1" "$out/project" "$1"; then echo "PASS sail export $1"; else echo "FAIL sail export $1: see $out/$1/sail.log"; exit 1; fi
)

# sail_build <function> <top> <files...>: compare in $out/<function>/<top>, or in $DIR.  The last file is the property file.
# PROBE=<top of another file, which comes last but one> builds that module first and by itself, so that it can look inside the RTL.
# The property file uses it as <top>__box, declared there as a black box.
sail_build() {
  local spec=$out/$1 top=$2 dir=${DIR:-$out/$1/$2} probe=""
  if [ -n "${PROBE:-}" ]; then
    mkdir -p "$dir"
    probe="read_rtlil $dir/probe.il"
    cat > "$dir/probe.ys" << EOF
read_slang --allow-genblk-reference --top $PROBE -I $mmu -I $root/config/rv64gc -I $root/config/shared ${SRC:-$root/src}/cvw.sv ${*:3:$#-3}
hierarchy -check -top $PROBE
proc
flatten
opt_clean
setattr -mod -unset top $PROBE
write_rtlil $dir/probe.il
EOF
    if ! timeout "$limit" yosys -m slang -q "$dir/probe.ys" > "$dir/probe.txt" 2>&1; then report 1 "$top probe" "$dir/probe.txt"; return 1; fi
    set -- "${@:1:$#-2}" "${!#}"
  fi
  shift 2
  mkdir -p "$dir"
  rm -f "$dir/$top".*
  # one compilation unit, so that the property file can use Sail's types
  printf '`include "%s"\n' "$spec/spec.sv" "${!#}" > "$dir/unit.sv"
  cat > "$dir/build.ys" << EOF
read_slang --top $top $(cat "$spec/tops") ${DEFS:-} -I $mmu -I $spec -I $root/config/rv64gc -I $root/config/shared -I $(sail --dir)/lib/sv ${SRC:-$root/src}/cvw.sv ${*:1:$#-1} $dir/unit.sv
# ../../rv32imc/sail/wrap.py explains __box
delete =A:blackbox
write_rtlil $dir/modules.il
design -reset
exec -- sed -i s/__box//g $dir/modules.il
read_rtlil $dir/modules.il
$probe
hierarchy -check -top $top
proc
select -assert-none t:\$*dlatch*
# before any opt, so that every reader of an undriven in_* signal sees the same arbitrary value
setundef -undriven -anyseq
setundef -anyseq
opt -full
flatten
opt_clean -purge
memory_map
async2sync
chformal -lower
opt -full
setundef -undriven -anyseq
setundef -anyseq
opt_clean
check -assert
stat
write_rtlil $dir/$top.il
dffunmap
write_smt2 -wires $dir/$top.smt2
EOF
  timeout "$limit" yosys -m slang -l "$dir/build.log" -q "$dir/build.ys" > "$dir/build.txt" 2>&1 < /dev/null && [ -f "$dir/$top.smt2" ] && ! grep -q unconnected-input-port "$dir/build.txt"
  report $? "$top build" "$dir/build.txt"
}

# compare <function>: build the comparison of that function with the RTL in ${SRC:-src}
compare() {
  local src=${SRC:-$root/src}
  case $1 in
    wally_pmp) sail_build $1 pmp_equiv "$src"/mmu/{pmpchecker,pmpadrdec}.sv "$src/generic/priorityonehot.sv" "$mmu/pmp_equiv.sv" ;;
    wally_pmpcsr) PROBE=csrm_probe sail_build $1 pmpcsr_equiv "$src/privileged/csrm.sv" "$src"/generic/flop/*.sv "$mmu/csrm_probe.sv" "$mmu/pmpcsr_equiv.sv" ;;
    wally_pma) sail_build $1 pma_equiv "$src"/mmu/{mmu,pmachecker,adrdecs,adrdec}.sv "$src/generic/mux.sv" "$src/privileged/trap.sv" "$mmu/pma_stubs.sv" "$mmu/pma_equiv.sv" ;;
    wally_translate) sail_build $1 walk_equiv "$mmu"/{tlb_leaf,walk_spec,walk_equiv}.sv ;;
    *) echo "FAIL $1: no comparison of this name"; failed=1; return 1 ;;
  esac
}
