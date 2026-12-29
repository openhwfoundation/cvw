#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
"""Build a Sail project from the official model that exports the PMP, the PMA check and address translation.

Usage: extract.py <sail-riscv model directory> <output directory> <configuration>

All files are the official ones, in the official module structure, except:
  - the postlude and all instructions are left out; mmu.sail has the functions that the proofs call
  - "private" is dropped in the PMP and sys files, so that mmu.sail can call these functions
  - the loops over PMP entries become one copy of their body for each value of the index
  - the search of the list of memory regions is unrolled, and pmaCheck does not print
  - the generic functions of address translation become copies for Sv39, Sv48 and Sv57, and the recursive walk a copy for each level.
    There is no TLB, and tables.sail gives the page-table entries
  - xlen is the number 64 instead of the name of a setting
  - sys_enable_experimental_extensions, a command line option, returns false
  - currentlyEnabled is replaced by table.sail, which enabled_equiv.sv proves equal to it
  - a match whose arms test several things is regrouped (one test at a time, and the first arm that fits still wins), and the terms
    of a long "or" become functions, because the time of Sail's export doubles with each such arm or term.
    The function agree checks each regrouped match for every value
Every change stops with an error if the official text is not what it expects.
"""

import itertools
import json
import pathlib
import re
import shutil
import subprocess
import sys
from collections.abc import Callable

here = pathlib.Path(__file__).resolve().parent
model = pathlib.Path(sys.argv[1])
out = pathlib.Path(sys.argv[2])
shutil.rmtree(out, ignore_errors=True)
shutil.copytree(model, out)


def between(text: str, start: str, end: str) -> str:
    """Return text from the first start up to the next end, both of which must exist."""
    first = text.index(start)
    return text[first : text.index(end, first)]


def replace(name: str, old: str, new: str, times: int = 1) -> None:
    """Replace old in an output file, where it must occur the given number of times."""
    text = (out / name).read_text()
    if text.count(old) != times:
        sys.exit(f"extract.py: {name} has {text.count(old)} times {old!r}")
    (out / name).write_text(text.replace(old, new))


def unroll(name: str, head: str, values: range, end: str) -> None:
    """Replace the loop with this head by copies of its body."""
    text = (out / name).read_text()
    if text.count(head) != 1:
        sys.exit(f"extract.py: {name} does not contain exactly one {head!r}")
    index = re.search(r"foreach \((\w+)", head).group(1)
    body, _, rest = text[text.index(head) + len(head) :].partition(end)
    copies = "".join("{" + re.sub(rf"\b{index}\b", str(i), body).rstrip().rstrip(";") + "\n};\n" for i in values)
    (out / name).write_text(text[: text.index(head)] + (copies or "()\n") + rest)


# A command line option of the simulator, false unless --enable-experimental-extensions is given
replace("prelude/prelude.sail", 'val sys_enable_experimental_extensions = pure "sys_enable_experimental_extensions" : unit -> bool', "val sys_enable_experimental_extensions : unit -> bool\nfunction sys_enable_experimental_extensions() = false")

for name in ("pmp/pmp_regs.sail", "pmp/pmp_control.sail", "sys/mem.sail", "sys/pma.sail", "sys/vmem.sail", "sys/vmem_pte.sail", "sys/vmem_ptw.sail", "sys/vmem_tlb.sail"):
    text = (out / name).read_text()
    (out / name).write_text(re.sub(r"(?m)^private ", "", text))

# xlen is the number 64, so that Sail can check the widths
if json.loads(pathlib.Path(sys.argv[3]).read_text())["base"]["xlen"] != 64:
    sys.exit("extract.py: xlen is not 64")
replace("core/xlen.sail", "type xlen : Int = config base.xlen", "type xlen : Int = 64")

# PMP: 16 entries, and 64-bit configuration registers of 8 entries each
unroll("pmp/pmp_control.sail", "  foreach (i from 0 to sys_pmp_count - 1) {", range(16), "\n  };\n")
replace("pmp/pmp_control.sail", "  if sys_pmp_count == 0 then return None();\n", "  assert(sys_pmp_count == 16);\n")
unroll("pmp/pmp_regs.sail", "    foreach (i from 0 to 3) {", range(0), "\n    }\n")
unroll("pmp/pmp_regs.sail", "    foreach (i from 0 to 7) {", range(8), "\n    }\n")
# mmu.sail calls the functions of the CSR clauses, which have to be these
regs = " ".join((out / "pmp/pmp_regs.sail").read_text().split())
for clause in (
    "function clause read_CSR(0x3A @ idx : bits(4) if idx[0] == 0b0 | xlen == 32) = pmpReadCfgReg(unsigned(idx))",
    "= { let idx = unsigned(idx); pmpWriteCfgReg(idx, value); Ok(pmpReadCfgReg(idx)) }",
    "function clause read_CSR(0x3B @ idx : bits(4)) = pmpReadAddrReg(unsigned(0b00 @ idx))",
    "function clause write_CSR(0x3B @ idx : bits(4), value) = { let idx = unsigned(0b00 @ idx); pmpWriteAddrReg(idx, value); Ok(pmpReadAddrReg(idx)) }",
):
    if regs.count(clause) != 1:
        sys.exit(f"extract.py: pmp_regs.sail does not contain {clause!r}")

# PMA: the list of memory regions becomes constants, and the recursive search of the list becomes a chain of tests
name = "sys/pma.sail"
count = len(json.loads(pathlib.Path(sys.argv[3]).read_text())["wally"])
replace(name, "register pma_regions : list(PMA_Region) = config memory.regions", "register pma_regions : bool = false")
text = (out / name).read_text()
search = between(text, "function matching_pma_region_bits_range", "\n}\n") + "\n}\n"
tests = "".join(f"  if range_subset(base, size, w_region{i}.base, w_region{i}.size) then return Some(w_region{i});\n" for i in range(count))
regions = "".join(f"let w_region{i} : PMA_Region = config wally.region{i}\n" for i in range(count))
replace(name, search, regions + search[: search.index("  match regions")] + tests + "  None()\n}\n")
(out / name).write_text((out / name).read_text().replace("regions : list(PMA_Region)", "regions : bool"))
text = (out / "sys/mem.sail").read_text()
text, count = re.subn(r"if get_config_print_pma\(\)\n +then print_log\(.*\);\n", "();\n", text)
if count != 2:
    sys.exit("extract.py: unexpected text in pmaCheck")
(out / "sys/mem.sail").write_text(text)

# Address translation: one copy of the generic functions for Sv39, Sv48 and Sv57, and of the recursive walk for each level.
# The page tables are arbitrary: mmu.sail has the reads and writes of page-table entries, and records what would go into a TLB.
def cut(name: str, start: str, end: str = "\n}\n") -> str:
    """Remove a piece of text, which must occur once, and return it."""
    text = (out / name).read_text()
    if text.count(start) != 1:
        sys.exit(f"extract.py: {name} has {text.count(start)} times {start!r}")
    piece = between(text, start, end) + end
    (out / name).write_text(text.replace(piece, ""))
    return piece


def swap(text: str, *pairs: tuple[str, str]) -> str:
    """Replace each old text, which must occur once."""
    for old, new in pairs:
        if text.count(old) != 1:
            sys.exit(f"extract.py: {text.count(old)} times {old!r} in {text[:60]!r}")
        text = text.replace(old, new)
    return text


pte = "sys/vmem_pte.sail"
replace(pte, "val ext_bits_of_PTE : forall 'pte_size, 'pte_size in {32, 64}. bits('pte_size)", "val ext_bits_of_PTE : bits(64)")
replace(pte, "if 'pte_size == 64 then pte[63 .. 54] else default_sv32_ext_pte", "pte[63 .. 54]")
replace(pte, "val PPN_of_PTE : forall 'pte_size, 'pte_size in {32, 64}.\n  bits('pte_size) -> bits(if 'pte_size == 32 then 22 else 44)", "val PPN_of_PTE : bits(64) -> bits(44)")
replace(pte, "if 'pte_size == 32 then pte[31 .. 10] else pte[53 .. 10]", "pte[53 .. 10]")
text = (out / pte).read_text()
(out / pte).write_text(swap(text, ("function update_PTE_Bits forall 'pte_size, 'pte_size in {32, 64} . (", "function update_PTE_Bits (")).replace("bits('pte_size)", "bits(64)"))

name = "sys/vmem.sail"
text = (out / name).read_text()
text = re.sub(r"(?m)^ +ptw_(?:start|fail|step|success)_callback\(.*\);\n", "", text)
if "_callback" in text:
    sys.exit("extract.py: unexpected callback in vmem.sail")
(out / name).write_text(text)
for old in ("write_pte forall", "read_pte forall"):
    cut(name, "function " + old, "\n\n")
update = cut(name, "function update_and_write_pte forall 'pte_width, 'pte_width in {4, 8} . (", "\n  }\n")
update = swap(update, (" forall 'pte_width, 'pte_width in {4, 8} .", ""), ("write_pte(write_paddr, pteWidth, pte)", "w_write_pte(write_paddr, pte)"))
update = update.replace("'pte_width * 8", "64").replace("'pte_width", "8")
walk_type = cut(name, "val pt_walk : forall 'v, is_sv_or_svx4_mode('v) . (", "PTW_Result('v)\n")
walk = cut(name, "function pt_walk(")
cut(name, "termination_measure pt_walk", "\n")
cut(name, "function translate_TLB_hit forall")
miss = cut(name, "function translate_TLB_miss forall 'v, is_sv_or_svx4_mode('v) . (")
translate = cut(name, "function translate forall 'v, is_sv_or_svx4_mode('v) . (")
valid_type = cut(name, "val translate_validate_address : forall 'n 'v, is_sv_or_svx4_mode('v) & 'n >= 'v. ", "\n")
valid = cut(name, "function translate_validate_address(")
stage = cut(name, "function translate_stage forall 'n 'v, is_sv_or_svx4_mode('v) & 'n >= 'v. (")
generic = " forall 'v, is_sv_or_svx4_mode('v) ."
no_tlb = between(translate, "  match lookup_TLB(", "      generate_event(EV_TLB_MISS);\n")
copies = update
for width, levels in ((39, 3), (48, 4), (57, 5)):
    piece = ""
    for level in range(levels):
        body = swap(
            walk,
            ("function pt_walk(", f"function pt_walk_{width}_{level}("),
            ("\n  level,\n", "\n  _level,\n"),
            (") = {\n", f") = {{\n  let level : int({level}) = {level};\n"),
            ("read_pte(pte_addr, 2 ^ log_pte_size_bytes)", "w_read_pte(level, pte_addr)"),
            ("pt_walk(sv_width, vpn", f"pt_walk_{width}_{level - 1}(sv_width, vpn") if level else (between(walk, "pt_walk(sv_width, vpn", "\n"), "{ assert(false); Err(PTW_Invalid_PTE(), ext_ptw) }"),
        )
        piece += swap(walk_type, ("val pt_walk :" + generic, f"val pt_walk_{width}_{level} :")) + body
    piece += swap(miss, ("translate_TLB_miss" + generic, f"translate_TLB_miss_{width}"), ("= pt_walk(", f"= pt_walk_{width}_{levels - 1}(")).replace("add_to_TLB(sv_width, asid, vmid, vpn, ppn,", "w_fill(")
    piece += swap(translate, ("translate" + generic, f"translate_{width}"), (no_tlb, "  match () {\n    () => {\n"), ("translate_TLB_miss(", f"translate_TLB_miss_{width}("))
    piece += swap(valid_type, ("val translate_validate_address : forall 'n 'v, is_sv_or_svx4_mode('v) & 'n >= 'v. ", f"val translate_validate_address_{width} : "))
    piece += swap(valid, ("translate_validate_address(", f"translate_validate_address_{width}("))
    piece += swap(
        stage,
        ("translate_stage forall 'n 'v, is_sv_or_svx4_mode('v) & 'n >= 'v. (", f"translate_stage_{width}("),
        ("translate_validate_address(", f"translate_validate_address_{width}("),
        ("= translate(", f"= translate_{width}("),
    )
    copies += re.sub(r"'v\b", str(width), re.sub(r"'n\b", "64", piece))
choose = "  match sv_width {\n" + "".join(f"    {w} => translate_stage_{w}({w}, bits_of(vaddr), access, p, stage),\n" for w in (39, 48, 57)) + "    _ => { assert(false); Err(PTW_No_Access(), init_ext_ptw) },\n  }\n"
text = (out / name).read_text()
text = swap(text, ("  translate_stage(sv_width, bits_of(vaddr), access, p, stage)\n", choose), ("function translate_vs_stage(", copies + "\nfunction translate_vs_stage("))
guest = between(text, "  let mode = hgatp_mode();\n  if mode == HBare", "\n}\n")
text = swap(text, (guest, "  assert(false);                // there is no hypervisor extension\n  Err(PTW_No_Access(), init_ext_ptw)"))
text = swap(text, ("$option --const-prop-mutrec translate_g_stage\n", ""))
(out / name).write_text(text)
shutil.copy(here / "tables.sail", out / "sys/w_tables.sail")
replace("riscv.sail_project", "sys/vmem_tlb.sail", "sys/vmem_tlb.sail, sys/w_tables.sail")

# Events are for the simulator's performance counters
replace("core/events.sail", "function generate_event(event : Event) -> unit =\n  event_callback(event, cur_privilege)", "function generate_event(_ : Event) -> unit = ()")

# Regrouped matches.  A pattern is (constructor, arguments); a name with a small first letter or _ fits everything.
def split(text: str, mark: str) -> list[str]:
    """Split at the marks that are outside of brackets, strings and comments."""
    text = re.sub(r"(?m)^\s*//.*\n|//[^\n\"]*$", "", text)
    parts, depth, start, quoted = [], 0, 0, False
    for i, c in enumerate(text):
        quoted ^= c == '"'
        depth += 0 if quoted else (c in "([{") - (c in ")]}")
        if depth == 0 and not quoted and text.startswith(mark, i) and i >= start:
            parts.append(text[start:i])
            start = i + len(mark)
    return [p.strip() for p in [*parts, text[start:]] if p.strip()]


def pattern(text: str) -> tuple[str, list]:
    """Read one pattern."""
    name, bracket, rest = text.strip().partition("(")
    return name, [pattern(p) for p in split(rest[:-1], ",")] if bracket else []


def regroup(rows: list, columns: list[str], fresh: list[int]) -> tuple:
    """Return the decision tree for rows of (patterns, bindings, body), in order: (bindings, body) or (column, arms, default)."""
    patterns, bindings, body = rows[0]
    tested = [i for i, p in enumerate(patterns) if p[0][:1].isupper()]
    if not tested:
        return bindings + [(p[0], c) for p, c in zip(patterns, columns) if p[0] not in ("_", "")], body
    at = tested[0]
    bind = {i: [(r[0][at][0], columns[at])] if r[0][at][0] not in ("_", "") else [] for i, r in enumerate(rows)}
    arms = {}
    for constructor in dict.fromkeys(r[0][at][0] for r in rows if r[0][at][0][:1].isupper()):
        arity = max(len(r[0][at][1]) for r in rows if r[0][at][0] == constructor)
        news = [f"w{fresh[0] + i}" for i in range(arity)]
        fresh[0] += arity
        wild = [("_", [])] * arity
        chosen = []
        for i, (pats, binds, text) in enumerate(rows):
            name, args = pats[at]
            if name == constructor:
                chosen.append((pats[:at] + (args if len(args) == arity else wild) + pats[at + 1 :], binds, text))
            elif not name[:1].isupper():
                chosen.append((pats[:at] + wild + pats[at + 1 :], binds + bind[i], text))
        arms[constructor] = (news, regroup(chosen, columns[:at] + news + columns[at + 1 :], fresh))
    others = [(p[:at] + p[at + 1 :], b + bind[i], t) for i, (p, b, t) in enumerate(rows) if not p[at][0][:1].isupper()]
    return columns[at], arms, regroup(others, columns[:at] + columns[at + 1 :], fresh) if others else None


def render(tree: tuple) -> str:
    """Return the Sail text of a decision tree."""
    if len(tree) == 2:
        return "{ " + "".join(f"let {name} = {column}; " for name, column in tree[0]) + tree[1] + " }"
    column, arms, default = tree
    text = []
    for constructor, (news, inner) in arms.items():
        body = render(inner)
        names = ", ".join(n if re.search(rf"\b{n}\b", body) else "_" for n in news)
        text.append(f"{constructor if constructor in MEMBERS else f'{constructor}({names})'} => {body}")
    if default:
        text.append("_ => " + render(default))
    return f"match {column} {{\n" + ",\n".join(text) + "\n}"


# The types that these matches test, with the types of the arguments.  A type that is not listed has one value, "?", that fits only names.
TYPES = {
    "mem_payload": {"Data": [], "Vector": [], "PageTableEntry": [], "ShadowStack": []},
    "amoop": {"AMOSWAP": [], "?": []},
    "cacheop": {"CB_manage": ["cbop"], "CB_zero": [], "CB_prefetch": ["cbop"]},
    "PTW_Error": {"PTW_No_Access": [], "PTW_SSMP_Violation": [], "PTW_Ext_Error": ["error"], "?": []},
    "access": {
        "Load": ["mem_payload"],
        "Store": ["mem_payload"],
        "LoadReserved": ["bool", "bool", "mem_payload"],
        "LoadExecute": ["mem_payload"],
        "StoreConditional": ["bool", "bool", "mem_payload"],
        "Atomic": ["amoop", "bool", "bool", "mem_payload", "mem_payload"],
        "InstructionFetch": [],
        "CacheAccess": ["cacheop"],
    },
}
MEMBERS = ("Data", "Vector", "PageTableEntry", "ShadowStack", "AMOSWAP")


def values(kind: str) -> list:
    """Return every value of a type as (constructor, arguments)."""
    return [(c, list(args)) for c, kinds in TYPES.get(kind, {"?": []}).items() for args in itertools.product(*map(values, kinds))]


def fits(pat: tuple, value: tuple, found: dict) -> bool:
    """Whether a pattern fits a value; found gets what its names stand for."""
    name, args = pat
    if not name[:1].isupper():
        found[name] = value
        return True
    return name == value[0] and (args in ([], [("_", [])], [("", [])]) or (len(args) == len(value[1]) and all([fits(p, v, found) for p, v in zip(args, value[1])])))


def agree(rows: list, tree: tuple, columns: list[str]) -> None:
    """Stop unless the tree chooses, for every value, the first row that fits, with the same meaning of its names."""
    count = 0
    for value in itertools.product(*(values({"access": "access", "err": "PTW_Error"}[c]) for c in columns)):
        expected = None
        for patterns, _, body in rows:
            found = {}
            if all([fits(p, v, found) for p, v in zip(patterns, value)]):
                expected = {n: v for n, v in found.items() if n not in ("_", "")}, body
                break
        at, known = tree, dict(zip(columns, value))
        while len(at) == 3:
            constructor, args = known[at[0]]
            if constructor in at[1]:
                news, at = at[1][constructor]
                known.update(zip(news, args))
            else:
                at = at[2]
            if at is None:
                break
        actual = None if at is None else ({n: known[c] for n, c in at[0]}, at[1])
        if actual != expected or expected is None:
            sys.exit(f"extract.py: regrouping changes {value}: {expected} {actual}")
        count += 1
    print(f"extract.py: a regrouped match agrees for {count} values")


def simplify(text: str, lead: str, columns: list[str]) -> str:
    """Regroup the match that follows lead."""
    head = lead + ("match access {" if len(columns) == 1 else f"match ({', '.join(columns)}) {{")
    if text.count(head) != 1:
        sys.exit(f"extract.py: {text.count(head)} times {head!r}")
    start = text.index(head)
    end = start + len(head)
    depth = 1
    while depth:
        depth += (text[end] == "{") - (text[end] == "}")
        end += 1
    rows = []
    for arm in split(text[start + len(head) : end - 1], ","):
        left, _, body = arm.partition("=>")
        left = left.strip()
        rows.append(([pattern(p) for p in split(left[1:-1], ",")] if len(columns) > 1 else [pattern(left)], [], body.strip()))
    tree = regroup(rows, columns, [1])
    agree(rows, tree, columns)
    return text[:start] + lead + render(tree) + text[end:]


def change(path: str, name: str, end: str, edit: Callable[[str], str]) -> None:
    """Replace a function by its changed form."""
    text = (out / path).read_text()
    start = f"function {name} forall" if f"function {name} forall" in text else f"function {name}("
    old = between(text, start, end) + end
    (out / path).write_text(swap(text, (old, edit(old))))


def terms(text: str) -> str:
    """Make each term of pte_is_invalid a function."""
    args = "(pte_flags : PTE_Flags, pte_ext : PTE_Ext, stage : TranslationStage) -> bool"
    head, _, body = text.partition(" =\n")
    *outer, last = split(body, " | ")
    gate, _, rest = last.partition(" & (")
    inner = split(rest.rstrip().removesuffix(")"), " | ")
    if (head, gate, len(outer), len(inner)) != ("function pte_is_invalid" + args, "pte_reserved_bits_must_be_zero", 4, 5):
        sys.exit("extract.py: unexpected text in pte_is_invalid")
    squeeze = "".join(re.sub(r"(?m)^\s*//.*$", "", body).split())
    if "|".join("".join(t.split()) for t in [*outer, f"{gate} & ({' | '.join(inner)})"]) != squeeze:
        sys.exit("extract.py: the terms of pte_is_invalid do not add up")
    functions = "function w_or(a : bool, b : bool) -> bool = a | b\nfunction w_and(a : bool, b : bool) -> bool = a & b\n"
    calls = []
    for i, term in enumerate(outer + inner):
        functions += f"function w_invalid{i}{args} = {term}\n"
        calls.append(f"w_invalid{i}(pte_flags, pte_ext, stage)")
    nested = calls[-1]
    for call in reversed(calls[4:-1]):
        nested = f"w_or({call}, {nested})"
    nested = f"w_and({gate}, {nested})"
    for call in reversed(calls[:4]):
        nested = f"w_or({call}, {nested})"
    return functions + head + " =\n  " + nested + "\n"


change("core/mem_type_utils.sail", "accessFaultFromAccessType", "\n  }\n", lambda t: simplify(t, "", ["access"]))
change("core/mem_type_utils.sail", "alignmentFaultFromAccessType", "\n  }\n", lambda t: simplify(t, "", ["access"]))
change("sys/vmem_ptw.sail", "translationException", "\n  }\n}\n", lambda t: simplify(t, "", ["access", "err"]))
change(pte, "check_PTE_permission", "\n}\n", lambda t: simplify(simplify(t, "let shadow_stack_ok : bool = ", ["access"]), "let access_ok : bool = ", ["access"]))
change("sys/mem.sail", "pmaCheck", "\n}\n", lambda t: simplify(t, "let canAccess : bool = ", ["access"]))
change("sys/pma.sail", "pma_misaligned_exception", "\n}\n", lambda t: simplify(t, "", ["access"]))
change(pte, "pte_is_invalid", "\n  )\n", terms)

# The extensions that this configuration enables
for path in out.rglob("*.sail"):
    text = path.read_text()
    new = re.sub(r"(?m)^function clause currentlyEnabled\(Ext_\w+\) *=(?:[^\n]*\n)(?:[ \t]+[^\n]*\n)*", "", text)
    if "function clause currentlyEnabled" in new:
        sys.exit(f"extract.py: unexpected text in {path}")
    path.write_text(new)
replace("core/extensions.sail", "scattered function currentlyEnabled\n", "")
replace("core/extensions.sail", "termination_measure currentlyEnabled(ext) = currentlyEnabled_measure(ext)\n", "")

project = (out / "riscv.sail_project").read_text()
modules = "prelude, core, exceptions, pmp, sys, A_types, Zicbop_types, Zicbom_types"
project = project[: project.index("\npostlude {")] + f"""
wally {{
  after extensions
  requires {modules}
  files wally/table.sail, wally/mmu.sail
}}
"""
project = project.replace(between(project, "extensions/I/base_insts.sail,", "    }"), "extensions/I/base_insts.sail\n")
(out / "riscv.sail_project").write_text(project)
(out / "wally").mkdir()
for name in ("table.sail", "mmu.sail"):
    shutil.copy(here / name, out / "wally" / name)

# Sail type checks every module of the project, also those that are not needed.  Drop their files.
listed = subprocess.run(["sail", "--project", "riscv.sail_project", "wally", "--list-files"], cwd=out, capture_output=True, text=True, check=True)
needed = set(listed.stdout.split())


def trim(match: re.Match[str]) -> str:
    """Keep the needed files of one files clause."""
    names = [n for n in re.findall(r"[\w/]+\.sail", match.group(0)) if n in needed]
    return "files " + ", ".join(names) + "\n" if names else ""


project = re.sub(r"\bfiles\s+[\w/]+\.sail(?:\s*,\s*(?://[^\n]*\n\s*)*[\w/]+\.sail)*\s*,?(?:[ \t]*//[^\n]*)?", trim, project)
(out / "riscv.sail_project").write_text(project)
print(f"extract.py: {len(needed)} files needed")
