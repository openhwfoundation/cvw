#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
"""Collect the official sail-riscv text of one instruction that needs no floating-point arithmetic.

Usage: extract.py <sail-riscv checkout> <output directory> <instruction>

The decode and execute clauses, their helper functions and the NaN boxing are copied unchanged.  Everything else comes from begin.sail,
registers.sail and step.sail.  files.txt lists the files to compile, in order.  The SystemVerilog backend takes exponential time in the
number of decode clauses, so each instruction is built by itself.
"""

import pathlib
import re
import shutil
import sys

here = pathlib.Path(__file__).resolve().parent
model = pathlib.Path(sys.argv[1]) / "model"
out = pathlib.Path(sys.argv[2])
op = sys.argv[3]

# instruction: its file, its constructor of the instruction union, and the selector inside the constructor
OPS = {
    "FMV_X_H": ("zfh_insts", "F_UN_X_TYPE_H", True),
    "FMV_H_X": ("zfh_insts", "F_UN_F_TYPE_H", True),
    "FMV_X_W": ("fext_insts", "F_UN_TYPE_X_S", True),
    "FMV_W_X": ("fext_insts", "F_UN_TYPE_F_S", True),
    "FMV_X_D": ("dext_insts", "F_UN_X_TYPE_D", True),
    "FMV_D_X": ("dext_insts", "F_UN_F_TYPE_D", True),
    "FLI_H": ("zfa_insts", "FLI_H", False),
    "FLI_S": ("zfa_insts", "FLI_S", False),
    "FLI_D": ("zfa_insts", "FLI_D", False),
    "FCVTMOD_W_D": ("zfa_insts", "FCVTMOD_W_D", False),
    "LOAD_FP": ("fext_insts", "LOAD_FP", False),
    "STORE_FP": ("fext_insts", "STORE_FP", False),
}
TOP = r"(?m)^(?=(?:mapping|function|union|val|enum|type|newtype|let|register|scattered|overload)\b)"


def pick(name: str, pattern: str, count: int) -> list[str]:
    """The top-level definitions of a file whose first line matches pattern, without comments; there must be count of them."""
    text = re.sub(r"(?m)^(?://.*|\$\[.*\])\n", "", (model / name).read_text())
    found = [chunk.rstrip() + "\n" for chunk in re.split(TOP, text)[1:] if re.match(pattern, chunk)]
    if len(found) != count:
        sys.exit(f"extract.py: {len(found)} definitions match {pattern} in {name}, not {count}")
    return found


file, constructor, selected = OPS[op]
file, fext = f"extensions/FD/{file}.sail", "extensions/FD/fext_insts.sail"
types = pick("core/softfloat_interface.sail", r"type bits_", 10) + pick("extensions/FD/freg_type.sail", r"enum ", 28)
helpers = (
    pick("extensions/FD/fdext_regs.sail", r"(val|function) (canonical_NaN|nan_box|nan_unbox)\b", 6)
    + pick("extensions/FD/fdext_regs.sail", r"function canonical_NaN_[HSD]\b", 3)
    + pick(fext, r"function (nv|nx)Flag\b", 2)
    + pick("extensions/FD/dext_insts.sail", r"function fsplit_D\b", 1)
)
if op == "FCVTMOD_W_D":
    helpers += pick(file, r"function fcvtmod_helper\b", 1)
which = rf"\([^)]*\b{op}\)" if selected else r"\("
clauses = pick(file, rf"union clause instruction = {constructor}\b", 1)
clauses += pick(file, rf"mapping clause encdec = {constructor}{which}", 1)
clauses += pick(file, rf"function clause execute {constructor}{which}", 1)
# a slice of constant width gets that width as its type, which the backend does not work out; Sail's type checker checks it
clauses = [re.sub(r"\bF\((\w+)\)\[(15|31|63)\.\.0\]", lambda m: f"(F({m[1]})[{m[2]}..0] : bits({int(m[2]) + 1}))", c) for c in clauses]

shutil.rmtree(out, ignore_errors=True)
out.mkdir(parents=True)
# sub_vec has no binding in the SystemVerilog backend; bind subtraction to the compiler's sub_bits, as rv32e does
prelude = (model / "prelude/prelude.sail").read_text()
(out / "prelude.sail").write_text(prelude.replace('_: "sub_vec"}', '_: "sub_bits"}'))
(out / "types.sail").write_text("\n".join(types))
(out / "helpers.sail").write_text("\n".join(helpers))
(out / "insts.sail").write_text("\n".join(clauses))
for name in ("begin.sail", "registers.sail", "memory.sail", "step.sail"):
    shutil.copy(here / name, out / name)
memory = ["memory"] if op in ("LOAD_FP", "STORE_FP") else []
order = ["prelude", "types", "begin", "helpers", "registers", *memory, "insts", "step"]
(out / "files.txt").write_text("\n".join(f"{n}.sail" for n in order) + "\n")
