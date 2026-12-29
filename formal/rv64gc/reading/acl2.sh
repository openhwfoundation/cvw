#!/usr/bin/env bash
# acl2.sh: let ACL2 read the FPU and write one clock cycle of it as <directory>/acl2.aig and acl2.vars
# usage: acl2.sh book|fresh <fpu_div_top|fpu_top> <directory with signals.lsp> [src directory] [module]
#   book   the design in the certified book of the ACL2 proofs, after comparing it with what VL reads from the source now
#   fresh  only what VL reads from the source now; for the controls
#   module fregfile: one cycle of the register file alone;  fmamult: only print what the multiplier assigns
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
mode=$1 top=$2 out=$(realpath "$3") src=$(realpath "${4:-$here/../../../src}") module=${5:-}
# FP: the ACL2 proofs.  ACL2_DIR: has sbcl and bld/acl2-8.7.  BOOKS and BOOKS_DIVSQRT: the BUILD directories of acl2/check.sh and acl2-divsqrt/check.sh
fp=${FP:-$here/../../fp}
tools=${ACL2_DIR:?}
if [ "$top" = fpu_div_top ]; then dir=acl2-divsqrt book=rtl-div check=${BOOKS_DIVSQRT:?}; else dir=acl2 book=rtl check=${BOOKS:?}; fi
export SBCL_HOME=$tools/sbcl/lib/sbcl PATH=$tools/sbcl/bin:$PATH

# The book reads the source as ../../../src; keep that shape.
rm -rf "$out/shape"
mkdir -p "$out/shape/formal/fp/$dir"
ln -s "$src" "$out/shape/src"
ln -s "$(realpath "$here/../../../config")" "$out/shape/config"
cp "$fp/$dir/$top.sv" "$out/shape/formal/fp/$dir"
if [ "$mode" = book ]; then
  cmp "$fp/$dir/$book.lisp" "$check/formal/fp/$dir/$book.lisp"
  cmp "$fp/$dir/$top.sv" "$check/formal/fp/$dir/$top.sv"
fi
{
  cat << EOF
(include-book "rtl/rel11/portcullis" :dir :system)
(include-book "centaur/sv/portcullis" :dir :system)
(include-book "centaur/fgl/portcullis" :dir :system)
(in-package "SV")
(set-ld-error-action (quote (:exit 1)) state)
EOF
  [ "$mode" = fresh ] || echo "(include-book \"$(realpath "$check/formal/fp/$dir/$book")\" :ttags :all :uncertified-okp nil)"
  cat << EOF
(include-book "centaur/sv/top" :dir :system)
(include-book "std/util/defconsts" :dir :system)
(include-book "centaur/vl/loader/top" :dir :system)
(include-book "oslib/ls" :dir :system)
EOF
  # the form with which the book reads the source
  awk '/^\(defconsts/ { on = 1 } /^;/ { on = 0 } on' "$fp/$dir/$book.lisp" | sed 's/\*fpu/*read/g'
  if [ "$mode" = fresh ]; then echo '(defconst *fpu* *read*)'; else echo '(assert-event (equal *fpu* *read*))
(value-triple (cw "SAME the design of the book and of the source~%"))'; fi
  if [ "$module" = fmamult ]; then
    cat << 'EOF'
(defun find-module (p mods) (declare (xargs :mode :program))
  (cond ((atom mods) nil) ((and (stringp (caar mods)) (str::strprefixp p (caar mods))) (cdar mods)) (t (find-module p (cdr mods)))))
(value-triple (cw "ASSIGN ~x0~%" (module->assigns (find-module "fmamult$" (design->modalist *fpu*)))))
EOF
  else
    # shellcheck disable=SC2016 # $ is part of a name in ACL2
    [ -z "$module" ] || echo '(defconst *whole* *fpu*) :redef! (defconst *fpu* (change-design *whole* :top "fregfile$FLEN=64")) :redef-'
    echo "(defconst *falling* $([ "$module" = fregfile ] && echo t || echo nil))"
    cat "$out/signals.lsp" "$here/step.lsp"
    echo "(write-step \"$out/acl2\" state)"
  fi
  echo '(good-bye 0)'
} > "$out/run.lsp"
rm -f "$out/acl2.aig" "$out/acl2.vars"
cd "$out/shape/formal/fp/$dir"
"$tools/bld/acl2-8.7/saved_acl2" < "$out/run.lsp" > "$out/acl2.log" 2>&1
[ "$module" = fmamult ] || grep -q WRITTEN "$out/acl2.log"
[ "$mode" = fresh ] || grep -q 'SAME the design' "$out/acl2.log"
