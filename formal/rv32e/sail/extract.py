#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
"""Collect the official Sail text that defines the RV32E instructions.

Usage: extract.py <sail-riscv checkout> <output directory> <instruction class>
       extract.py --classes    print the instruction classes

Copies the model files that the base instructions need, drops the clauses that only disassemble or access CSRs, and
lists the files to compile in wally.files.  The text is unchanged except that subtraction is bound to the
compiler's sub_bits, because the binding to sub_vec in prelude.sail does not exist in the SystemVerilog backend.
That backend takes exponential time in the number of decode clauses, so each instruction class is built by itself;
sail_equiv.sv proves that the classes do not overlap and that together they cover the specification.
"""

import pathlib
import re
import shutil
import sys

here = pathlib.Path(__file__).resolve().parent

# Instruction class: the Sail union clauses in it and, for RTYPE, the operations
CLASSES = {
    "jump": (["UTYPE", "JAL", "JALR", "BTYPE"], []),
    "imm": (["ITYPE"], []),
    "shiftimm": (["SHIFTIOP"], []),
    "addsub": (["RTYPE"], ["ADD", "SUB"]),
    "slt": (["RTYPE"], ["SLT", "SLTU"]),
    "logic": (["RTYPE"], ["AND", "OR", "XOR"]),
    "shift": (["RTYPE"], ["SLL", "SRL", "SRA"]),
    "load": (["LOAD"], []),
    "store": (["STORE"], []),
    "fence": (["FENCE_TSO", "FENCE"], []),
}
if sys.argv[1:] == ["--classes"]:
    sys.exit(print(*CLASSES))
model = pathlib.Path(sys.argv[1]) / "model"
out = pathlib.Path(sys.argv[2])
names, ops = CLASSES[sys.argv[3]]

# Clauses to drop: names of extensions and CSRs, disassembly, and CSR access.  rv32e has no CSRs and no Zicsr.
# The list of performance events is not used by anything here, and yosys-slang cannot read it.
UNUSED = "let platform_event_selectors : list(event_selector) = config platform.event_selectors\n"
NAMES = r"mapping clause (csr_name_map|extensionName|assembly)\b"
CSRS = r"function clause (is_CSR_accessible|read_CSR|write_CSR|is_CSR_exception_virtual|get_ireg|set_ireg)\b"
kept: set[str] = set()


def between(text: str, start: str, end: str) -> str:
    """Return text from the first start up to the next end, both of which must exist."""
    first = text.index(start)
    return text[first : text.index(end, first)]


def drop(text: str) -> str:
    """Remove dropped clauses, except the first of each, which Sail needs to complete the definition."""
    # A clause runs to the next blank line, or to a closing brace in column 0 when its first line opens one
    chunks = re.split(r"(?m)^(?=(?:private )?(?:mapping|function|scattered|union|val|enum|struct|type|let|register|overload|bitfield)\b)", text)
    result = []
    for chunk in chunks:
        match = re.match(rf"(?:private )?(?:{NAMES}|{CSRS})", chunk)
        if match:
            name = match.group(1) or match.group(2)
            if name in kept:
                first = chunk.split("\n", 1)[0]
                end = "\n}\n" if re.search(r"\{\s*(//.*)?$", first) else "\n\n"
                chunk = chunk.partition(end)[2]
            else:
                kept.add(name)
        result.append(chunk)
    return "".join(result)


# The base instruction file is divided into one section per instruction by comment rules.  The preamble defines
# Ext_C and the section after UTYPE defines jump_to; keep both when jumps are present.
base = (model / "extensions/I/base_insts.sail").read_text()
jalr = (model / "extensions/I/jalr_seq.sail").read_text()
base = between(base, "function clause currentlyEnabled(Ext_C)", "mapping bit_maybe_r")
sections = re.split(r"(?m)^// \*{20,}\n", base)
insts = sections[0]
for section in sections[1:]:
    match = re.search(r"union clause instruction = (\w+)", section)
    if match.group(1) in names if match else "JAL" in names:
        insts += section
if ops:
    insts = "".join(
        line
        for line in insts.splitlines(keepends=True)
        if not (m := re.match(r"mapping clause encdec = RTYPE\(rs2, rs1, rd, (\w+)\)", line)) or m.group(1) in ops
    )
if "JALR" in names:
    insts += jalr[jalr.index("function clause execute JALR") :]

# The official core files in project order, with the type definitions they need, and none of the sys hierarchy
listed = (model / "riscv.sail_project").read_text()
core = re.findall(r"core/\w+\.sail", between(listed, "\ncore {", "\n}"))
types = [
    "extensions/A/aext_types.sail",
    "extensions/Csrind/csrind_types.sail",
    "extensions/Zicbom/zicbom_types.sail",
    "extensions/Zicbop/zicbop_types.sail",
    "extensions/pointer_masking/pm_types.sail",
]
files = (
    ["prelude/prelude.sail", "prelude/errors.sail"]
    + types
    + core
    + ["exceptions/sys_exceptions.sail", "exceptions/sync_exception.sail"]
    + ["extensions/I/base_types.sail", "extensions/cfi/zicfilp_regs.sail"]
)
shutil.rmtree(out, ignore_errors=True)
for name in files:
    (out / name).parent.mkdir(parents=True, exist_ok=True)
    (out / name).write_text(drop((model / name).read_text()).replace(UNUSED, "").replace('_: "sub_vec"}', '_: "sub_bits"}'))
(out / "wally").mkdir()
(out / "wally/insts.sail").write_text(drop(insts))
for name in ("begin.sail", "step.sail"):
    shutil.copy(here / name, out / "wally" / name)
files += ["wally/begin.sail", "wally/insts.sail", "wally/step.sail"]
(out / "wally.files").write_text("\n".join(files) + "\n")
