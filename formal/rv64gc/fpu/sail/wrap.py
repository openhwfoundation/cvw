#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
"""Make the SystemVerilog that Sail generates readable by yosys-slang, and wrap it for single_equiv.sv.

Usage: wrap.py <generated fpspec.sv> <directory>

Writes spec.sv, the generated file with these changes, and wrap.sv, whose module sail_state has the same ports for every
instruction.  The changes:
  - "enum [n:0]" becomes "enum logic [n:0]", as the SystemVerilog standard requires
  - the final $finish goes
  - the operand registers and the memory word become ports of sail_toplevel
  - "if (c); else $fatal" becomes an assert that c holds while Active, so the proof also shows that no Sail assertion
    fails.  (Sail's own --sv-assert-to-exception is not used: a later call can hide the failure of an earlier one.)
"""

import pathlib
import re
import sys

text = pathlib.Path(sys.argv[1]).read_text()
out = pathlib.Path(sys.argv[2])
text = re.sub(r"typedef enum (?=[\[{])", "typedef enum logic ", text)
text = text.replace("typedef enum logic {", "typedef enum {")
text = text.replace("        $finish;\n", "")
if ">>>" in text:
    sys.exit("wrap.py: arithmetic shifts are generated wrongly by Sail 0.20.3, and this file has one")
if "'{9'b010000000, " in text:
    sys.exit("wrap.py: Sail 0.20.3 gives a slice of unknown width the size 128, and this file has one")
text = re.sub(r"if \((.*)\); else \$fatal\((?:SAIL_UNIT)?\);", r"assert (~sail_globals.Active | (\1));", text)
if "$fatal" in text or "assertion_failed" in text:
    sys.exit("wrap.py: an assertion was not recognized")
start = text.index("\nmodule sail_toplevel(")
end = text.index("endmodule", start)
top = text[start:end]

top = top.replace("    output bit sail_return", "    input logic Active,\n    output bit sail_return", 1)
connections = [".arg0(Instr)", ".Active", ".sail_return(Ret)"]
for name, width, port in (("frs1", 64, "A"), ("frs2", 64, "B"), ("xrs1", 64, "X"), ("mem", 64, "Mem")):
    declaration = f"    logic [{width - 1}:0] in_{name};\n"
    if declaration in top:
        top = top.replace(declaration, "")
        top = top.replace("    output bit sail_return", f"    input logic [{width - 1}:0] in_{name},\n    output bit sail_return", 1)
        connections.append(f".in_{name}({port})")
(out / "spec.sv").write_text(text[:start] + top + text[end:])

lines = [
    "module sail_state (input logic Active, input logic [31:0] Instr, input logic [2:0] Frm, input logic [63:0] A, B, X, Mem,",
    "  output logic Ok, FdWe, XdWe, StWe, output logic [63:0] FdVal, XdVal, StVal, output logic [4:0] Flags);",
    "  logic Ret;",
    f"  sail_toplevel sail_globals({', '.join(connections)});",
    # without a clause that can throw, the generated file has no exception signal
    "  assign Ok = Ret" + (" & ~sail_globals.sail_have_exception;" if "sail_have_exception" in top else ";"),
]
for port, name in (("FdWe", "fd_we"), ("XdWe", "xd_we"), ("FdVal", "fd_val"), ("XdVal", "xd_val"), ("Flags", "accrued"), ("StWe", "st_we"), ("StVal", "st_val")):
    if f" out_{name};" not in top:
        sys.exit(f"wrap.py: the generated file has no out_{name}")
    lines.append(f"  assign {port} = sail_globals.out_{name};")
lines.append("endmodule")
(out / "wrap.sv").write_text("\n".join(lines) + "\n")
