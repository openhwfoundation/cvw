#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
"""Make the SystemVerilog that Sail generates readable by yosys-slang, and wrap it for sail_equiv.sv.

Usage: wrap.py <generated wallyspec.sv> <directory>

Writes spec.sv, the generated file with the repairs that ../../common/sail_sv.py explains, and wrap.sv, whose module
sail_state gives sail_toplevel the same ports for every instruction class.

Sail declares only the registers that the class touches.  A register it does not read is an arbitrary value here, and
one it does not write keeps its value.  The instance name is the scope that Sail uses for its global constants.  The
in_* signals of sail_toplevel have no driver, so they are arbitrary too.
"""

import pathlib
import sys

sys.path.append(str(pathlib.Path(__file__).resolve().parents[2] / "common"))
from sail_sv import repair

out = pathlib.Path(sys.argv[2])
text = repair(pathlib.Path(sys.argv[1]).read_text())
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
