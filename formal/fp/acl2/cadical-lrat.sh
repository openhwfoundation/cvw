#!/bin/bash
# SAT solver for ACL2's SATLINK: writes an LRAT proof beside the input.  ACL2 checks that proof.
# lrat-trim (from lrat-trim.c, on the path) shortens the proof on the way.
#
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
rm -f "$1.lrat" "$1.pipe"; mkfifo "$1.pipe"
lrat-trim < "$1.pipe" > "$1.lrat" &
timeout "${SAT_TIMEOUT:-600}" cadical -q --lrat --no-binary "$1" "$1.pipe"
r=$?
wait; rm -f "$1.pipe"
[ $r = 10 ] || [ $r = 20 ] || echo "c solver stopped with code $r" >&2
exit $r
