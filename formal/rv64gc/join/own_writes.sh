#!/usr/bin/env bash
# own_writes.sh: a build made from the build.ys of another part must write into its own directory, or it would replace the files of that part
# usage: own_writes.sh <script of Yosys> <directory>      exit 0 only if the script writes something, and only there
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -uo pipefail
awk -v d="$2/" '
  /^[ \t]*(write_[a-z0-9]+|tee|dump|design -export|exec)[ \t]/ { n++; if (index($NF, d) != 1 || $0 ~ /^[ \t]*(tee|dump|design|exec)/) { print "own_writes.sh: writes outside of " d ": " $0; bad = 1 } }
  END { if (!n) print "own_writes.sh: the script writes nothing"; exit bad || !n }' "$1"
