#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
"""Collect the official Sail text that defines a group of Zca or M instructions.

Usage: extract.py <sail-riscv checkout> <output directory> <class>

This follows ../../../rv32e/sail/extract.py, whose drop function it copies.  It writes the model files to compile, their
list in wally.files, and the configuration in rv32imc.json: config/rv32imc/act/sail.json, as ../../sail/config.py prepares it.
currentlyEnabled is replaced by ../../sail/table.sail, which ../../sail/enabled_equiv.sv proves equal to it.  The official function
calls itself, and yosys-slang takes exponential time and memory to read that.
The Sail text is unchanged except for the binding of subtraction, as in rv32e, and that a code-generation pragma
($[split ...]) is dropped.  wrap.py explains what it changes in the generated SystemVerilog.

Each compressed class holds some of the clauses of zca_insts.sail and the 32-bit instructions that they stand for.
Every instruction of zca_insts.sail must be in exactly one class; decompress_equiv.sv proves that the words the classes accept
do not overlap, and that a word in no class is illegal in the RTL.
"""

import pathlib
import re
import shutil
import subprocess
import sys

here = pathlib.Path(__file__).resolve().parent
rv32e = here / "../../../rv32e/sail"

# Class: compressed instructions, 32-bit instructions, and the operations of RTYPE or RTYPEW to keep.
# ITYPE is in the classes where the RTL turns a hint into addi x0, x0, 0.
CLASSES = {
    "addi4spn": (["C_ADDI4SPN", "C_ANDI"], ["ITYPE"], []),
    "addi": (["C_NOP", "C_ADDI"], ["ITYPE"], []),
    "li": (["C_LI", "C_ADDI16SP"], ["ITYPE"], []),
    "lui": (["C_LUI"], ["UTYPE", "ITYPE"], []),
    "shiftr": (["C_SRLI", "C_SRAI"], ["SHIFTIOP"], []),
    "shiftl": (["C_SLLI"], ["SHIFTIOP", "ITYPE"], []),
    "subxor": (["C_SUB", "C_XOR"], ["RTYPE"], ["SUB", "XOR"]),
    "orand": (["C_OR", "C_AND"], ["RTYPE"], ["OR", "AND"]),
    "move": (["C_MV", "C_ADD"], ["RTYPE", "ITYPE"], ["ADD"]),
    "ebreak": (["C_EBREAK"], ["EBREAK"], []),
    "jal": (["C_J", "C_JAL"], ["JAL"], []),
    "jalr": (["C_JR", "C_JALR"], ["JALR"], []),
    "branch": (["C_BEQZ", "C_BNEZ"], ["BTYPE"], []),
    "load": (["C_LW", "C_LWSP"], ["LOAD"], []),
    "store": (["C_SW", "C_SWSP"], ["STORE"], []),
    "mem64": (["C_LD", "C_SD", "C_LDSP", "C_SDSP"], ["LOAD", "STORE"], []),
    "addiw": (["C_ADDIW"], ["ADDIW"], []),
    "rtypew": (["C_SUBW", "C_ADDW"], ["RTYPEW"], ["SUBW", "ADDW"]),
    "mul": ([], ["MUL"], []),
    "div": ([], ["DIV", "REM"], []),
}

if sys.argv[1:] == ["--list"]:
    print(*CLASSES)
    sys.exit()
model = pathlib.Path(sys.argv[1]) / "model"
out = pathlib.Path(sys.argv[2])
cnames, names, ops = CLASSES[sys.argv[3]]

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


def sections(text: str) -> dict[str, str]:
    """Split an instruction file at its comment rules.  The text before the first instruction has the key ''."""
    parts: dict[str, str] = {}
    for part in re.split(r"(?m)^// \*{20,}\n", text):
        match = re.search(r"(?m)^union clause instruction = (\w+)", part)
        parts[match.group(1) if match else "jump_to" if "function jump_to" in part else ""] = part
    return parts


base_text = (model / "extensions/I/base_insts.sail").read_text()
base = sections(base_text)
mext = sections((model / "extensions/M/mext_insts.sail").read_text())
zca = sections((model / "extensions/C/zca_insts.sail").read_text())
listed = [name for group, _, _ in CLASSES.values() for name in group]
if sorted(listed) != sorted(name for name in zca if name):
    sys.exit("extract.py: the classes do not hold every instruction of zca_insts.sail exactly once")

insts = between(base_text, "function clause currentlyEnabled(Ext_C)", "// ****")
insts += between((model / "extensions/M/mext_insts.sail").read_text(), "function clause currentlyEnabled(Ext_M)", "union clause")
if {"JAL", "JALR", "BTYPE"} & set(names):
    insts += base["jump_to"]
if "DIV" in names:
    insts += between(base_text, "mapping maybe_u", "mapping clause")  # used by the one assembly clause that is kept
for name in names:
    text = base[name] if name in base else mext[name]
    if ops and name.startswith("RTYPE"):
        clause = r"(?m)^mapping clause encdec = RTYPEW?\(rs2, rs1, rd, (\w+)\).*\n(?:  .*\n)*"
        text = re.sub(clause, lambda m: m.group(0) if m.group(1) in ops else "", text)
    insts += text
if "JALR" in names:
    jalr = (model / "extensions/I/jalr_seq.sail").read_text()
    insts += jalr[jalr.index("function clause execute JALR") :]
for name in cnames:
    insts += zca[name]

core = re.findall(r"core/\w+\.sail", between((model / "riscv.sail_project").read_text(), "\ncore {", "\n}"))
types = [
    "extensions/A/aext_types.sail",
    "extensions/Csrind/csrind_types.sail",
    "extensions/Zicbom/zicbom_types.sail",
    "extensions/Zicbop/zicbop_types.sail",
    "extensions/pointer_masking/pm_types.sail",
    "extensions/M/mext_types.sail",
]
files = ["prelude/prelude.sail", "prelude/errors.sail"] + types + core + ["exceptions/sys_exceptions.sail", "exceptions/sync_exception.sail"] + ["extensions/I/base_types.sail", "extensions/cfi/zicfilp_regs.sail"]
shutil.rmtree(out, ignore_errors=True)
for name in files:
    (out / name).parent.mkdir(parents=True, exist_ok=True)
    (out / name).write_text(drop((model / name).read_text()).replace(UNUSED, "").replace('_: "sub_vec"}', '_: "sub_bits"}'))
(out / "wally").mkdir()
begin = (rv32e / "begin.sail").read_text()
step = (here / "step.sail").read_text()
if not cnames:  # no compressed instructions: use the rv32e step function
    step = (rv32e / "step.sail").read_text()
else:
    begin = begin.replace("union ExecutionResult = {\n", "union ExecutionResult = {\n  ExecuteAs                     : instruction,\n")
    begin += "\nval encdec_compressed : instruction <-> bits(16)\nscattered mapping encdec_compressed\nunion clause instruction = C_ILLEGAL : half\n"
(out / "wally/begin.sail").write_text(begin)
# split only tells the code generator to copy the whole clause for each operation, which makes the output much larger
(out / "wally/insts.sail").write_text(re.sub(r"(?m)^\$\[split \w+\]\n", "", drop(insts)))
(out / "wally/step.sail").write_text(step)
files += ["wally/begin.sail", "wally/insts.sail", "wally/step.sail"]
(out / "wally.files").write_text("\n".join(files) + "\n")

for path in out.rglob("*.sail"):
    text = path.read_text()
    new = re.sub(r"(?m)^function clause currentlyEnabled\(Ext_\w+\) *=(?:[^\n]*\n)(?:[ \t]+[^\n]*\n)*", "", text)
    new = re.sub(r"(?m)^(scattered function|termination_measure) currentlyEnabled\b.*\n", "", new)
    if "clause currentlyEnabled" in new:
        sys.exit(f"extract.py: unexpected text in {path}")
    path.write_text(new)
insts_file = out / "wally/insts.sail"
insts_file.write_text((here / "../../sail/table.sail").read_text() + "\n" + insts_file.read_text())
sail_json = here / "../../../../config/rv32imc/act/sail.json"
subprocess.run([sys.executable, here / "../../sail/config.py", sail_json, out / "rv32imc.json"], check=True, stdout=subprocess.DEVNULL)
