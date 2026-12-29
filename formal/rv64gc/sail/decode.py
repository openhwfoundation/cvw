#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
"""Build a Sail project that tells which decode clauses of the official model match an instruction word.

Usage: decode.py <sail-riscv model directory> <output directory>

The 64-bit counterpart of ../../rv32imc/sail/decode.py, which explains the method.  Each of the more than 400 clauses gets a decoder
of its own.  The official decoder takes the first clause that matches, and the last one, ILLEGAL, matches everything, so a word is
illegal exactly when no other clause matches it.  wally_decode sets one bit of w_match for each clause; clauses.txt lists them.
clauses.svh has the masks of the clauses of each instruction, of the extensions of this configuration, and of floating point.
"""

import re
import subprocess

from model import between, copy_model, out, replace, single_clauses, use_table

copy_model()
# Keep the project up to the postlude.  What follows is not part of the model's instructions.
project = (out / "riscv.sail_project").read_text()
project = project[: project.index("\nunit_tests {")]
(out / "riscv.sail_project").write_text(project)
listed = subprocess.run(["sail", "--project", "riscv.sail_project", "--all-modules", "--list-files"], cwd=out, capture_output=True, text=True, check=True)
# The export cannot pass a vector of register numbers.  The function looks at it only for RV32 with Zdinx, and returns true otherwise.
name = "extensions/FD/dext_insts.sail"
body = between((out / name).read_text(), "function validDoubleRegs(n, regs) = {\n  if currentlyEnabled(Ext_Zdinx) & xlen == 32 then {", "\n}\n") + "\n}\n"
replace(name, body, "function w_double_regs() -> bool = not(currentlyEnabled(Ext_Zdinx) & xlen == 32)\n")
for name in ("extensions/FD/dext_insts.sail", "extensions/FD/zfh_insts.sail"):
    text = (out / name).read_text()
    (out / name).write_text(re.sub(r"validDoubleRegs\(\[[\w, ]+\]\)", "w_double_regs()", text))
clauses = single_clauses(out, listed.stdout.split())
use_table()
(out / "clauses.txt").write_text("".join(f"{i} {m} {f} {left}\n" for i, (m, f, left) in enumerate(clauses)))


def mask(test) -> str:
    """Return a SystemVerilog constant with a one for each clause that passes the test."""
    return f"{len(clauses)}'h{sum(1 << i for i, clause in enumerate(clauses) if test(*clause)):x}"


# The files with instructions of this configuration.  The proof shows that no clause of another file ever matches.
FP = r"extensions/FD/\w+_insts\.sail"
KEPT = FP + r"|extensions/(I/base|M/mext|A/zaamo|A/zalrsc|C/zca|C/zcb|B/zb[abcs]|K/zbk[bx]|K/zkn|Zicsr/zicsr|Zifencei/zifencei|Zicond/zicond"
KEPT += r"|Zicbo[mpz]/zicbo[mpz]|Svinval/svinval|Zihintntl/zihintntl|Zihintpause/zihintpause)_insts\.sail"
names = sorted({left.split("(")[0] for _, name, left in clauses if re.match(KEPT, name)})
lines = [f"localparam int NCLAUSE = {len(clauses)};", f"localparam logic [NCLAUSE-1:0] WORD = {mask(lambda m, f, left: m == 'encdec')};"]
lines.append(f"localparam logic [NCLAUSE-1:0] KEPT = {mask(lambda m, f, left: bool(re.match(KEPT, f)))};")
lines.append(f"localparam logic [NCLAUSE-1:0] FLOAT = {mask(lambda m, f, left: bool(re.match(FP, f)))};")
for one in names:
    test = lambda m, f, left, one=one: bool(re.match(KEPT, f)) and left.split("(")[0] == one  # noqa: E731
    lines.append(f"localparam logic [NCLAUSE-1:0] OP_{one} = {mask(test)};")
words = (len(clauses) + 31) // 32
matches = ", ".join(f"out_w_match_{i}" for i in reversed(range(words)))
lines += [f"logic [{words * 32 - 1}:0] AllMatch;", f"assign AllMatch = {{{matches}}};"]
(out / "clauses.svh").write_text("\n".join(lines) + "\n")
top = [f"register w_match_{i} : bits(32)\n" for i in range(words)]
top.append("\nval wally_decode : bits(32) -> unit\nfunction wally_decode(w) = {\n")
for i in range(words):
    bits = []
    for k in range(32 * i + 31, 32 * i - 1, -1):
        arg = "" if k >= len(clauses) else "w" if clauses[k][0] == "encdec" else "w[15 .. 0]"
        bits.append(f"bool_bit(w_enc_{k}_backwards_matches({arg}))" if arg else "0b0")
    top.append(f"  w_match_{i} = " + "\n    @ ".join(bits) + ";\n")
top.append("}\n")
(out / "wally").mkdir()
(out / "wally/decode.sail").write_text("".join(top))
project += "\nwally {\n  after postlude\n  requires prelude, core, sys, extensions, mops, postlude\n  files wally/decode.sail\n}\n"
(out / "riscv.sail_project").write_text(project)
print(f"decode.py: {len(clauses)} clauses")
