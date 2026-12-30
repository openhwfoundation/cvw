# shellcheck shell=bash
# clean_env.sh: forget the caller's environment, so that no variable in it can choose what is proved.  A check.sh sources it before anything else:
#   . ../common/clean_env.sh [variables that this check.sh documents]
# The scripts below a check.sh have settings such as SRC, DEPTH or LIMIT for mutants.sh and for work by hand.  One that is left over in a
# user's shell must not reach them: the run would prove something else and still say that it passed.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set +fnv                             # options that SHELLOPTS and BASHOPTS can bring
shopt -u nullglob failglob dotglob nocasematch nocaseglob
for name in $(compgen -e); do
  [[ " PATH HOME USER TMPDIR LANG LC_ALL TERM $* " == *" $name "* ]] || { export -n "$name"; unset "$name" 2> /dev/null || true; }
done
for name in $(compgen -A function); do unset -f "$name"; done
unset name
