#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
"""Build a Sail project from the official model that exports the privileged step, the jumps, fences and hints, or accesses to memory.

Usage: extract.py <sail-riscv model directory> <output directory> step|chain|jump|fp|access|fpaccess|atomic|cbo|prefetch|fetch <configuration>

chain is like step, but does not divide the CSR functions.  The 64-bit counterpart of ../../rv32imc/sail/extract.py.  All files are the official ones, in the official module structure, except:
  - modules with only instructions of other extensions are left out.  decode.py proves that this configuration decodes none of
    their encodings, and which words the instructions left out here have
  - the instruction files keep the instructions of the named part: for the step, the SYSTEM instructions, C.EBREAK and the
    cache-block operations; for the jumps JAL, JALR, the branches, FENCE, FENCE.I, PAUSE and NTL; for access the loads
    and stores, for atomic LR, SC and the AMOs, for cbo the cache-block operations, for prefetch the prefetches, and for fetch none
  - for accesses to memory (the last five parts), memory.sail has the bytes, the PMP answers and the reservation; translation is off,
    which an assertion checks; the search of the list of memory regions is unrolled; the loops over the pieces of a misaligned access
    become eight copies, of which only the first may reach the CLINT, which an assertion checks; and matches on the kind of access
    keep the kinds that occur, while the others fail an assertion
  - for the step, postlude/fetch.sail and transformed_inst.sail are replaced by step.sail, and a cache-block operation ends as an
    input says after the official test of menvcfg and senvcfg.  cbo_equiv.sv compares that end with the official text.
  - the clauses of the three CSR functions are divided into chains of smaller functions
  - reads and writes of CSRs that this configuration does not have fail an assertion
  - so do functions with loops that only other extensions use.  The proof must show that none of these is reached
  - the loops over the eight fields of a pmpcfg register become copies of their body
  - for floating point, the parts fp (all but loads and stores) and fpaccess (loads and stores): the arithmetic functions of SoftFloat, which the
    model calls and does not define, become one function that records its name and its arguments, and returns what the inputs w_sf_* say
  - flush_TLB only records that it was called.  Sail's TLB is empty while translation is off, and ../mmu compares it otherwise
  - the decoder tries copies of its single clauses in order (../../rv32imc/sail/clauses.py)
  - the reservation, which the model keeps outside, is an input; the event callback does nothing
  - currentlyEnabled is replaced by table.sail, which enabled.sh proves equal to it
  - parts of large functions are moved to functions of their own, without changing the text
  - instruction_to_str, used only to print a log, returns an empty string
Every change stops with an error if the official text is not what it expects.
"""

import json
import pathlib
import re
import shutil
import subprocess
import sys

from model import between, copy_model, here, out, replace, single_clauses, use_table

chain = sys.argv[3] == "chain"
part = "step" if chain else sys.argv[3]
memory = part in ("access", "fpaccess", "atomic", "cbo", "prefetch", "fetch")
copy_model()


def keep(name: str, instructions: str) -> None:
    """Drop the definitions of the other instructions from a file.  Everything else stays."""
    names = instructions.split()
    text = (out / name).read_text()
    head = r"(?:union clause instruction = |mapping clause (?:encdec|encdec_compressed|assembly) *=\s*|function clause execute *\(?\s*)(\w+)"
    starts = r"(?m)^(?=(?:private )?(?:mapping|function|scattered|union|val|enum|struct|type|let|register|overload|bitfield|termination_measure)\b|\$\[|/\*|//)"
    result = ""
    found = []
    for chunk in re.split(starts, text):
        one = re.match(head, chunk)
        if one is None or one.group(1) in names:
            result += chunk
        if chunk.startswith("union clause instruction") and one and one.group(1) in names:
            found.append(one.group(1))
    if sorted(found) != sorted(names):
        sys.exit(f"extract.py: {name} has not every instruction of {names}")
    (out / name).write_text(result.replace("$[split op]\n", ""))  # only tells the code generator to copy the clause for each operation


def unreachable(name: str, function: str, start: str, result: str) -> None:
    """Replace a function's text, from start to its end, by a failing assertion: the proof must show it is not reached."""
    body = between((out / name).read_text(), f"function {function}", "\n}\n")
    replace(name, body, body[: body.index(start)] + f"assert(false);\n  {result}")


def unroll(name: str, head: str, values: range, end: str) -> None:
    """Replace the loop with this head by copies of its body."""
    text = (out / name).read_text()
    if text.count(head) != 1:
        sys.exit(f"extract.py: {name} does not contain exactly one {head!r}")
    index = re.search(r"foreach \((\w+)", head).group(1)
    body, _, rest = text[text.index(head) + len(head) :].partition(end)
    copies = "".join("{" + re.sub(rf"\b{index}\b", str(i), body).rstrip().rstrip(";") + "\n};\n" for i in values)
    (out / name).write_text(text[: text.index(head)] + (copies or "()\n") + rest)


BASE = "extensions/I/base_insts.sail"
if part == "step":
    keep(BASE, "ECALL MRET SRET EBREAK WFI SFENCE_VMA")
    keep("extensions/C/zca_insts.sail", "C_EBREAK")
    keep("extensions/Svinval/svinval_insts.sail", "SINVAL_VMA SFENCE_W_INVAL SFENCE_INVAL_IR")
    replace("riscv.sail_project", "requires core, sys, I, H_insts", "requires core, sys, I")
    # A cache-block operation: the official test whether it is allowed, and then the end that the inputs say
    name = "extensions/Zicbom/zicbom_insts.sail"
    body = between((out / name).read_text(), "  let rs1_val = X(rs1);", "\n}\n")
    replace(name, body, "  w_discard = cbop == CBO_INVAL;\n  w_cbo_end()")
    name = "extensions/Zicboz/zicboz_insts.sail"
    body = between((out / name).read_text(), "  let rs1_val = X(rs1);", "\n}\n")
    replace(name, body, "  w_cbo_end()")
else:
    keep(BASE, "UTYPE" if part in ("fp", "fpaccess") else "LOAD STORE" if memory else "JAL JALR BTYPE FENCE_TSO FENCE")
    name = "extensions/Zicsr/zicsr_insts.sail"
    text = (out / name).read_text()
    (out / name).write_text(text[: text.index("union clause instruction = CSRReg")])
if part in ("fp", "fpaccess"):
    FD = "extensions/FD/"
    text = (out / FD / "fext_insts.sail").read_text()
    names = re.findall(r"(?m)^union clause instruction = (\w+)", text)
    if names[:2] != ["LOAD_FP", "STORE_FP"]:
        sys.exit("extract.py: unexpected instructions in fext_insts.sail")
    keep(FD + "fext_insts.sail", " ".join(names[2:] if part == "fp" else names[:2]))
    for name in ("zcf_insts.sail", "zcd_insts.sail") + (("dext_insts.sail", "zfh_insts.sail", "zfa_insts.sail") if part == "fpaccess" else ()):
        keep(FD + name, "")
    # As in decode.py: the function looks at the register numbers only for RV32 with Zdinx, and returns true otherwise
    body = between((out / FD / "dext_insts.sail").read_text(), "function validDoubleRegs(n, regs) = {\n  if currentlyEnabled(Ext_Zdinx) & xlen == 32 then {", "\n}\n") + "\n}\n"
    replace(FD + "dext_insts.sail", body, "function w_double_regs() -> bool = not(currentlyEnabled(Ext_Zdinx) & xlen == 32)\n")
    for name in ("dext_insts.sail", "zfh_insts.sail"):
        text = (out / FD / name).read_text()
        (out / FD / name).write_text(re.sub(r"validDoubleRegs\(\[[\w, ]+\]\)", "w_double_regs()", text))
    # The arithmetic
    name = "core/softfloat_interface.sail"
    count = 0

    def arithmetic(match: re.Match[str]) -> str:
        """Make a definition from the declaration of one SoftFloat function."""
        global count
        count += 1
        kinds = [k.strip() for k in match.group(2).split(",")]
        names = [f"a{i}" for i in range(len(kinds))]
        words = [f"zero_extend(64, bool_bit({n}))" if k == "bool" else f"zero_extend(64, {n})" for n, k in zip(names, kinds)]
        words += ["zeros()"] * (4 - len(words))
        width = {"H": 16, "BF16": 16, "S": 32, "W": 32, "WU": 32, "D": 64, "L": 64, "LU": 64}
        result = "w_sf_result[0] == bitone" if match.group(3) == "bool" else f"w_sf_result[{width[match.group(3)[5:]] - 1} .. 0]"
        return f"function {match.group(1)}({', '.join(f'{n} : {k}' for n, k in zip(names, kinds))}) -> (bits_fflags, {match.group(3)}) = {{\n  w_sf_call({count}, {', '.join(words)});\n  (w_sf_flags, {result})\n}}\n"

    text = re.sub(r"(?m)^val (riscv_\w+) *= *pure *\{[^}]*\} *: *\(([^)]*)\) *-> *\(bits_fflags, (\w+)\)\n", arithmetic, (out / name).read_text())
    if count < 60 or re.search(r"(?m)^val riscv_", text):
        sys.exit("extract.py: unexpected declarations in softfloat_interface.sail")
    first = text.index("function riscv_")
    text = text[:first] + """register w_sf_called : bool
register w_sf_name : bits(8)
register w_sf_args : bits(256)
register w_sf_flags : bits(5)
register w_sf_result : bits(64)
function w_sf_call(name : range(0, 255), a : bits(64), b : bits(64), c : bits(64), d : bits(64)) -> unit = {
  assert(not(w_sf_called));                  // no instruction calls two
  w_sf_called = true;
  w_sf_name = get_slice_int(8, name, 0);
  w_sf_args = a @ b @ c @ d;
}

""" + text[first:]
    (out / name).write_text(text)
    print(f"extract.py: {count} functions of SoftFloat")
shutil.copy(here / "inputs.sail", out / "sys/w_inputs.sail")
replace("riscv.sail_project", "sys/vmem_utils.sail,", "sys/vmem_utils.sail,\n    sys/w_inputs.sail,")

replace("postlude/insts_end.sail", between((out / "postlude/insts_end.sail").read_text(), "  if assembly_forwards_matches", "\n"), '  ""')

# The Sail backend cannot generate loops.  These belong to extensions that this configuration does not have.
SDTRIG = "extensions/Sdtrig/sdtrig_control.sail"
for function in ("match_icount_triggers", "match_itrigger_triggers", "match_etrigger_triggers", "clear_mcontrol6_matches"):
    unreachable(SDTRIG, function, "foreach", "()")
unreachable(SDTRIG, "match_memory_triggers", "assert(num_triggers", "None()")
unreachable(SDTRIG, "fire_pending_before_triggers", "assert(num_triggers", "()")
unreachable(SDTRIG, "find_highest_priority_pending_trigger", "assert(num_triggers", "None()")
unreachable(SDTRIG, "update_triggers", "match written_trigger_index", "()")
unreachable("extensions/Sdtrig/sdtrig_utils.sail", "allow_chain_at", "var prev_chain_length", "false")
unreachable("extensions/Sscofpmf/sscofpmf.sail", "get_scountovf", "var overflow", "zeros()")
for function in ("get_mstateen", "get_sstateen", "get_hstateen"):
    name = "extensions/Stateen/stateen_regs.sail"
    text = (out / name).read_text()
    body = between(text[text.index(f"function {function}(") :], "else match idx {", "\n\n")
    replace(name, body, "else { assert(false); ones() }\n" + ("  )" if function == "get_sstateen" else "}"))
replace(
    "sys/platform.sail",
    'val plat_term_write = impure {cpp: "plat_term_write", lem: "plat_term_write"} : bits(8) -> unit\n',
    "// The host interface is off, so the proof must show that this is not reached\nfunction plat_term_write(_ : bits(8)) -> unit = assert(false)\n",
)
replace("core/events.sail", '= impure {cpp: "event_callback", c: "event_callback"} ', "")
text = (out / "sys/sys_reservation.sail").read_text()
text = re.sub(r"(?m)^val (load|match|cancel|valid)_reservation = .*\n", "", text)
(out / "sys/sys_reservation.sail").write_text(
    text
    + """
// Kept outside the model: whether there is a reservation
register w_reserved : bool
function cancel_reservation() -> unit = w_reserved = false
function valid_reservation() -> bool = w_reserved
// Only for atomic instructions, so the proof must show that these are not reached
function load_reservation(_ : physaddrbits, _ : int) -> unit = assert(false)
function match_reservation(_ : physaddrbits) -> bool = { assert(false); false }
"""
)
if memory:
    replace("sys/sys_reservation.sail", """function cancel_reservation() -> unit = w_reserved = false
function valid_reservation() -> bool = w_reserved
// Only for atomic instructions, so the proof must show that these are not reached
function load_reservation(_ : physaddrbits, _ : int) -> unit = assert(false)
function match_reservation(_ : physaddrbits) -> bool = { assert(false); false }
""", """function cancel_reservation() -> unit = w_res_valid = false
function valid_reservation() -> bool = w_res_valid
function load_reservation(addr : physaddrbits, width : int) -> unit = {
  w_res_valid = true;
  w_res = addr & ~(zero_extend(0x7));
  assert(width > 0 & ((addr + width - 1) & ~(zero_extend(0x7))) == (addr & ~(zero_extend(0x7))));
}
function match_reservation(addr : physaddrbits) -> bool = w_res_valid & w_res == (addr & ~(zero_extend(0x7)))
""")
# PMP registers: 64-bit configuration registers of 8 entries each
unroll("pmp/pmp_regs.sail", "    foreach (i from 0 to 3) {", range(0), "\n    }\n")
unroll("pmp/pmp_regs.sail", "    foreach (i from 0 to 7) {", range(8), "\n    }\n")
# The TLB
body = between((out / "sys/vmem_tlb.sail").read_text(), "function flush_TLB(", "\n}\n")
replace("sys/vmem_tlb.sail", body, "register w_flush : bool\n" + body[: body.index("  tlb_flush_begin_callback")] + "  w_flush = true;")

if memory:
    # xlen is the number 64, so that Sail can check the widths
    if json.loads(pathlib.Path(sys.argv[4]).read_text())["base"]["xlen"] != 64:
        sys.exit("extract.py: xlen is not 64")
    replace("core/xlen.sail", "type xlen : Int = config base.xlen", "type xlen : Int = 64")
    # translateAddr keeps the call of the first stage; the rest is for extensions that this hart does not have.
    # The walk itself is an input, w_vline1 and so on in memory.sail.  ../mmu proves what it returns.
    name = "sys/vmem.sail"
    body = between((out / name).read_text(), "function translate_stage", "\n}\n")
    replace(name, body, body[: body.index("match translate_validate")] + """assert(stage == S_Stage & 'n == 64);
  let first = addr[63 .. 6] == w_vline1;
CHECKS""".replace("CHECKS", "" if part == "prefetch" else "  assert(priv == w_priv & (first | addr[63 .. 6] == w_vline2));\n")
        + """  let fault = if first then w_fault1 else w_fault2;
  let line = if first then w_line1 else w_line2;
  if fault[1] == bitone then Err(PTW_Invalid_PTE(), init_ext_ptw)
  else if fault[0] == bitone then Err(PTW_No_Access(), init_ext_ptw)
  else Ok(zero_extend(line @ addr[5 .. 0]), PBMT_PMA, init_ext_ptw)      // the type of the page is PMA; menvcfg.PBMTE is free""")
    body = between((out / name).read_text(), "function translateAddr(", "\n}\n")
    replace(
        name,
        body[body.index('  // "If satp.MODE') :],
        """  assert(not(is_virtual_access) & not(is_shadow_stack_access(access)) & not(is_svukte_qualified(access, p, mode)));
  match translate_vs_stage(gva, access, p) {
    Ok(gpa, pbmt, ext_ptw) => Ok(Physaddr(gpa), pbmt, ext_ptw),
    Err(ptw_error, ext_ptw) => Err(build_exception_context(gva, zeros(), access, ptw_error, S_Stage), ext_ptw),
  }""",
    )
    body = between((out / name).read_text(), "function build_exception_context", "\n}\n")
    single = between(body, "    S_Stage => {\n", "    },\n    VS_Stage")
    replace(name, body, body[: body.index("match stage")] + "assert(stage == S_Stage);\n" + single[single.index("{\n") + 2 :])
    # An access that is divided at a page takes the body of the loop twice.  The export has one of the two, that of i = w_second, and hands
    # the data on in w_part.  access_equiv.sv joins two calls; two copies in one export would be too large.
    name = "sys/vmem_utils.sail"
    text = (out / name).read_text()
    for old, new, count in (
        ("  foreach (i from 0 to 1) {\n", "  {\n    let i : range(0, 1) = if w_second then 1 else 0;\n", 2),
        ("  var data = zeros(8 * width);\n", "  var data : bits(8 * 'width) = if w_second then truncate(w_part, 8 * width) else zeros(8 * width);\n", 1),
        ("  // The spec leaves UNSPECIFIED whether a memory access trigger\n", "  w_part = sail_zero_extend(data, 64);\n  w_more = do_split_access & not(w_second);\n\n  // The spec leaves UNSPECIFIED whether a memory access trigger\n", 1),
        ("  Ok(write_success)\n", "  w_more = do_split_access & not(w_second);\n  Ok(write_success)\n", 1),
    ):
        if text.count(old) != count:
            sys.exit(f"extract.py: unexpected text in vmem_utils.sail: {old!r}")
        text = text.replace(old, new)
    (out / name).write_text(text)

    # The PMP
    name = "pmp/pmp_control.sail"
    body = between((out / name).read_text(), "function pmpCheck forall", "\n}\n")
    anything = "if w_any then Some(accessFaultFromAccessType(access)) else None()"
    replace(
        name,
        body,
        body[: body.index("  if sys_pmp_count == 0")]
        + ("  " + anything if part == "prefetch" else """  assert(priv == w_priv);
  let Physaddr(first) = addr;
  let last = first + width - 1;
  let line = first[55 .. 6];
  if last[55 .. 6] != line then return ANYTHING;
  assert(line == w_line1 | line == w_line2);
  let perm = if line == w_line1 then w_perm1 else w_perm2;
  if pmpCheckRWX(Mk_Pmpcfg_ent(0b00000 @ perm), access) then None() else Some(accessFaultFromAccessType(access))""".replace("ANYTHING", anything)),
    )

    # The list of memory regions becomes constants, and the recursive search of the list becomes a chain of tests
    count = len(json.loads(pathlib.Path(sys.argv[4]).read_text())["wally"])
    name = "sys/pma.sail"
    replace(name, "register pma_regions : list(PMA_Region) = config memory.regions", "register pma_regions : bool = false")
    text = (out / name).read_text()
    search = between(text, "function matching_pma_region_bits_range", "\n}\n") + "\n}\n"
    tests = "".join(f"  if range_subset(base, size, w_region{i}.base, w_region{i}.size) then return Some(w_region{i});\n" for i in range(count))
    regions = "".join(f"let w_region{i} : PMA_Region = config wally.region{i}\n" for i in range(count))
    replace(name, search, regions + search[: search.index("  match regions")] + tests + "  None()\n}\n")
    (out / name).write_text((out / name).read_text().replace("regions : list(PMA_Region)", "regions : bool"))

    # The bytes.  The arguments of the functions do not change.
    name = "core/phys_mem_interface.sail"
    for function, body in (("write_ram(", f"{'w_clear' if part == 'cbo' else 'w_write_ram'}(Physaddr(addr), width, data)"), ("write_ram_ea(", "()"), ("read_ram(", "(w_read_ram(Physaddr(addr), width), default_meta)")):
        text = between((out / name).read_text(), f"function {function}", "\n}\n") + "\n}\n"
        replace(name, text, text[: text.index("{\n")] + body + "\n")

    # A misaligned access has at most eight pieces, in increasing order
    name = "sys/mem.sail"
    text = (out / name).read_text()
    text, count = re.subn(r"  var i : range\(0, 'N - 1\) = first;\n  var finished : bool = false;\n", "  assert(N <= 8 & first == 0 & last == N - 1 & step == 1);\n", text)
    ends = re.findall(r"\n+    if offset == last then \{\n      finished = true\n    \} else \{\n      i = offset \+ step\n    \}\n+  \} until finished;", text)
    if count != 3 or len(ends) != 3:
        sys.exit("extract.py: unexpected loops in mem.sail")
    for end in ends:
        loop = between(text, "  repeat {\n    let offset = i;\n", end)
        piece = loop[loop.index("i;\n") + 3 :].rstrip().rstrip(";")
        copies = ""
        for i in range(8):
            one = piece
            if i > 0:                                     # memory only
                one, found = re.subn(
                    r"(let split_data =\s*)?if   within_mmio_(\w+)\(paddr, split_width\)\n +then match .*?\n +\} else (?=\{)",
                    lambda m: f"assert(not(within_mmio_{m.group(2)}(paddr, split_width)));\n    {m.group(1) or ''}",
                    one,
                    flags=re.DOTALL,
                )
                if found != 1 and "write_ram_ea" not in one:
                    sys.exit("extract.py: unexpected text in a loop of mem.sail")
            copies += f"  if {i} < N then {{\n    let offset : int({i}) = {i};\n{one}\n  }};\n"
        text = text.replace(loop + end, copies)
    text = re.sub(r"(?m)^termination_measure.*\n", "", text)
    text, count = re.subn(r"if get_config_print_pma\(\)\n +then print_log\(.*\);\n", "();\n", text)
    if count != 2 or "repeat" in re.sub("//.*", "", text):
        sys.exit("extract.py: unexpected text in mem.sail")
    # Large functions take the exporter very long.  Move one match to a function of its own.
    match = between(text, "  let canAccess : bool = match access {", "\n  };\n") + "\n  };\n"
    head = text[: text.index(match)].rindex("private function pmaCheck")
    function = "private function w_can_access forall 'n, 0 < 'n <= max_mem_access . (access : MemoryAccessType(mem_payload), attributes : PMA, res_or_con : bool, width : int('n)) -> bool =\n"
    text = text.replace(match, "  let canAccess : bool = w_can_access(access, attributes, res_or_con, width);\n")
    (out / name).write_text(text[:head] + function + match.replace("  let canAccess : bool = ", "  ").replace("\n  };\n", "\n  }\n\n") + text[head:])

    # The kinds of access that occur
    kinds = {
        "access": [r"Load\(Data\)", r"Store\(Data\)"],
        "fpaccess": [r"Load\(Data\)", r"Store\(Data\)"],
        "atomic": [r"LoadReserved\(_, _, Data\)", r"StoreConditional\(_, _, Data\)", r"Atomic\(\w+, _, _, Data, Data\)", r"Atomic\(_\)"],
        "cbo": [r"CacheAccess\(CB_manage\(_\)\)", r"CacheAccess\(CB_zero\(\)\)", r"CacheAccess\(_\)"],
        "prefetch": [r"CacheAccess\(CB_prefetch\(p\)\)", r"CacheAccess\(_\)"],
        "fetch": [r"InstructionFetch\(\)"],
    }[part]
    # The exception for a failed translation: from the official clauses, for a denied access of the walk and for any other failure
    name = "sys/vmem_ptw.sail"
    body = between((out / name).read_text(), "function translationException", "\n}\n")
    arms = {}
    for kind, error, result in re.findall(r"(?m)^    \((\w+\(.*\)), (PTW_No_Access\(\)|_)\) +=> (E_\w+\(\)),", body):
        if any(re.fullmatch(k, kind) for k in kinds):
            arms.setdefault(kind, {})[error] = result
    if part == "prefetch":                                # which exception does not matter: the proof shows that the instruction never traps
        arms = {"CacheAccess(_)": {"PTW_No_Access()": "E_Load_Access_Fault()", "_": "E_Load_Page_Fault()"}}
    if not arms or any(len(a) != 2 for a in arms.values()) or (part == "cbo" and len(arms) != 2):
        sys.exit(f"extract.py: translationException: {arms}")
    lines = [f"{k} => if w_denied then {a['PTW_No_Access()']} else {a['_']},\n" for k, a in arms.items()]
    if part == "cbo":                                     # nested, because the exporter gets a wrong condition for _ after two nested patterns
        lines = ["CacheAccess(w_kind) => match w_kind {\n"] + [re.sub(r"^CacheAccess\((.*?\))\) =>", r"  \1 =>", x) for x in lines]
        lines += ["  _ => { assert(false); E_SAMO_Page_Fault() },\n", "},\n"]
    replace(
        name,
        body,
        body[: body.index("  match (access, err)")]
        + "  let w_denied : bool = match err { PTW_No_Access() => true, PTW_Invalid_PTE() => false, _ => { assert(false); false } };\n  match access {\n"
        + "".join("    " + x for x in lines)
        + "    _ => { assert(false); E_SAMO_Page_Fault() },\n"
        + "  }",
    )
    print(f"extract.py: translationException: {' '.join(arms)}")
    TYPE_UTILS = "core/mem_type_utils.sail"
    for name, function, other in (
        ("sys/mem.sail", "w_can_access", "false"),
        ("sys/pma.sail", "pma_misaligned_exception", "None()"),
        ("sys/pma.sail", "is_mag_applicable_access", "false"),
        ("core/vmem_types.sail", "is_shadow_stack_access", "false"),
        (TYPE_UTILS, "accessFaultFromAccessType", "E_Fetch_Access_Fault()"),
        (TYPE_UTILS, "alignmentFaultFromAccessType", "E_Fetch_Addr_Align()"),
        ("pmp/pmp_control.sail", "pmpCheckRWX", "false"),
    ):
        text = (out / name).read_text()
        match = re.search(rf"function {function}\b(?:(?!\n  match access \{{).)*(\n  match access \{{\n.*?\n  \}})", text, re.DOTALL).group(1)
        arms = [a for a in re.findall(r"(?m)^    [A-Z]\w+\((?:.*\{\n(?:      .*\n)*    \},\n|.*\n)", match) if re.match(rf"    (?:{'|'.join(kinds)}) +=>(?! internal_error)", a)]
        if not arms and function != "pma_misaligned_exception":
            sys.exit(f"extract.py: unexpected text in {function}")
        print(f"extract.py: {function}: {' '.join(a.split('=>')[0].strip() for a in arms)}")
        last = f"    _ => {{ assert(false); {other} }},\n"
        inner = [re.sub(r"^    CacheAccess\((CB_\w+\(.*?\))\)", r"    \1", a) for a in arms]
        if len(arms) > 1 and all(a.startswith("    CB_") for a in inner):
            # One match inside the other: Sail 0.20.3 writes a wrong condition for the last case after two such patterns
            arms = ["    CacheAccess(c) => match c {\n" + "".join("  " + a for a in inner) + "  " + last + "    },\n"]
        replace(name, match, "\n  match access {\n" + "".join(arms) + last + "  }")

if part == "step":
    # The two cases of run_hart_active, a compressed and an uncompressed instruction, and the end of try_step become functions
    name = "postlude/step.sail"
    text = (out / name).read_text()
    head = text.index("private function run_hart_active")
    rvc = between(text, "    F_RVC(h) => {\n", "\n    },\n") + "\n    },\n"
    base = between(text, "    F_Base(w) => {\n", "\n    }\n") + "\n    }\n"
    functions = ""
    for arm, function, argument in ((rvc, "w_run_rvc", "h : half"), (base, "w_run_base", "w : word")):
        functions += f"private function {function}(step_no : nat, {argument}, fetch_privilege : Privilege, fetch_trigger_reentrance : bool) -> Step = {{"
        functions += arm[arm.index("{\n") + 1 : arm.rindex("}")] + "}\n\n"
        text = text.replace(arm, f"{arm[: arm.index('{')]}{function}(step_no, {argument[0]}, fetch_privilege, fetch_trigger_reentrance),\n")
    # Both cases execute the instruction the same way
    execute = between(functions, "match execute(fetched_instruction) {", "\n        };\n") + "\n        }"
    if functions.count(execute) != 2:
        sys.exit("extract.py: unexpected text in run_hart_active")
    functions = functions.replace(execute, "w_execute(fetched_instruction)")
    functions = "private function w_execute(fetched_instruction : instruction) -> (option(instruction), ExecutionResult) =\n        " + execute + "\n\n" + functions
    text = text[:head] + functions + text[head:]
    finish = between(text, "  match step_val {\n    Step_Pending_Trigger(pti)", "\n  };\n") + "\n  };\n"
    text = text.replace(finish, "  w_finish(step_val);\n")
    head = text.index("function try_step(")
    (out / name).write_text(text[:head] + "private function w_finish(step_val : Step) -> unit = {\n" + finish.replace("\n  };\n", "\n  }\n}\n\n") + text[head:])

# The project: the official one up to its postlude, and then only what this part needs
modules = """prelude, core, exceptions, pmp, sys, I_insts, Zca, Zicsr_insts, Zicntr, Zihpm, FD_core, V_core, Zkr, Sstc, Zicfiss_regs,
    Csrind_regs, Smcdeleg, Sscofpmf, Sdtrig, Ssqosid, Smcntrpmf, Stateen, PM_utils, Zicfilp_regs, Zicfilp_insts"""
if part == "step":
    files = """wally/data.sail, postlude/insts_end.sail, postlude/csr_end.sail, postlude/step_common.sail, postlude/step_ext.sail, postlude/decode_ext.sail,
    wally/step.sail, postlude/step.sail, wally/top.sail"""
    modules += ", Svinval, Zicbom_insts, Zicboz"
elif memory:
    files = "postlude/insts_end.sail, wally/access.sail"
    modules = modules.replace(" Zca,", "")
    if part == "atomic":
        modules += ", Zaamo, Zalrsc"
        # Two pieces of the AMO become functions, with the same text: every early return doubles the conditions of what follows
        name = "extensions/A/zaamo_insts.sail"
        load = between((out / name).read_text(), "  let loaded : bits(8 * 'width) = match mem_write_ea(", "  // Sequence the read of")
        end = between((out / name).read_text(), "  // All operations except CAS", "\n}\n")
        body = load.replace("  let loaded : bits(8 * 'width) = ", "  ").replace("return memory_exception(e, exc_vaddr, access_info)", "Err(memory_exception(e, exc_vaddr, access_info))")
        body = body.replace("Ok(loaded) => loaded,", "Ok(loaded) => Ok(loaded),").rstrip().rstrip(";")
        if body.count("Err(memory_exception(") != 2 or "return" in body or body.count("Ok(loaded) => Ok(loaded),") != 1:
            sys.exit("extract.py: the AMO is not as expected")
        args = "vaddr, addr, width, eff_priv, access, access_info, pbmt, aq, rl"
        kinds = "virtaddr, physaddr, int('width), Privilege, MemoryAccessType(mem_payload), AccessInfo, page_based_mem_type, bool, bool"
        replace(name, load, f"  let loaded : bits(8 * 'width) = match w_amo_load({args}) {{ Err(e) => return e, Ok(v) => v }};\n\n")
        replace(name, end, f"  w_amo_end({args}, op, rd, loaded, stored)")
        replace(
            name,
            "$[split op]\nfunction clause execute AMO(",
            f"""val w_amo_load : forall 'width, 'width in {{1, 2, 4, 8, 16}}. ({kinds}) -> result(bits(8 * 'width), ExecutionResult)
function w_amo_load({args}) = {{
{body}
}}

val w_amo_end : forall 'width, 'width in {{1, 2, 4, 8, 16}}. ({kinds}, amoop, regidx, bits(8 * 'width), bits(8 * 'width)) -> ExecutionResult
function w_amo_end({args}, op, rd, loaded, stored) = {{
{end}
}}

function clause execute AMO(""",
        )
    if part == "cbo":
        modules += ", Zicbom_insts, Zicboz"
        # memory.sail cannot compare the 512 bits that are written
        if re.findall(r"mem_write_value\(([^)]*\(\))", (out / "extensions/Zicboz/zicboz_insts.sail").read_text()) != ["block_paddr, cache_block_size, zeros()"]:
            sys.exit("extract.py: CBO.ZERO does not write zeros()")
    if part == "prefetch":
        modules += ", Zicbop_insts"
    if part == "fpaccess":
        modules += ", FD_instructions"
    if part == "fetch":
        files = "postlude/insts_end.sail, postlude/step_common.sail, postlude/fetch_rvfi.sail, postlude/fetch.sail, wally/fetch.sail"
elif part == "fp":
    files = "postlude/insts_end.sail, wally/fp.sail"
    modules = modules.replace(" Zca,", "") + ", FD_instructions"
else:
    files = "postlude/insts_end.sail, wally/jump.sail"
    modules = modules.replace(" Zca,", "") + ", Zifencei, Zihintpause, Zihintntl_insts"
if memory:
    replace("riscv.sail_project", "core/phys_mem_interface.sail", "wally/memory.sail, core/phys_mem_interface.sail")
project = (out / "riscv.sail_project").read_text()
project = project[: project.index("\npostlude {")] + f"\nwally {{\n  after extensions\n  requires {modules}\n  files {files}\n}}\n"
jalr = between(project, "extensions/I/base_insts.sail,", "    }")
project = project.replace(jalr, "extensions/I/base_insts.sail" + (", extensions/I/jalr_seq.sail" if part == "jump" else "") + "\n")
(out / "riscv.sail_project").write_text(project)
(out / "wally").mkdir()
for name in ("data.sail", "step.sail", "top.sail", "jump.sail", "memory.sail", "access.sail", "fetch.sail", "fp.sail"):
    shutil.copy(here / name, out / "wally" / name)
use_table()

# Sail type checks every module of the project, also those that are not needed.  Drop their files.
listed = subprocess.run(["sail", "--project", "riscv.sail_project", "wally", "--list-files"], cwd=out, capture_output=True, text=True, check=True)
needed = set(listed.stdout.split())


def trim(match: re.Match[str]) -> str:
    """Keep the needed files of one files clause."""
    names = [n for n in re.findall(r"[\w/]+\.sail", match.group(0)) if n in needed]
    return "files " + ", ".join(names) + "\n" if names else ""


project = re.sub(r"\bfiles\s+[\w/]+\.sail(?:\s*,\s*(?://[^\n]*\n\s*)*[\w/]+\.sail)*\s*,?(?:[ \t]*//[^\n]*)?", trim, project)
(out / "riscv.sail_project").write_text(project)

# The decoder tries single clauses in the order of the official one
order = [n for n in listed.stdout.split() if n in needed]
decoder = single_clauses(out, order)
tries = {m: "".join(f"\n  if w_enc_{i}_backwards_matches(bv) then w_enc_{i}_backwards(bv) else" for i, c in enumerate(decoder) if c[0] == m) for m in ("encdec", "encdec_compressed")}
if part == "step":
    replace("postlude/decode_ext.sail", "-> instruction = encdec(bv)", f"-> instruction ={tries['encdec']} ILLEGAL(bv)")
    replace("postlude/decode_ext.sail", "-> instruction = encdec_compressed(bv)", f"-> instruction ={tries['encdec_compressed']} C_ILLEGAL(bv)")
elif part != "fetch":
    replace("wally/access.sail" if memory else "wally/fp.sail" if part == "fp" else "wally/jump.sail", "= encdec(bv)", f"={tries['encdec']} ILLEGAL(bv)")
print("extract.py: decoder of", ", ".join(c[2].split("(")[0] for c in decoder))

# Reads and writes of any other CSR than these fail an assertion, so the proof must show that they are not reached
HAVE = """0x001 0x002 0x003 0x100 0x104 0x105 0x106 0x10A 0x140 0x141 0x142 0x143 0x144 0x14D 0x180 0x300 0x301 0x302 0x303 0x304 0x305 0x306
    0x30A 0x320 0x340 0x341 0x342 0x343 0x344 0x3A 0x3B 0xB00 0xB02 0b0011001 0b1011000 0xC00 0xC01 0xC02 0b1100000 0xF11 0xF12 0xF13
    0xF14 0xF15""".upper().split()


def absent(match: re.Match[str]) -> str:
    """Replace the body of a clause that reads or writes a CSR which this configuration does not have."""
    address = re.match(r"\(*(\w+)", match.group(3))
    if address is None or not address.group(1).startswith("0"):
        return match.group(0)
    if address.group(1).upper() in HAVE and "xlen == 32)" not in match.group(3).replace("| xlen == 32", ""):
        return match.group(0)
    stubbed.append(address.group(1))
    return f"{match.group(1)}{match.group(3)} = {{ assert(false); {'zeros()' if match.group(2) == 'read' else 'Ok(zeros())'} }}\n"


stubbed: list[str] = []
for name in order:
    text = (out / name).read_text()
    text = re.sub(r"(?m)^((?:private )?function clause (read|write)_CSR *)(\((?:[^()]|\([^()]*(?:\([^()]*\)[^()]*)*\))*\)) *=(?:.*\n)(?:(?:[ \t}].*)?\n)*?(?=[^\s}]|\Z)", absent, text)
    (out / name).write_text(text)
print(f"extract.py: {len(stubbed)} read and write clauses of absent CSRs: {' '.join(stubbed)}")

# One function with 150 clauses takes the Sail backend very long.  Split each CSR function into a chain of functions with 8
# clauses each, in the same order, whose last clause calls the next one.  The clauses themselves do not change.
CHUNK = 8
TYPES = {
    "is_CSR_accessible": ("(csreg, Privilege, CSRAccessType) -> bool", "a, b, c"),
    "read_CSR": ("csreg -> xlenbits", "a"),
    "write_CSR": ("(csreg, xlenbits) -> result(xlenbits, unit)", "a, b"),
}
for function, (kind, args) in TYPES.items() if part == "step" and not chain else []:
    count = 0
    for name in order:
        text = (out / name).read_text()

        def number(match: re.Match[str], function: str = function) -> str:
            global count
            count += 1
            return f"{match.group(1)}function clause {function}_{(count - 1) // CHUNK}("

        text = re.sub(rf"(?m)^((?:private )?)function clause {function} *\(", number, text)
        (out / name).write_text(text)
    last = (count - 1) // CHUNK
    head = f"val {function} : {kind}\n"
    links = "".join(f"\nval {function}_{i} : {kind}\nscattered function {function}_{i}" for i in range(last + 1))
    replace("core/csr_begin.sail", f"{head}scattered function {function}\n", f"{head}{links}\n\nfunction {function}({args}) = {function}_0({args})\n")
    ends = "".join(f"function clause {function}_{i}({args}) = {function}_{i + 1}({args})\n" for i in range(last))
    ends += "".join(f"end {function}_{i}\n" for i in range(last + 1))
    replace("postlude/csr_end.sail", f"end {function}\n", ends)
    print(f"extract.py: {count} clauses of {function}")
print(f"extract.py: {len(needed)} files needed")
