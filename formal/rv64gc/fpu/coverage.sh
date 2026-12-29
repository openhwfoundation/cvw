#!/usr/bin/env bash
# coverage.sh: prove that every instruction word the FPU accepts is in exactly one class of coverage.sv
# usage: coverage.sh <output directory> [src directory]
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
. "$(dirname "$0")/lib.sh"
mkdir -p "$1"
out=$(realpath "$1")
src=$(realpath "${2:-$root/src}")
REGFILE=$here/fregfile_any.sv
if build coverage coverage "" "$src" $(rtl "$src") "$here/coverage.sv"; then
  bounded coverage 1 bitwuzla,yices,certificate
  covers coverage 1
fi
exit $failed
