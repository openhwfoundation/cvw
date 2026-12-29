#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
"""Collect the official Sail text that defines one class of rv64gc integer instructions.

Usage: extract.py <sail-riscv checkout> <output directory> <class>
       extract.py --list [arith|muldiv|compressed]    print the classes

This is the 64-bit counterpart of ../../../rv32imc/units/sail/extract.py.  It writes the model files to compile, their list in
wally.files, and the configuration in sail.json: config/rv64gc/act/sail.json, as ../../../rv32imc/sail/config.py prepares it.

Sail's SystemVerilog backend takes exponential time in the number of decode clauses, so each class is built by itself.
int_equiv.sv and decompress_equiv.sv prove that the classes do not overlap, and that a word in no class is illegal in the RTL.

The official text of encdec, encdec_compressed and execute is kept, with these changes:
  - subtraction is bound to sub_bits, because the backend does not have sub_vec
  - $[split ...] and $[wavedrom ...] attributes are dropped.  They only guide the code generator and the documentation.
  - clauses that disassemble or access CSRs are dropped, except the first of each, which completes the definition
  - currentlyEnabled is replaced by table.sail, which enabled_equiv.sv proves equal to it
  - xlen is the number 64 instead of the name of a setting, so that Sail can check the ranges below.  The setting is checked to be 64.
  - "foreach" loops become copies of their body, one for each value of the index, because the backend has no loops.  A function
    with a width parameter gets the one width with which this class calls it (WIDTHS); Sail's type checker rejects a wrong one.
"""

import json
import pathlib
import re
import shutil
import subprocess
import sys

here = pathlib.Path(__file__).resolve().parent
rv32imc = here / "../../../rv32imc"

# Class: instructions, the operations to keep of those with several, and the width at which the class calls the functions with loops
ARITH: dict[str, tuple[list[str], list[str], int]] = {
    "upper": (["UTYPE"], [], 0),
    "itype": (["ITYPE"], [], 0),
    "addiw": (["ADDIW"], [], 0),
    "shifti": (["SHIFTIOP"], [], 0),
    "shiftiw": (["SHIFTIWOP"], [], 0),
    "addsub": (["RTYPE"], ["ADD", "SUB"], 0),
    "slt": (["RTYPE"], ["SLT", "SLTU"], 0),
    "logic": (["RTYPE"], ["AND", "OR", "XOR"], 0),
    "shift": (["RTYPE"], ["SLL", "SRL", "SRA"], 0),
    "addsubw": (["RTYPEW"], ["ADDW", "SUBW"], 0),
    "shiftw": (["RTYPEW"], ["SLLW", "SRLW", "SRAW"], 0),
    "zba": (["SLLIUW", "ZBA_RTYPEUW", "ZBA_RTYPE"], [], 0),
    "rori": (["RORI", "RORIW"], [], 0),
    "rotw": (["ZBB_RTYPEW"], [], 0),
    "rot": (["ZBB_RTYPE"], ["ROL", "ROR"], 0),
    "logicn": (["ZBB_RTYPE"], ["ANDN", "ORN", "XNOR"], 0),
    "minmax": (["ZBB_RTYPE"], ["MAX", "MAXU", "MIN", "MINU"], 0),
    "extend": (["ZBB_EXTOP"], [], 0),
    "bytes": (["REV8", "ORCB", "BREV8"], [], 64),
    "cpop": (["CPOP"], [], 64),
    "cpopw": (["CPOPW"], [], 32),
    "clz": (["CLZ"], [], 64),
    "clzw": (["CLZW"], [], 32),
    "ctz": (["CTZ"], [], 64),
    "ctzw": (["CTZW"], [], 32),
    "bitimm": (["ZBS_IOP"], [], 0),
    "bit": (["ZBS_RTYPE"], [], 0),
    "pack": (["ZBKB_RTYPE", "ZBKB_PACKW"], [], 0),
    "czero": (["ZICOND_RTYPE"], [], 0),
    "clmul": (["CLMUL"], [], 64),
    "clmulh": (["CLMULH"], [], 64),
    "clmulr": (["CLMULR"], [], 64),
    "xperm8": (["XPERM8"], [], 64),
    "xperm4": (["XPERM4"], [], 64),
    "aesenc": (["AES64ESM", "AES64ES"], [], 0),
    "aesdec": (["AES64DSM", "AES64DS"], [], 0),
    "aeskey": (["AES64KS1I", "AES64KS2", "AES64IM"], [], 0),
    "sha256": (["SHA256SUM0", "SHA256SUM1", "SHA256SIG0", "SHA256SIG1"], [], 0),
    "sha512s": (["SHA512SUM0", "SHA512SUM1"], [], 0),
    "sha512g": (["SHA512SIG0", "SHA512SIG1"], [], 0),
}
MULDIV: dict[str, tuple[list[str], list[str], int]] = {
    "mul": (["MUL", "MULW"], [], 0),
    "div": (["DIV"], [], 0),
    "rem": (["REM"], [], 0),
    "divw": (["DIVW", "REMW"], [], 0),
}
# Compressed classes: compressed instructions, the 32-bit instructions that the RTL makes from them, operations
COMPRESSED: dict[str, tuple[list[str], list[str], list[str]]] = {
    "addi4spn": (["C_ADDI4SPN", "C_ANDI"], ["ITYPE"], []),
    "addi": (["C_NOP", "C_ADDI"], ["ITYPE"], []),
    "caddiw": (["C_ADDIW"], ["ADDIW"], []),
    "li": (["C_LI", "C_ADDI16SP"], ["ITYPE"], []),
    "lui": (["C_LUI"], ["UTYPE", "ITYPE"], []),
    "shiftr": (["C_SRLI", "C_SRAI"], ["SHIFTIOP"], []),
    "shiftl": (["C_SLLI"], ["SHIFTIOP", "ITYPE"], []),
    "subxor": (["C_SUB", "C_XOR"], ["RTYPE"], ["SUB", "XOR"]),
    "orand": (["C_OR", "C_AND"], ["RTYPE"], ["OR", "AND"]),
    "rtypew": (["C_SUBW", "C_ADDW"], ["RTYPEW"], ["SUBW", "ADDW"]),
    "move": (["C_MV", "C_ADD"], ["RTYPE", "ITYPE"], ["ADD"]),
    "ntl": (["C_NTL"], ["ITYPE"], []),
    "not": (["C_ZEXT_B", "C_NOT"], ["ITYPE"], []),
    "ext": (["C_SEXT_B", "C_ZEXT_H", "C_SEXT_H"], ["ZBB_EXTOP"], []),
    "zextw": (["C_ZEXT_W"], ["ZBA_RTYPEUW"], []),
    # The decoded instruction is compared for these, not its effect: see same.sail
    "cmul": (["C_MUL"], ["MUL"], []),
    "loadw": (["C_LW", "C_LWSP"], ["LOAD"], []),
    "loadd": (["C_LD", "C_LDSP"], ["LOAD"], []),
    "loadz": (["C_LBU", "C_LHU", "C_LH"], ["LOAD"], []),
    "storew": (["C_SW", "C_SWSP"], ["STORE"], []),
    "stored": (["C_SD", "C_SDSP"], ["STORE"], []),
    "storez": (["C_SB", "C_SH"], ["STORE"], []),
    "fp": (["C_FLD", "C_FLDSP", "C_FSD", "C_FSDSP"], ["LOAD_FP", "STORE_FP"], []),
    "jump": (["C_J", "C_JAL"], ["JAL"], []),
    "jumpr": (["C_JR", "C_JALR"], ["JALR"], []),
    "branch": (["C_BEQZ", "C_BNEZ"], ["BTYPE"], []),
    "ebreak": (["C_EBREAK"], ["EBREAK"], []),
}
# The number of fields of the instructions that are compared after decoding
FIELDS = {"MUL": 4, "LOAD": 5, "STORE": 4, "LOAD_FP": 4, "STORE_FP": 4, "JAL": 2, "JALR": 3, "BTYPE": 4, "EBREAK": 0}
# Instructions of these files that are in no class, because they need xlen == 32
ONLY32 = """ZIP UNZIP AES32ESMI AES32ESI AES32DSMI AES32DSI
    SHA512SIG0L SHA512SIG0H SHA512SIG1L SHA512SIG1H SHA512SUM0R SHA512SUM1R""".split()
# Instructions of base_insts.sail that belong to other parts of the proof
OTHER = "JAL JALR BTYPE LOAD STORE FENCE_TSO FENCE ECALL MRET SRET EBREAK WFI SFENCE_VMA".split()

FILES = [
    "extensions/I/base_insts.sail",
    "extensions/M/mext_insts.sail",
    "extensions/B/zba_insts.sail",
    "extensions/B/zbb_insts.sail",
    "extensions/B/zbc_insts.sail",
    "extensions/B/zbs_insts.sail",
    "extensions/K/zbkb_insts.sail",
    "extensions/K/zbkx_insts.sail",
    "extensions/K/zkn_insts.sail",
    "extensions/Zicond/zicond_insts.sail",
]
FP = "extensions/FD/fext_insts.sail"
# These files hold every compressed instruction of this configuration.  It has no Zcf, Zcmop and Zicfiss.
CFILES = [
    "extensions/C/zca_insts.sail",
    "extensions/C/zcb_insts.sail",
    "extensions/FD/zcd_insts.sail",
    "extensions/Zihintntl/zihintntl_insts.sail",
]
# Helper functions that a class needs, of files whose other helpers belong to jumps, CSRs and floating-point arithmetic
HELPERS = {"LOAD": "valid_load_encdec", "LOAD_FP": "float_load_store_width_supported"}

if sys.argv[1:2] == ["--list"]:
    groups = {"arith": ARITH, "muldiv": MULDIV, "compressed": COMPRESSED}
    print(*[name for group in (sys.argv[2:] or groups) for name in groups[group]])
    sys.exit()
model = pathlib.Path(sys.argv[1]) / "model"
out = pathlib.Path(sys.argv[2])
cls = sys.argv[3]
cnames: list[str] = []
width = 0
if cls in COMPRESSED:
    cnames, names, ops = COMPRESSED[cls]
else:
    names, ops, width = {**ARITH, **MULDIV}[cls]
compare = bool(cnames) and names[0] in FIELDS
helpers = [HELPERS[name] for name in names if compare and name in HELPERS]
names = names + cnames

KEYWORD = r"(?m)^(?=(?:private )?(?:mapping|function|scattered|union|val|enum|struct|type|let|register|overload|bitfield|termination_measure)\b|\$\[)"
UNUSED = "let platform_event_selectors : list(event_selector) = config platform.event_selectors\n"
NAMES = r"mapping clause (csr_name_map|extensionName|assembly)\b"
CSRS = r"function clause (is_CSR_accessible|read_CSR|write_CSR|is_CSR_exception_virtual|get_ireg|set_ireg)\b"
kept: set[str] = set()


def between(text: str, start: str, end: str) -> str:
    """Return text from the first start up to the next end, both of which must exist."""
    first = text.index(start)
    return text[first : text.index(end, first)]


def replace(text: str, old: str, new: str) -> str:
    """Replace the only occurrence of old."""
    if text.count(old) != 1:
        sys.exit(f"extract.py: not exactly one {old!r}")
    return text.replace(old, new)


def drop(text: str) -> str:
    """Remove dropped clauses, except the first of each, which Sail needs to complete the definition."""
    result = []
    for chunk in re.split(KEYWORD, text):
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


LOOP = re.compile(r"(?m)^( *)foreach \((\w+) from (.+?) (to|downto) (.+?)(?: by (\d+))?\)( \{)?\n")


def unroll(text: str, size: int) -> str:
    """Replace each foreach loop by copies of its body, with the value of the index in place of its name."""
    while match := LOOP.search(text):
        indent, index, first, direction, last, step, brace = match.groups()
        value = {"'n": size, "'m": size, "xlen": 64, "xlen_bytes": 8}
        bounds = []
        for bound in (first, last):
            for name, number in value.items():
                bound = re.sub(rf"(?<!\w){name}\b", str(number), bound)
            if not re.fullmatch(r"[\d()+* -]+", bound):
                sys.exit(f"extract.py: unexpected loop bound {bound}")
            bounds.append(eval(bound))  # digits and operators only
        rest = text[match.end() :]
        if brace:
            body, close, rest = rest.partition(f"\n{indent}}}")
            rest = rest.removeprefix(";")
        else:
            body, close, rest = rest.partition(";\n")
            rest = "\n" + rest
        if not close:
            sys.exit("extract.py: a loop without an end")
        by = int(step or 1) * (1 if direction == "to" else -1)
        copies = []
        for i in range(bounds[0], bounds[1] + (1 if by > 0 else -1), by):
            copies.append(f"{indent}{{\n" + re.sub(rf"\b{index}\b", str(i), body).rstrip().rstrip(";") + f"\n{indent}}};")
        text = text[: match.start()] + "\n".join(copies) + rest
    return text


LOOPS = ("brev8", "rev8", "carryless_mul", "carryless_mulr", "count_ones", "lowest_index_of", "highest_index_of")


def widths(text: str) -> str:
    """Give the functions with loops in arithmetic.sail the one width of this class, and drop them if the class has none."""
    chunks = re.split(KEYWORD, text)
    result = []
    for chunk in chunks:
        match = re.match(r"(private )?(?:val|function) (\w+)", chunk)
        name = match.group(2) if match else ""
        if chunk.startswith("$[test]") or chunk.startswith("$[property]") or name.startswith("test_") or name in ("cmulr_equivalence", "carryless_mul_reversed"):
            continue
        if name in LOOPS or re.match(r"(least|most)_significant_|count_(leading|trailing)_", name):
            if not width:
                continue
            chunk = re.sub(r"forall '[mn], [^.]*\. ?", "", chunk)
            chunk = re.sub(r"'[mn]\b", str(width), unroll(chunk, width))
        result.append(chunk)
    return "".join(result)


# Collect the clauses of this class, and the helper functions and mappings of the files that they come from
found: list[str] = []
insts = ""
cfound: list[str] = []
for file in FILES + [FP] + CFILES:
    text = (model / file).read_text()
    defined = re.findall(r"(?m)^union clause instruction = (\w+)", text)
    if file in FILES:
        found += defined
    if file in CFILES:
        cfound += [name for name in defined if name != "NTL"]
    if not set(defined) & set(names):
        continue
    for chunk in re.split(KEYWORD, text)[1:]:
        if chunk.startswith("$["):
            chunk = re.sub(r"^\$\[(split|wavedrom)[^\n]*\n", "", chunk)
            if chunk.strip() and not chunk.lstrip().startswith("//"):
                sys.exit(f"extract.py: unexpected attribute {chunk[:60]}")
            continue
        match = re.match(r"(?:union clause instruction = |mapping clause (?:encdec|encdec_compressed|assembly) *= |function clause execute *\(?)(\w+)", chunk)
        if match:
            if match.group(1) not in names or (chunk.startswith("mapping clause assembly") and "assembly" in kept):
                continue
            if compare and chunk.startswith("function clause execute") and match.group(1) not in cnames:
                continue  # the instruction is compared, not executed
            if ops and match.group(1) != "ITYPE" and chunk.startswith("mapping clause encdec ") and re.search(r", (\w+)\)", chunk).group(1) not in ops:
                continue
            if chunk.startswith("mapping clause assembly"):
                kept.add("assembly")
        elif re.match(r"function clause currentlyEnabled|mapping clause assembly|mapping (bit_maybe|fence_bits)", chunk):
            continue
        elif file in (FILES[0], FP) and not re.match(r"mapping (?!clause)" if file == FILES[0] else r"(?!)", chunk):
            defines = re.match(r"(?:private )?(?:val|function) (\w+)", chunk)
            if not defines or defines.group(1) not in helpers:
                continue  # helpers of jumps, of the SYSTEM instructions and of floating-point arithmetic
        insts += chunk
if sorted(found) != sorted([n for n in {n for group in (ARITH, MULDIV) for c in group.values() for n in c[0]}] + ONLY32 + OTHER):
    sys.exit("extract.py: the classes do not hold every instruction")
if sorted(cfound) != sorted(name for group in COMPRESSED.values() for name in group[0]):
    sys.exit("extract.py: the classes do not hold every compressed instruction exactly once")
official = {re.sub(r".*/model/", "", str(path)) for path in model.rglob("*.sail") if "mapping clause encdec_compressed" in path.read_text()}
others = {"extensions/FD/zcf_insts.sail", "mops/Zcmop/zcmop_insts.sail", "extensions/cfi/zicfiss_insts.sail", "postlude/insts_end.sail"}
if official - others != set(CFILES):
    sys.exit(f"extract.py: unexpected files with compressed instructions: {sorted(official)}")
fregs = ""
if cls == "fp":  # the register names, without the registers.  They must come before the instructions.
    regs = (model / "extensions/FD/fdext_regs.sail").read_text()
    chunks = re.split(KEYWORD.replace("type|", "type|newtype|"), regs)
    fregs = "".join(c for c in chunks if re.match(r"(newtype (fregidx|cfregidx)|function cfregidx_to_fregidx|mapping (encdec_c?freg|c?freg_name|freg_(?:abi|arch)_name_raw))\b", c))
insts = unroll(insts, width)
if "maybe_u" in insts and "mapping maybe_u" not in insts:
    insts = between((model / FILES[0]).read_text(), "mapping maybe_u", "mapping clause") + insts

core = re.findall(r"core/\w+\.sail", between((model / "riscv.sail_project").read_text(), "\ncore {", "\n}"))
types = [
    "extensions/A/aext_types.sail",
    "extensions/Csrind/csrind_types.sail",
    "extensions/Zicbom/zicbom_types.sail",
    "extensions/Zicbop/zicbop_types.sail",
    "extensions/pointer_masking/pm_types.sail",
    "extensions/M/mext_types.sail",
    "extensions/B/bext_types.sail",
    "extensions/Zicond/zicond_types.sail",
]
files = ["prelude/prelude.sail", "prelude/errors.sail"] + types + core + ["exceptions/sys_exceptions.sail", "exceptions/sync_exception.sail"] + ["extensions/I/base_types.sail", "extensions/cfi/zicfilp_regs.sail"]
if cls.startswith("aes"):
    files.append("extensions/K/types_kext.sail")
if cls == "ntl":
    files.append("extensions/Zihintntl/zihintntl_types.sail")
shutil.rmtree(out, ignore_errors=True)
for name in files:
    (out / name).parent.mkdir(parents=True, exist_ok=True)
    text = (model / name).read_text()
    if name == "core/arithmetic.sail":
        text = widths(text)
    if name == "core/xlen.sail":
        text = replace(text, "type xlen : Int = config base.xlen", "type xlen : Int = 64")
    (out / name).write_text(drop(text).replace(UNUSED, "").replace('_: "sub_vec"}', '_: "sub_bits"}'))
(out / "wally").mkdir()
(out / "wally/begin.sail").write_text(fregs + (here / "begin.sail").read_text())
if compare:
    step = (here / "same.sail").read_text()
    cases = []
    for name in names:
        if name in FIELDS:
            left, right = ([f"{side}{i}" for i in range(FIELDS[name])] for side in "ab")
            equal = " & ".join(f"{a} == {b}" for a, b in zip(left, right)) or "true"
            if name == "MUL":  # the last field is a structure
                equal = equal.replace("a3 == b3", " & ".join(f"a3.{f} == b3.{f}" for f in ("result_part", "signed_rs1", "signed_rs2")))
            cases.append(f"    {name}({', '.join(left)}) => match b {{ {name}({', '.join(right)}) => {equal}, _ => false }},\n")
    (out / "wally/step.sail").write_text(replace(step, "    // the cases, from extract.py\n", "".join(cases)))
else:
    shutil.copy(here / ("compressed.sail" if cnames else "arith.sail"), out / "wally/step.sail")
if cnames:
    path = out / "wally/begin.sail"
    path.write_text(path.read_text() + "\nval encdec_compressed : instruction <-> bits(16)\nscattered mapping encdec_compressed\nunion clause instruction = C_ILLEGAL : half\n")
(out / "wally/insts.sail").write_text(insts)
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
insts_file.write_text((here / "table.sail").read_text() + "\n" + insts_file.read_text())
sail_json = here / "../../../../config/rv64gc/act/sail.json"
subprocess.run([sys.executable, rv32imc / "sail/config.py", sail_json, out / "sail.json"], check=True, stdout=subprocess.DEVNULL)
if json.loads((out / "sail.json").read_text())["base"]["xlen"] != 64:
    sys.exit("extract.py: base.xlen is not 64")
