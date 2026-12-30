#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
"""Build a Sail project from the official model that exports the privileged step, the jumps, arithmetic, or memory access.

Usage: extract.py <sail-riscv model directory> <output directory> step|jump|arith|memory|whole|enabled <configuration> [table.sail]

whole is like step, but does not divide the CSR functions.  enabled keeps the official currentlyEnabled.

All files are the official ones, in the official module structure, except:
  - modules with only instructions of other extensions are left out.  decode.py proves that this configuration decodes
    none of their encodings.  Their one-line currentlyEnabled clauses are kept, in wally/enabled.sail
  - extensions/I/base_insts.sail keeps the SYSTEM instructions, and zca_insts.sail keeps C.EBREAK.  For the
    jumps they keep LUI, AUIPC, JAL, JALR, the branches and C.J, for memory LOAD and STORE, and for arithmetic the
    integer instructions between those two groups and FENCE, with the M extension
  - for the step, postlude/fetch.sail and transformed_inst.sail are replaced by step.sail
  - for memory, the memory itself is replaced by memory.sail, the search of the list of memory regions is unrolled, and an
    access is not split.  Assertions check that the official text would not split it either
  - the clauses of the three CSR functions are divided into chains of smaller functions
  - reads and writes of CSRs that this configuration does not have fail an assertion
  - so do functions with loops that only other extensions use.  The proof must show that none of these is reached
  - sys_enable_experimental_extensions, a command line option, returns false
  - for the step and arithmetic, the decoder tries copies of its single clauses in order (clauses.py)
  - the reservation, which the model keeps outside, is an input; the event callback does nothing
  - currentlyEnabled is replaced by table.sail, which enabled_equiv.sv proves equal to it
  - parts of four large functions are moved to functions of their own, without changing the text
  - instruction_to_str, used only to print a log, returns an empty string, and pmaCheck does not print
"""

import json
import pathlib
import re
import shutil
import subprocess
import sys

from clauses import single_clauses, use_table

here = pathlib.Path(__file__).resolve().parent
table = pathlib.Path(sys.argv[5]) if len(sys.argv) > 5 else here / "table.sail"
model = pathlib.Path(sys.argv[1])
out = pathlib.Path(sys.argv[2])
jump = sys.argv[3] == "jump"
memory = sys.argv[3] == "memory"
arith = sys.argv[3] == "arith"
official = sys.argv[3] == "enabled"  # keep the official currentlyEnabled
shutil.rmtree(out, ignore_errors=True)
shutil.copytree(model, out)


def between(text: str, start: str, end: str) -> str:
    """Return text from the first start up to the next end, both of which must exist."""
    first = text.index(start)
    return text[first : text.index(end, first)]


def replace(name: str, old: str, new: str) -> None:
    """Replace the only occurrence of old in an output file."""
    text = (out / name).read_text()
    if text.count(old) != 1:
        sys.exit(f"extract.py: {name} does not contain exactly one {old!r}")
    (out / name).write_text(text.replace(old, new))


# The base instruction file starts with LUI, AUIPC, jumps and branches, and ends with the SYSTEM instructions
name = "extensions/I/base_insts.sail"
text = (out / name).read_text()
if jump:
    text = text[: text.index("// ***", text.index("clause execute BTYPE"))]
    text = text.replace("$[split op]\n", "")  # only tells the code generator to copy the clause for each operation
elif arith:
    fence = between(text, "union clause instruction = FENCE_TSO", "mapping bit_maybe_r")
    text = text[: text.index("// ***", text.index("clause currentlyEnabled(Ext_Zca)"))] + between(text, "union clause instruction = ITYPE", "union clause instruction = LOAD")
    fence += between((out / name).read_text(), "mapping maybe_u", "\n}\n") + "\n}\n"
    text = (text + fence).replace("$[split op]\n", "")
elif memory:
    text = text[: text.index("// ***", text.index("clause currentlyEnabled(Ext_Zca)"))] + between(text, "union clause instruction = LOAD", "// ***")
    text += between((out / name).read_text(), "union clause instruction = STORE", "// ***")
else:
    text = text[: text.index("// ***", text.index("clause currentlyEnabled(Ext_Zca)"))] + text[text.index("union clause instruction = ECALL") :]
(out / name).write_text(text)
expected = ["ECALL", "MRET", "SRET", "EBREAK", "WFI", "SFENCE_VMA"]
if jump:
    expected = ["UTYPE", "JAL", "JALR", "BTYPE"]
elif arith:
    expected = ["ITYPE"] + ["SHIFTIOP"] * 3 + ["RTYPE"] * 10 + ["FENCE_TSO", "FENCE"]
elif memory:
    expected = ["LOAD", "STORE"]
if re.findall(r"mapping clause encdec = (\w+)", text) != expected:
    sys.exit("extract.py: unexpected instructions in base_insts.sail")

name = "extensions/C/zca_insts.sail"
text = (out / name).read_text()
(out / name).write_text("" if memory or arith else between(text + "// ***", f"union clause instruction = {'C_J ' if jump else 'C_EBREAK'}", "// ***"))

replace("postlude/insts_end.sail", between((out / "postlude/insts_end.sail").read_text(), "  if assembly_forwards_matches", "\n"), '  ""')

# A command line option of the simulator, false unless --enable-experimental-extensions is given
replace("prelude/prelude.sail", 'val sys_enable_experimental_extensions = pure "sys_enable_experimental_extensions" : unit -> bool', "val sys_enable_experimental_extensions : unit -> bool\nfunction sys_enable_experimental_extensions() = false")


def unreachable(name: str, function: str, start: str, result: str) -> None:
    """Replace a function's text, from start to its end, by a failing assertion: the proof must show it is not reached."""
    text = (out / name).read_text()
    body = between(text, f"function {function}", "\n}\n")
    replace(name, body, body[: body.index(start)] + f"assert(false);\n  {result}")


# The Sail backend cannot generate loops.  All of these belong to extensions that this configuration does not have.
SDTRIG = "extensions/Sdtrig/sdtrig_control.sail"
for function in ("match_icount_triggers", "match_itrigger_triggers", "match_etrigger_triggers", "clear_mcontrol6_matches"):
    unreachable(SDTRIG, function, "foreach", "()")
unreachable(SDTRIG, "match_memory_triggers", "assert(num_triggers", "None()")
unreachable(SDTRIG, "fire_pending_before_triggers", "assert(num_triggers", "()")
unreachable(SDTRIG, "find_highest_priority_pending_trigger", "assert(num_triggers", "None()")
unreachable(SDTRIG, "update_triggers", "match written_trigger_index", "()")
unreachable("extensions/Sdtrig/sdtrig_utils.sail", "allow_chain_at", "var prev_chain_length", "false")
unreachable("sys/vmem_tlb.sail", "flush_TLB(", "tlb_flush_begin_callback", "()")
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
// Kept outside the model: any answer is possible
register w_reserved : bool
function cancel_reservation() -> unit = ()
function valid_reservation() -> bool = w_reserved
// Only for atomic instructions, so the proof must show that these are not reached
function load_reservation(_ : physaddrbits, _ : int) -> unit = assert(false)
function match_reservation(_ : physaddrbits) -> bool = { assert(false); false }
"""
)
unreachable("pmp/pmp_regs.sail", "pmpWriteCfgReg", "if ", "()")

if memory:
    unreachable("sys/vmem.sail", "translate_stage", "match translate_validate", "Err(PTW_Invalid_Addr(), init_ext_ptw)")
    # keep translateAddr's call for the first stage; the rest is for the hypervisor extension and other extensions this hart lacks
    text = (out / "sys/vmem.sail").read_text()
    body = between(text, "function translateAddr(", "\n}\n")
    replace(
        "sys/vmem.sail",
        body[body.index('  // "If satp.MODE') :],
        """  assert(not(is_virtual_access) & not(is_shadow_stack_access(access)) & mode == Bare);
  match translate_vs_stage(gva, access, p) {
    Ok(gpa, pbmt, ext_ptw) => Ok(Physaddr(gpa), pbmt, ext_ptw),
    Err(_, ext_ptw)        => { assert(false); Err(exception_context(E_Fetch_Access_Fault(), zeros()), ext_ptw) },
  }""",
    )
    unreachable("sys/vmem.sail", "build_exception_context", "match stage", "exception_context(E_Fetch_Access_Fault(), zeros())")
    unreachable("pmp/pmp_control.sail", "pmpCheck forall", "let width : xlenbits", "None()")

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

    # Memory.  The arguments of the functions do not change.
    name = "core/phys_mem_interface.sail"
    for function, body in (("write_ram(", "w_write_ram(Physaddr(addr), width, data)"), ("write_ram_ea(", "()"), ("read_ram(", "(w_read_ram(Physaddr(addr), width), default_meta)")):
        text = between((out / name).read_text(), f"function {function}", "\n}\n") + "\n}\n"
        replace(name, text, text[: text.index("{\n")] + body + "\n")

    # An access is one operation of the whole width
    name = "sys/mem.sail"
    text = (out / name).read_text()
    split = "let ('N, 'split_width) = split_misaligned(paddr, width, access_info.granule_size_exp, access_info.splittable);"
    text = text.replace(split, "let (w_n, w_width) = split_misaligned(paddr, width, access_info.granule_size_exp, access_info.splittable);\n  assert(w_n == 1 & w_width == width);")
    text = re.sub(r"  let \(first, last, step\) = misaligned_order\(N\);\n.*\n.*\n", "", text)
    text = re.sub(r"(?m)^  repeat \{\n    let offset = i;\n    let paddr = Physaddr\(paddr_bits \+ \(offset \* split_width\)\);\n", "  {\n", text)
    text = re.sub(r"\n+    if offset == last then \{\n      finished = true\n    \} else \{\n      i = offset \+ step\n    \}\n+  \} until finished;", "\n  };", text)
    text = re.sub(r"(?m)^termination_measure.*\n", "", text)
    text = text.replace("data[(8 * (offset + 1) * split_width - 1) .. 8 * offset * split_width] = split_data", "data = split_data")
    text = text.replace("data[(8 * (offset + 1) * split_width) - 1 .. 8 * offset * split_width]", "data").replace("zeros(8 * N * split_width)", "zeros(8 * width)")
    text = text.replace("split_width", "width")
    if "offset" in re.sub("//.*", "", text) or "repeat" in re.sub("//.*", "", text):
        sys.exit("extract.py: unexpected text in mem.sail")
    (out / name).write_text(text)
    name = "sys/vmem_utils.sail"
    text = (out / name).read_text()
    text = re.sub(r"(?m)^  foreach \(i from 0 to 1\) \{\n.*\n.*\n.*\n    if access_width > 0 then \{\n", "  assert(not(do_split_access) & hi_bytes == 0);\n  { {\n", text)
    text = text.replace("Virtaddr(vaddr_bits + offset)", "Virtaddr(vaddr_bits)")
    text = re.sub(r"\baccess_width\b", "width", text).replace("data[8 * (offset + width) - 1 .. 8 * offset]", "data")
    (out / name).write_text(text)

    # Large functions take the backend very long.  Move one match to a function of its own.
    name = "sys/mem.sail"
    text = (out / name).read_text()
    match = between(text, "  let canAccess : bool = match access {", "\n  };\n") + "\n  };\n"
    head = text[: text.index(match)].rindex("private function pmaCheck")
    function = "private function w_can_access forall 'n, 0 < 'n <= max_mem_access . (access : MemoryAccessType(mem_payload), attributes : PMA, res_or_con : bool, width : int('n)) -> bool =\n"
    text = text.replace(match, "  let canAccess : bool = w_can_access(access, attributes, res_or_con, width);\n")
    (out / name).write_text(text[:head] + function + match.replace("  let canAccess : bool = ", "  ").replace("\n  };\n", "\n  }\n\n") + text[head:])

    text = (out / name).read_text()
    text, count = re.subn(r"if get_config_print_pma\(\)\n +then print_log\(.*\);\n", "();\n", text)
    if count != 2:
        sys.exit("extract.py: unexpected text in pmaCheck")
    (out / name).write_text(text)
    # Only fetches, loads and stores of data occur here.  Other kinds of access fail an assertion.
    TYPE_UTILS = "core/mem_type_utils.sail"
    for name, function, kept, other in (
        ("sys/mem.sail", "w_can_access", 3, "false"),
        ("sys/pma.sail", "pma_misaligned_exception", 2, "None()"),
        ("sys/pma.sail", "is_mag_applicable_access", 3, "false"),
        ("core/vmem_types.sail", "is_shadow_stack_access", 3, "false"),
        (TYPE_UTILS, "accessFaultFromAccessType", 3, "E_Fetch_Access_Fault()"),
        (TYPE_UTILS, "alignmentFaultFromAccessType", 3, "E_Fetch_Addr_Align()"),
    ):
        text = (out / name).read_text()
        match = re.search(rf"function {function}\b(?:(?!\n  match access \{{).)*(\n  match access \{{\n.*?\n  \}})", text, re.DOTALL).group(1)
        arms = re.findall(r"    (?:InstructionFetch\(\)|Load\(Data\)|Store\(Data\)) +=>(?! internal_error).*\n", match)
        if len(arms) != kept:
            sys.exit(f"extract.py: unexpected text in {function}")
        replace(name, match, "\n  match access {\n" + "".join(arms) + f"    _ => {{ assert(false); {other} }},\n  }}")

if not jump and not arith and not memory:
    # The same for the two cases of run_hart_active, a compressed and an uncompressed instruction, and the end of try_step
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

if jump or arith or memory:
    name = "extensions/Zicsr/zicsr_insts.sail"
    text = (out / name).read_text()
    (out / name).write_text(text[: text.index("union clause instruction = CSRReg")])

# The project: the official one up to its postlude, and then only what the step needs
modules = """prelude, core, exceptions, pmp, sys, I_insts, Zca, Zicsr_insts, Zicntr, Zihpm, FD_core, V_core, Zkr, Sstc, Zicfiss_regs,
    Csrind_regs, Smcdeleg, Sscofpmf, Sdtrig, Ssqosid, Smcntrpmf, Stateen, PM_utils, Zicfilp_regs, Zicfilp_insts"""
project = (out / "riscv.sail_project").read_text()
files = """wally/data.sail, postlude/insts_end.sail, postlude/csr_end.sail, postlude/step_common.sail, postlude/step_ext.sail, postlude/decode_ext.sail,
    wally/step.sail, postlude/step.sail, wally/top.sail"""
if jump:
    files = "postlude/insts_end.sail, wally/jump.sail"
if arith:
    files = "postlude/insts_end.sail, wally/arith.sail"
    modules += ", M_insts"
if official:
    files = "postlude/insts_end.sail, wally/table.sail, wally/enabled.sail"
if memory:
    files = "postlude/insts_end.sail, postlude/step_common.sail, postlude/fetch_rvfi.sail, postlude/fetch.sail, wally/access.sail"
    project = project.replace("core/phys_mem_interface.sail", "wally/memory.sail, core/phys_mem_interface.sail")
project = (
    project[: project.index("\npostlude {")]
    + f"""
wally {{
  after extensions
  requires {modules}
  files wally/clauses.sail, {files}
}}
"""
)
jalr = between(project, "extensions/I/base_insts.sail,", "    }")
project = project.replace(jalr, "extensions/I/base_insts.sail" + (", extensions/I/jalr_seq.sail" if jump else "") + "\n")
(out / "riscv.sail_project").write_text(project)
(out / "wally").mkdir()
for name in ("data.sail", "step.sail", "top.sail", "jump.sail", "arith.sail", "memory.sail", "access.sail", "enabled.sail"):
    shutil.copy(here / name, out / "wally" / name)

# currentlyEnabled clauses of the instruction modules that are left out
left_out = re.compile(r"extensions/(A/z|B/|K/z|FD/z|FD/[fd]ext_insts|H/|M/|vector_crypto/|bfloat16/|Zvabd/|Zawrs/|Zicbo[mpz]/|Zibi/|Zicond/|Zif|Zihint|Zilx/|Svinval/|C/zcb|cfi/zicfiss_insts)|mops/")
clauses = []
for path in sorted(model.rglob("*.sail")):
    name = str(path.relative_to(model))
    if left_out.match(name) and "zkr" not in name:
        clauses += re.findall(r"(?m)^function clause currentlyEnabled\(Ext_\w+\) *=(?:[^\n]*\n)(?:[ \t]+[^\n]*\n)*", path.read_text())
(out / "wally/clauses.sail").write_text("\n".join(clauses) if official else "")

if official:
    (out / "wally/table.sail").write_text(table.read_text().replace("function currentlyEnabled(", "function w_table("))
else:
    use_table(out, table)

# Sail type checks every module of the project, also those that are not needed.  Drop their files.
listed = subprocess.run(["sail", "--project", "riscv.sail_project", "wally", "--list-files"], cwd=out, capture_output=True, text=True, check=True)
needed = set(listed.stdout.split())


def trim(match: re.Match[str]) -> str:
    """Keep the needed files of one files clause."""
    names = [n for n in re.findall(r"[\w/]+\.sail", match.group(0)) if n in needed]
    return "files " + ", ".join(names) + "\n" if names else ""


project = re.sub(r"\bfiles\s+[\w/]+\.sail(?:\s*,\s*(?://[^\n]*\n\s*)*[\w/]+\.sail)*\s*,?(?:[ \t]*//[^\n]*)?", trim, project)
(out / "riscv.sail_project").write_text(project)

# One function with 150 clauses takes the Sail backend very long.  Split each CSR function into a chain of functions with 8
# clauses each, in the same order, whose last clause calls the next one.  The clauses themselves do not change.
CHUNK = 8
order = [n for n in re.findall(r"[\w/]+\.sail", project) if n in needed]
# Reads and writes of any other CSR than these fail an assertion, so the proof must show that they are not reached
HAVE = """0x300 0x301 0x304 0x305 0x306 0x30A 0x310 0x31A 0x320 0x340 0x341 0x342 0x343 0x344 0xB00 0xB02 0xB80 0xB82 0b0011001
    0b1011000 0b1011100 0xC00 0xC01 0xC02 0xC80 0xC81 0xC82 0b1100000 0b1100100 0xF11 0xF12 0xF13 0xF14 0xF15""".upper().split()


def absent(match: re.Match[str]) -> str:
    """Replace the body of a clause that reads or writes a CSR which this configuration does not have."""
    address = re.match(r"\(*(\w+)", match.group(3))
    if address is None or not address.group(1).startswith("0") or address.group(1).upper() in HAVE:
        return match.group(0)
    stubbed.append(address.group(1))
    return f"{match.group(1)}{match.group(3)} = {{ assert(false); {'zeros()' if match.group(2) == 'read' else 'Ok(zeros())'} }}\n"


# For the step, ext_decode tries single clauses in the order of the official decoder
if sys.argv[3] == "step":
    decoder = single_clauses(out, order)
    for function, mapping, illegal in (("ext_decode", "encdec", "ILLEGAL"), ("ext_decode_compressed", "encdec_compressed", "C_ILLEGAL")):
        tries = "".join(f"\n  if w_enc_{i}_backwards_matches(bv) then w_enc_{i}_backwards(bv) else" for i, c in enumerate(decoder) if c[0] == mapping)
        replace("postlude/decode_ext.sail", f"-> instruction = {mapping}(bv)", f"-> instruction ={tries} {illegal}(bv)")
    print(f"extract.py: decoder of {len(decoder)} clauses")

if arith:
    decoder = single_clauses(out, order)
    tries = "".join(f"if w_enc_{i}_backwards_matches(w) then w_enc_{i}_backwards(w) else " for i, c in enumerate(decoder) if c[0] == "encdec")
    replace("wally/arith.sail", "execute(encdec(w))", f"execute({tries}ILLEGAL(w))")
    print(f"extract.py: decoder of {len(decoder)} clauses")

stubbed: list[str] = []
for name in order:
    text = (out / name).read_text()
    text = re.sub(r"(?m)^((?:private )?function clause (read|write)_CSR *)(\((?:[^()]|\([^()]*(?:\([^()]*\)[^()]*)*\))*\)) *=(?:.*\n)(?:(?:[ \t}].*)?\n)*?(?=[^\s}]|\Z)", absent, text)
    (out / name).write_text(text)
print(f"extract.py: {len(stubbed)} read and write clauses of absent CSRs")

TYPES = {
    "is_CSR_accessible": ("(csreg, Privilege, CSRAccessType) -> bool", "a, b, c"),
    "read_CSR": ("csreg -> xlenbits", "a"),
    "write_CSR": ("(csreg, xlenbits) -> result(xlenbits, unit)", "a, b"),
}
for function, (kind, args) in [] if sys.argv[3] != "step" else TYPES.items():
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
    chain = "".join(f"\nval {function}_{i} : {kind}\nscattered function {function}_{i}" for i in range(last + 1))
    replace("core/csr_begin.sail", f"{head}scattered function {function}\n", f"{head}{chain}\nfunction {function}({args}) = {function}_0({args})\n".replace(chain, chain + "\n"))
    ends = "".join(f"function clause {function}_{i}({args}) = {function}_{i + 1}({args})\n" for i in range(last))
    ends += "".join(f"end {function}_{i}\n" for i in range(last + 1))
    replace("postlude/csr_end.sail", f"end {function}\n", ends)
    print(f"extract.py: {count} clauses of {function}")

print(f"extract.py: {len(needed)} files needed")
print(f"extract.py: {len(clauses)} currentlyEnabled clauses kept from the modules left out")
