#!/bin/bash
# Elaborate rv64gc_refine with yosys-slang.  Usage: build.sh <outdir> [src dir]
# CACHE=<dir> has cache_model.sv, cache_env.sv and bus_env.sv; MMU=<dir> has tlb_on_model.sv, tlb_page.sv, tlb_leaf.sv and walk_rules.sv; FPU=<dir> has fpu_model2.sv; DEFS adds options for read_slang
# FREE_IN_RESET=1 gives every output of the cache, TLB, multiplier and FPU models any value while reset is 1, because not all are compared with the RTL then
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
rv32e=$here/../../rv32e
out=$1
src=$(cd "${2:-$root/src}" && pwd -P)
cache=${CACHE:-$here/models/cache}
config=$root/config/rv64gc
mmu=${MMU:-$here/models/mmu}
fpu=${FPU:-$here/../fpu}
DEFS=${DEFS:-}
mkdir -p "$out"

# The files that another directory proves must be the ones that models.sha256 names, so that no proof here uses a model that nobody has refined
while read -r sum name; do
  case $name in cache/*) f=$cache/${name#*/} ;; mmu/*) f=$mmu/${name#*/} ;; fpu/*) f=$fpu/${name#*/} ;; esac
  [ "$(sha256sum < "$f" | cut -d' ' -f1)" = "$sum" ] || { echo "ERROR: $f is not the file in models.sha256"; exit 1; }
done < <(grep -v '^#' "$here/models.sha256")
# Not for the proof.  FENCE.I looks at every line of the data cache, 256 cycles in rv64gc, so its searches from reset use a data cache of 8 lines.
if [ -n "${SMALL_DCACHE:-}" ]; then
  mkdir -p "$out/config"
  sed -E "s/(DCACHE_NUMWAYS = 32'd)4;/\11;/; s/(DCACHE_WAYSIZEINBYTES = 32'd)4096;/\1512;/" "$config/config.vh" > "$out/config/config.vh"
  [ "$(diff "$config/config.vh" "$out/config/config.vh" | grep -c '^>')" = 2 ] || { echo "FAIL small data cache: config.vh has another form"; exit 1; }
  config=$(cd "$out/config" && pwd)
fi
rm -f "$out"/refine.il "$out"/refine.smt2 "$out"/theorem.smt2      # a failed build leaves nothing old behind
files=$(find "$src" -name '*.sv' ! -name cvw.sv ! -path '*/ieu/regfile.sv' ! -path '*/mdu/mul.sv' ! -path '*/fpu/*' ! -path '*/rvvi/*' \
  ! -name cache.sv ! -name cacheway.sv ! -name cacheLRU.sv ! -name subcachelineread.sv ! -name tlb.sv ! -name pmpchecker.sv \
  ! -name btb.sv ! -name gshare.sv ! -name RASPredictor.sv ! -name zbc.sv ! -name zbkx.sv ! -name zknde64.sv ! -name zknh64.sv \
  ! -name pmpadrdec.sv ! -name rom1p1r.sv ! -name ram1p1rwbe.sv ! -path '*/generic/mem/*_*x*.sv' | sort | tr '\n' ' ')
models="$rv32e/regfile_model.sv $rv32e/regfile_shim.sv $here/any.sv $here/mul_model.sv $fpu/fpu_model2.sv $here/unit_models.sv $mmu/tlb_leaf.sv $mmu/tlb_page.sv $mmu/tlb_on_model.sv
  $here/pmp_model.sv $here/bpred_models.sv $cache/cache_env.sv $cache/bus_env.sv $cache/cache_model.sv"
# FP: version 2 of the FPU model contains the RTL's decoder and hazard unit
models="$models $src/fpu/fctrl.sv $src/fpu/fhazard.sv $fpu/fregfile_model.sv $fpu/fregfile_shim.sv $fpu/fp_class.sv"
if [ -n "${FREE_IN_RESET:-}" ]; then
  for m in "$cache/cache_model.sv 7" "$mmu/tlb_on_model.sv 6" "$here/mul_model.sv 1" "$fpu/fpu_model2.sv 13"; do
    read -r f n <<< "$m"
    python3 "$here/free_in_reset.py" "$f" "$out/$(basename "$f")" "$n" || exit 1
    case $models in *"$f"*) models=${models/"$f"/"$out/$(basename "$f")"} ;; *) echo "ERROR: the build does not read $f"; exit 1 ;; esac
  done
fi
# with PMP_REAL the RTL's own PMP check is in place of the unknown function, for runs from reset
[[ "$DEFS" == *PMP_REAL* ]] && models="$src/mmu/pmpadrdec.sv $src/mmu/pmpchecker.sv $models"
# T5 of the MMU contract, as a claim here: mode_rule of walk_rules.sv with its one assumption turned into an assertion
sed -n '/^module mode_rule/,/^endmodule/p' "$mmu/walk_rules.sv" | sed 's/: assume (/: assert (/' > "$out/mode_rule.sv"
[ "$(grep -c assert "$out/mode_rule.sv")" = 1 ] && ! grep -q assume "$out/mode_rule.sv" || { echo "ERROR: mode_rule in walk_rules.sv has another form"; exit 1; }
track="-D CACHE_TRACK=rv64gc_refine.A -D ICACHE_MEM=rv64gc_refine.DMem"
cat > "$out/build.ys" <<YS
plugin -i slang
read_slang --allow-genblk-reference -Werror=unconnected-input-port --top rv64gc_refine -I $config -I $root/config/shared -I $here $track -D CACHE_NEVER=rv64gc_refine.ClintM $DEFS $src/cvw.sv $files $(echo $models) $out/mode_rule.sv $here/rv64gc_fpspec.sv $here/rv64gc_spec.sv $here/rv64gc_priv.sv $here/rv64gc_refine.sv
hierarchy -check -top rv64gc_refine
# An input that is left open would become a free value below, and could weaken a requirement without an error.  Stop here instead.
logger -werror "is used but has no driver"
check
setundef -undriven -anyseq
prep -top rv64gc_refine -flatten
memory_map
select -assert-none t:*dlatch*
select -assert-none t:*ff* r:CLK_POLARITY=0 %i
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
stat
write_rtlil $out/refine.il
dffunmap
write_smt2 -wires $out/refine.smt2
# the theorem without the helper invariants, to look for real failures from reset
delete t:*assert* n:*inv_* %i
select -assert-min 1 t:*assert* n:*thm_* %i
write_smt2 -wires $out/theorem.smt2
YS
yosys -l "$out/build.log" -q "$out/build.ys"
