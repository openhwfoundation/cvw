#!/usr/bin/env bash
# cover.sh: show that every kind of instruction, trap and interrupt is reached from reset, so the proof is not vacuous
# usage: cover.sh <directory with refine.il> <time limit in s>
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
out=$1/cover
mkdir -p "$out"
# groups of covers, with the depth to search; the assertions play no part here and are dropped for speed
groups=${GROUPS_:-"alu:*.cov_op,*.cov_opimm,*.cov_srai,*.cov_subsra:12 branch:*.cov_brt,*.cov_brn:12 muldiv:*.cov_muldiv:14 bus:*.cov_*bus,cov_ldwait,cov_stwait,cov_alustal,cov_ldstall,cov_ststall:16
  tim:*.cov_*tim:14 trap:*.cov_trap:18 int:*.cov_int,cov_vector,cov_withdrawn:22 csr:cov_mret,cov_intuser,cov_csrw:20 user:cov_user,cov_userctr,cov_handler:45
  fetch:cov_half,cov_spill,cov_fault2,cov_target,cov_wrong,cov_comp,cov_undef,cov_five:20 wfi:cov_wfi,cov_wfiint,cov_late:30
  misc:cov_lui,cov_auipc,cov_jal,cov_jalr,cov_fence,cov_stld:16 div:cov_div17:32"}
run() { # name, covers to keep, depth, time limit
  local il=$out/../refine.il
  case $1 in csr|wfi|div) il=$out/guided/refine.il;; user) il=$out/user/refine.il;; esac
  yosys -q -p "read_rtlil $il
    chformal -assert -remove
    select -set keep n:${2//,/ n:}
    delete t:\$cover @keep %d
    opt_clean -purge
    dffunmap
    write_smt2 -wires $out/$1.smt2" || { echo "FAIL covers $1: does not build"; return 1; }
  timeout "$4" yosys-smtbmc -s bitwuzla --presat -c -t "$3" --dump-vcd "$out/$1%.vcd" "$out/$1.smt2" > "$out/$1.log" 2>&1
  local code=$? n
  n=$(grep -c 'Reached cover' "$out/$1.log")
  if [ $code = 0 ]; then echo "PASS covers $1: all $n reached"; else echo "FAIL covers $1: $n reached, exit code $code, see $out/$1.log"; return 1; fi
}
# the deepest covers are searched in a quiet environment, which only leaves out runs
DEFS=-DGUIDE=1 "$here/build.sh" "$out/guided" > "$out/guided.txt" 2>&1 &&
DEFS=-DGUIDE=2 "$here/build.sh" "$out/user" > "$out/user.txt" 2>&1 || { echo "FAIL covers: a guided build, see $out/guided.txt and $out/user.txt"; exit 1; }
status=0
for g in $groups; do
  while [ "$(jobs -rp | wc -l)" -ge "${JOBS:-4}" ]; do wait -n || status=1; done
  IFS=: read -r name sel depth <<< "$g"
  run "$name" "$sel" "$depth" "$2" &
done
while [ "$(jobs -rp | wc -l)" -gt 0 ]; do wait -n || status=1; done
wait || status=1
exit $status
