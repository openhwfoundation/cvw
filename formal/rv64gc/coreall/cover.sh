#!/usr/bin/env bash
# cover.sh: show that every kind of instruction of the stage is reached from reset, so the proof is not vacuous
# usage: cover.sh <directory with refine.il> <time limit in s>      TRACE=1 also writes each run as a VCD file, which takes most of an hour each
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
out=$1/cover
mkdir -p "$out"
# groups of covers: name, guide, covers, depth.  The assertions play no part here and are dropped for speed.
groups=${GROUPS_:-"fetch:1:cov_first,cov_lui,cov_five,cov_comp:24 units:1:cov_mul,cov_clmul,cov_xperm,cov_aes,cov_sha,cov_nobr:22
  split:2:cov_splits,cov_splitl:60 device:3:cov_devl,cov_devs:40 store:4:cov_stmiss,cov_wb:50 spill:5:cov_spill:45 fence:6:cov_fence,cov_afterf:32
  div:7:cov_div,cov_divbp:32 jump:8:cov_jump,cov_wrong,cov_after:45 splitf:9:cov_splitf:60 load:10:cov_load,cov_loaduse,cov_fwd:50
  trap:1:cov_illegal,cov_ecall,cov_ebreak,cov_fpoff,cov_csr,cov_lfault,cov_ffault:32 int:11:cov_int,cov_parti:55 partial:12:cov_partf:50 wfi:13:cov_wfi,cov_wfint:36
  sstc:14:cov_stip:32 mprv:15:cov_mprv:32 lock:16:cov_lock:36 ufault:17:cov_ufault:40 deleg:18:cov_deleg,cov_sret:75 sint:19:cov_user,cov_sint:60
  fencei:20:cov_fencei:60 lrsc:21:cov_sc,cov_scfail:50 amo:22:cov_amo,cov_amohit:50 amomis:23:cov_amomis:36 zero:24:cov_zero:50 inval:25:cov_inval:60
  cbflush:26:cov_cbflush:50 cbill:27:cov_cbill:60 waited:31:cov_waited:60
  walkf:32:cov_walkf,cov_walkfp:90 walkl:33:cov_walkl,cov_walkp,cov_pcmoves:90 walku:34:cov_walku:100 modes:35:cov_modes:110 askf:36:cov_ask_f2:100 walkg:37:cov_walkg:70 walkh:38:cov_walkg:70"}
# FP
[ -n "${GROUPS_:-}" ] || groups="$groups ffwd:40:cov_ffwd,cov_fflag:40 fload:41:cov_fload:60 fsplit:42:cov_fsplit:75 fbox:43:cov_fbox:50 fcvt:44:cov_fcvt:40 fdiv:45:cov_fdiv:60
  flfault:46:cov_flfault:40 frm:47:cov_frm:44 frmill:48:cov_frmill:44 fma:49:cov_fma:55 fint:50:cov_fint:50 ftrap:51:cov_ftrap:36 fdev:52:cov_fdev:50 fdirty:53:cov_fdirty:36
  fwalk:54:cov_fwalk,cov_fdivw:90 fwalks:55:cov_fwalk:80 fpagel:56:cov_fpage:90 fpages:57:cov_fpage:90 fcrossl:58:cov_fcross:130 fcrosss:59:cov_fcross:130
  fbehind:60:cov_fdivwalk,cov_fflagwalk,cov_fflagheld,cov_fflagfault:150 fsfence:61:cov_fsfence,cov_fsfflush:130
  walkfive:62:cov_both,cov_goeson:140 fdivgo:60:cov_fdivgo:150 fwalkgo:54:cov_fwalkgo:110"
# SHARE=<i>/<n> takes only every n-th group, from the i-th on
[ -z "${SHARE:-}" ] || groups=$(tr -s ' \n' '\n' <<< "$groups" | sed '/^$/d' | awk -v s="$SHARE" 'BEGIN {split(s, a, "/")} NR % a[2] == a[1] % a[2]')
run() { # name, guide, covers to keep, depth, time limit
  yosys -q -p "read_rtlil $out/guide$2/refine.il
    chformal -assert -remove
    select -set keep n:${3//,/ n:}
    delete t:\$cover @keep %d
    opt_clean -purge
    dffunmap
    write_smt2 -wires $out/$1.smt2" || { echo "FAIL covers $1: does not build"; return 1; }
  timeout "$5" yosys-smtbmc -s bitwuzla --presat -c -t "$4" ${TRACE:+--dump-vcd "$out/$1%.vcd"} "$out/$1.smt2" > "$out/$1.log" 2>&1
  local code=$? n
  n=$(grep -c 'Reached cover' "$out/$1.log")
  if [ $code = 0 ]; then echo "PASS covers $1: all $n reached"; else echo "FAIL covers $1: $n reached, exit code $code, see $out/$1.log"; return 1; fi
}
for g in $(for x in $groups; do cut -d: -f2 <<< "$x"; done | sort -u); do
  SMALL_DCACHE=$([ "$g" = 20 ] && echo 1) DEFS="-D PMP_REAL -D GUIDE=$g" "$here/build.sh" "$out/guide$g" > "$out/guide$g.txt" 2>&1 || { echo "FAIL covers: build of guide $g, see $out/guide$g.txt"; exit 1; }
done
status=0
for g in $groups; do
  while [ "$(jobs -rp | wc -l)" -ge "${JOBS:-4}" ]; do wait -n || status=1; done
  IFS=: read -r name guide sel depth <<< "$g"
  run "$name" "$guide" "$sel" "$depth" "$2" &
done
while [ "$(jobs -rp | wc -l)" -gt 0 ]; do wait -n || status=1; done
exit $status
