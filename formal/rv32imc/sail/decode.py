#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
"""Build a Sail project that tells which decode clauses of the official model match an instruction word.

Usage: decode.py <sail-riscv model directory> <output directory> <table.sail>

clauses.py adds a copy of each of the more than 400 clauses.  The decoder takes the first clause that matches, and the last
one, ILLEGAL, matches everything.  So a word is illegal exactly when no other clause matches it.  wally_decode sets one bit
of w_match for each clause; clauses.txt lists them.
currentlyEnabled is replaced by table.sail, which enabled_equiv.sv proves equal to it.
"""

import pathlib
import re
import shutil
import subprocess
import sys

from clauses import single_clauses, use_table

model = pathlib.Path(sys.argv[1])
out = pathlib.Path(sys.argv[2])
shutil.rmtree(out, ignore_errors=True)
shutil.copytree(model, out)

# Keep the project up to the postlude.  What follows is not part of the model's instructions.
project = (out / "riscv.sail_project").read_text()
project = project[: project.index("\nunit_tests {")]
(out / "riscv.sail_project").write_text(project)
# A command line option of the simulator, false unless --enable-experimental-extensions is given
prelude = (out / "prelude/prelude.sail").read_text()
EXTERNAL = 'val sys_enable_experimental_extensions = pure "sys_enable_experimental_extensions" : unit -> bool'
if EXTERNAL not in prelude:
    sys.exit("decode.py: unexpected prelude.sail")
prelude = prelude.replace(EXTERNAL, "val sys_enable_experimental_extensions : unit -> bool\nfunction sys_enable_experimental_extensions() = false")
(out / "prelude/prelude.sail").write_text(prelude)

listed = subprocess.run(["sail", "--project", "riscv.sail_project", "--all-modules", "--list-files"], cwd=out, capture_output=True, text=True, check=True)
clauses = single_clauses(out, listed.stdout.split())
use_table(out, pathlib.Path(sys.argv[3]))
(out / "clauses.txt").write_text("".join(f"{i} {m} {f} {left}\n" for i, (m, f, left) in enumerate(clauses)))


def mask(test) -> str:
    """Return a SystemVerilog constant with a one for each clause that passes the test."""
    return f"{len(clauses)}'h{sum(1 << i for i, clause in enumerate(clauses) if test(*clause)):x}"


# The clauses of the base, M, C and CSR instructions, by instruction.  The proof shows that no other clause ever matches.
KEPT = r"extensions/(I/base_insts|M/mext_insts|C/zca_insts|Zicsr/zicsr_insts)\.sail"
names = sorted({left.split("(")[0] for _, name, left in clauses if re.match(KEPT, name)})
lines = [f"localparam int NCLAUSE = {len(clauses)};", f"localparam logic [NCLAUSE-1:0] WORD = {mask(lambda m, f, left: m == 'encdec')};"]
lines.append(f"localparam logic [NCLAUSE-1:0] KEPT = {mask(lambda m, f, left: bool(re.match(KEPT, f)))};")
for one in names:
    test = lambda m, f, left, one=one: bool(re.match(KEPT, f)) and left.split("(")[0] == one  # noqa: E731
    lines.append(f"localparam logic [NCLAUSE-1:0] OP_{one} = {mask(test)};")
matches = ", ".join(f"out_w_match_{i}" for i in reversed(range((len(clauses) + 31) // 32)))
lines.append(f"logic [{(len(clauses) + 31) // 32 * 32 - 1}:0] AllMatch;")
lines.append(f"assign AllMatch = {{{matches}}};")
(out / "clauses.svh").write_text("\n".join(lines) + "\n")
words = (len(clauses) + 31) // 32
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
