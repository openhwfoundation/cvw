#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
"""Make the SystemVerilog that Sail generates readable by yosys-slang, and wrap it for sail_equiv.sv.

Usage: wrap.py <generated wallyspec.sv> <directory>

Writes spec.sv, the generated file with the changes below, and wrap.sv, whose module sail_state gives sail_toplevel
the same ports for every instruction class.  The changes:
  - "enum [n:0]" becomes "enum logic [n:0]", as the SystemVerilog standard requires
  - the final $finish goes
  - "if (c); else $fatal" becomes "assert (c)", so that the proof also shows that no Sail assertion fails
  - arithmetic right shift copies the sign bit.  Sail 0.20.3 generates one that always shifts in ones.

Sail declares only the registers that the class touches.  A register it does not read is an arbitrary value here, and
one it does not write keeps its value.  The instance name is the scope that Sail uses for its global constants.  The
in_* signals of sail_toplevel have no driver, so they are arbitrary too.
"""

import pathlib
import re
import sys

# A sail_bits is a bitvector with its width.  Sail 0.20.3 generates an arithmetic right shift that always shifts in ones.
HELPERS = """
function automatic sail_bits arith_shiftright(sail_bits a, logic [127:0] n);
   logic [127:0] mask, extended;
   mask = ~({128{1'b1}} << a.sb_size);
   extended = a.sb_bits[a.sb_size - 9'd1] ? a.sb_bits | ~mask : a.sb_bits;
   return '{a.sb_size, (n >= 128 ? {128{extended[127]}} : (extended >> n) | ({128{extended[127]}} & ~({128{1'b1}} >> n))) & mask};
endfunction
"""

text = pathlib.Path(sys.argv[1]).read_text()
out = pathlib.Path(sys.argv[2])
text = text.replace("typedef enum [", "typedef enum logic [")
text = text.replace("        $finish;\n", "")
text = re.sub(r"sail_return_1 = '\{value_0\.sb_size, .* >>> signed'\((\w+)\)\)\};", r"sail_return_1 = arith_shiftright(value_0, \1);", text)
if ">>>" in text:
    sys.exit("wrap.py: unexpected arithmetic shift in the generated file")
text = re.sub(r"if \((.*)\); else \$fatal\(SAIL_UNIT\);", r"assert (\1);", text)
text = text.replace('`include "sail_modules.sv"\n', '`include "sail_modules.sv"\n' + HELPERS, 1)
(out / "spec.sv").write_text(text)
start = text.index("\nmodule sail_toplevel(")
top = text[start : text.index("endmodule", start)]


def has(name: str) -> bool:
    return f" {name};" in top


lines = [
    "module sail_state (input logic [31:0] Instr, output logic Ok, Load, Store, output logic [31:0] PC, NextPC,",
    "  output logic [31:0] XIn[16], XOut[16], output logic [31:0] LoadWord, Adr, WData, output logic [2:0] Bytes);",
    "  logic Ret;",
    "  sail_toplevel sail_globals(.arg0(Instr), .sail_return(Ret));",
    "  assign Ok = Ret & ~sail_globals.sail_have_exception;",
]


def signal(port: str, name: str, default: str) -> None:
    """Connect a port to a signal of sail_toplevel if it exists, or to the default."""
    lines.append(f"  assign {port} = {'sail_globals.' + name if has(name) else default};")


def anyvalue(port: str, name: str, width: int) -> None:
    if has(name):
        lines.append(f"  assign {port} = sail_globals.{name};")
    else:
        free = f"Any_{name}"
        lines.append(f"  (* anyseq *) logic [{width - 1}:0] {free};")
        lines.append(f"  assign {port} = {free};")


anyvalue("PC", "in_PC", 32)
anyvalue("LoadWord", "in_mem_rword", 32)
signal("NextPC", "out_nextPC", "'x")
lines += ["  assign XIn[0] = '0;", "  assign XOut[0] = '0;"]
for i in range(1, 16):
    anyvalue(f"XIn[{i}]", f"in_x{i}", 32)
    signal(f"XOut[{i}]", f"out_x{i}", f"XIn[{i}]")
signal("Load", "out_mem_load", "1'b0")
signal("Store", "out_mem_store", "1'b0")
signal("Adr", "out_mem_adr", "'0")
signal("Bytes", "out_mem_bytes", "'0")
signal("WData", "out_mem_wdata", "'0")
lines.append("endmodule")
(out / "wrap.sv").write_text("\n".join(lines) + "\n")
