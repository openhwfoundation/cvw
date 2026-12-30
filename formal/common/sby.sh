# shellcheck shell=bash
# sby.sh: turn the results of sby into the PASS and FAIL lines of a check.sh.  Source it; it sets failed=1 on a failure.
# sby writes <task directory>/status, "<result> <exit code> <seconds>", as its last act.  Only PASS 0 passes, so a task that was
# stopped, ran out of time, lost its solver or got no answer from it is a failure.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
sby_pass() { # step, task directory...: every task passed
  local name=$1 dir
  shift
  for dir; do
    if ! grep -qs '^PASS 0 ' "$dir/status"; then echo "FAIL $name: $(cut -d' ' -f1 "$dir/status" 2> /dev/null || echo no result), see $dir/logfile.txt"; failed=1; return; fi
  done
  echo "PASS $name"
}

sby_half() { # step, task directory, basecase or induction: this half of a task in prove mode passed
  if [ -f "$2/status" ] && grep -q "summary: engine_0 .* returned pass for $3\$" "$2/logfile.txt"; then echo "PASS $1"
  else echo "FAIL $1: $(cut -d' ' -f1 "$2/status" 2> /dev/null || echo no result), see $2/logfile.txt"; failed=1; fi
}
