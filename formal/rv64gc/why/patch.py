#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
"""Let the run of ../coreall go on into the cycle of an exclusion, so that why.svh can look at it.

Usage: patch.py <copy of ../coreall> scope|program

It changes the copy in place, and stops if the text has another form than it expects:
1. each claim gets the condition ~Undefined: it is not claimed in the cycle in which an exclusion happens;
2. scope:   asm_scope assumes only that no exclusion happened in an earlier cycle;
   program: asm_scope is replaced by asm_program, the conditions on the program and the inputs in why.svh;
3. the TLB model gets one more rule, which tlb_pbmt.sv proves for the RTL: no memory type unless an entry with one was written since reset;
4. why.svh is included, its guides are added, and the guides from 80 on may use ExternalStall.
"""

import pathlib
import re
import sys

top, kind = pathlib.Path(sys.argv[1]), sys.argv[2]
CLAIM = re.compile(r"\b([a-z]\w*): *(assert|`CACHE_REQ) *\(")


def once(text: str, old: str, new: str) -> str:
    if text.count(old) != 1:
        sys.exit(f"patch.py: {text.count(old)} times in place of once: {old}")
    return text.replace(old, new)


def code(text: str) -> str:
    """The text with each comment replaced by blanks."""
    return re.sub(r"//[^\n]*", lambda m: " " * len(m[0]), text)


def guard(text: str, name: str) -> tuple[str, int]:
    """Put each claim into a block with the condition, so that an else after it stays where it was."""
    bare, out, at, count = code(text), "", 0, 0
    for m in CLAIM.finditer(bare):
        if m.start() < at:
            sys.exit(f"patch.py: a claim inside a claim in {name}")
        depth, end = 1, m.end()
        while depth:
            depth += {"(": 1, ")": -1}.get(bare[end], 0)
            end += 1
        if bare[end] != ";":
            sys.exit(f"patch.py: {m[1]} in {name} does not end after its condition")
        out += text[at : m.start()] + "begin if (~rv64gc_refine.Undefined) " + text[m.start() : end + 1] + " end"
        at, count = end + 1, count + 1
    others = len(re.findall(r"\bassert\b|`CACHE_REQ\b", re.sub(r"`(ifndef|define) CACHE_REQ( assert)?", "", bare)))
    if count != others:
        sys.exit(f"patch.py: {others} claims in {name}, but only {count} have the expected form")
    return out + text[at:], count


total = 0
for name in ("rv64gc_refine.sv", "translation.svh", "covers.svh", "covers_fp.svh", "models/cache/cache_env.sv", "models/cache/bus_env.sv"):
    path = top / name
    text, count = guard(path.read_text(), name)
    path.write_text(text)
    total += count
print(f"patch.py: {total} claims have the condition")

path = top / "rv64gc_refine.sv"
text = path.read_text()
scope = {"scope": "  always_comb asm_scope: assume (~UndefinedQ);\n", "program": ""}[kind]
program = {"scope": "", "program": "\n  always_comb asm_program: assume (reset | GoodProgram);"}[kind]
text = once(text, "  always_comb asm_scope: assume (~Undefined);\n", scope)
text = once(text, '`include "translation.svh"', '`include "translation.svh"\n`include "why.svh"' + program)
path.write_text(text)

# build.sh turns this assumption of ../mmu into a claim
path = top / "models/mmu/walk_rules.sv"
path.write_text(once(path.read_text(), "always_comb req_samemode: assume (", "always_comb if (~rv64gc_refine.Undefined) req_samemode: assume ("))

path = top / "models/mmu/tlb_on_model.sv"
text = once(path.read_text(), "    if (~Translate)            PBMemoryType = '0;\n", "    if (~Translate | ~Typed)   PBMemoryType = '0;\n")
text = once(text, "  logic [P.XLEN+40:0]       Inputs, KeptInputs;\n", "  logic                     Typed;                 // an entry with a memory type was written since reset\n  always_ff @(posedge clk) Typed <= ~reset & (Typed | TLBWrite & PTE[62:61] != 2'b00);\n  logic [P.XLEN+40:0]       Inputs, KeptInputs;\n")
path.write_text(text)

path = top / "covers.svh"
text = once(path.read_text(), "      default: ;\n    endcase\n  end\n  // thm_regs", '`include "why_guides.svh"\n      default: ;\n    endcase\n  end\n  // thm_regs')
text = once(text, "    assume (HREADY & ~ExternalStall);\n", "    assume (HREADY & (~ExternalStall | GUIDE >= 80));\n")
path.write_text(text)
