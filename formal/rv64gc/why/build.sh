#!/usr/bin/env bash
# Build rv64gc_refine of ../coreall with why.svh.  Usage: build.sh scope|program <outdir> [src dir]
# scope:   assumes that no exclusion happened in an earlier cycle.  program: assumes the conditions of GoodProgram in why.svh in its place
# CORE=<dir>  the text of ../coreall that coreall.sha256 names.  The options of its build.sh work here too
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
core=$(cd "${CORE:-$here/../coreall}" && pwd -P)
root=$(cd "$core/../../.." && pwd -P)
kind=$1 out=$(realpath -m "$2") src=$(cd "${3:-$root/src}" && pwd -P)
(cd "$core" && sha256sum --quiet -c "$here/coreall.sha256") || { echo "ERROR: $core is not the text in coreall.sha256"; exit 1; }
# a tree of links with a changed copy of ../coreall
tree=$out/tree text=$out/tree/formal/rv64gc/coreall
rm -rf "$tree"
mkdir -p "$text"
ln -s "$src" "$tree/src"
if [ -z "${WFI_BIT:-}" ]; then ln -s "$root/config" "$tree/config"
else   # not for the proof: a shorter time limit of WFI, so that a search from reset can reach it
  cp -rL "$root/config" "$tree/config"
  sed -i -E "s/^(localparam WFI_TIMEOUT_BIT *= *32'd)16;/\1$WFI_BIT;/" "$tree/config/rv64gc/config.vh"
  [ "$(diff "$root/config/rv64gc/config.vh" "$tree/config/rv64gc/config.vh" | grep -c '^>')" = 1 ] || { echo "ERROR: WFI_TIMEOUT_BIT in config.vh has another form"; exit 1; }
fi
ln -s "$root/formal/common" "$tree/formal/common"
ln -s "$root/formal/rv32e" "$tree/formal/rv32e"
ln -s "$core/../fpu" "$tree/formal/rv64gc/fpu"
while read -r _ name; do install -D -m u+rw,a+rx "$core/$name" "$text/$name"; done < "$here/coreall.sha256"
cp "$here"/why.svh "$here"/why_guides.svh "$text"
python3 "$here/patch.py" "$text" "$kind"
# the copy has other models now; coreall.sha256 has just checked the old ones
sed -i '/ mmu\/tlb_on_model.sv\| mmu\/walk_rules.sv\| cache\/cache_env.sv\| cache\/bus_env.sv/d' "$text/models.sha256"
"$text/build.sh" "$out" "$src"
