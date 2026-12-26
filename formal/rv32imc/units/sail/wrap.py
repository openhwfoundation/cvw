#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
"""Make the SystemVerilog that Sail generates readable by yosys-slang, and wrap it for the checkers in this directory.

Usage: wrap.py <generated wallyspec.sv> <directory> pair|single

Writes spec.sv: the generated file with the repairs that ../../../common/sail_sv.py explains and these:

Signed division goes to the functions of sdiv.svh, which are proved to give the same values.

The starting values of the registers (in_*) become input ports of sail_toplevel, so that two copies can start in the same state.
misa is one of them; its value is what the checker assumes, not Sail's initial value, which reset code overwrites later.

After it come the wrappers.  "pair" gives sail_pair, which runs two copies of the step function from the same arbitrary state, one on a
16-bit word and one on a 32-bit instruction, and compares everything they write.  "single" gives sail_single, which
runs one 32-bit instruction.  The in_* signals have no driver: they are arbitrary, and
sail.sh turns each into one free value before it optimizes, so that both copies see the same one.  The instance name sail_globals is the scope that Sail uses for its global constants.
"""

import pathlib
import re
import sys

sys.path.append(str(pathlib.Path(__file__).resolve().parents[3] / "common"))
from sail_sv import repair

out = pathlib.Path(sys.argv[2])
text = repair(pathlib.Path(sys.argv[1]).read_text(), (pathlib.Path(__file__).resolve().parent / "sdiv.svh").read_text())
# Sail's integer / and %: see sdiv.svh
WIDE = re.compile(r"= signed'\((unsigned'(?:(?!;).)*?)\) ([/%]) signed'\((unsigned'(?:(?!;).)*?)\);", re.S)
functions = {"/": "sdiv_quot", "%": "sdiv_rem"}
text = WIDE.sub(lambda m: f"= {functions[m[2]]}({m[1]}, {m[3]});\n        assert (sdiv_in_range({m[1]}, {m[3]}));", text)

start = text.index("\nmodule sail_toplevel(")
end = text.index("endmodule", start)
top = text[start:end]
states = re.findall(r"(?m)^    (\S.*?) in_(\w+);$", top)  # (type, register)
written = [name for name in re.findall(r"(?m)^    \S.*? out_(\w+);$", top) if name in dict((n, t) for t, n in states)]
top = re.sub(r"(?m)^    \S.*? in_\w+;\n", "", top)
top = re.sub(r"(?m)^    sail_setup_reg_\w+ \w+\(in_\w+\);\n", "", top)
ports = "".join(f"    input {kind} in_{name},\n" for kind, name in states)
top = top.replace("module sail_toplevel(\n", "module sail_toplevel(\n" + ports, 1)
text = text[:start] + top + text[end:]

kinds = {name: kind for kind, name in states}
args = re.findall(r"input (.*) (arg\d+)", top)
lines = ["module sail_state ("]
lines += [f"  input {kind} {arg}," for kind, arg in args]
lines += [f"  input {kind} in_{name}," for kind, name in states]
lines += [f"  output {kinds[name]} out_{name}," for name in written]
lines += [f"  output {re.search(r'output (.*) sail_return', top).group(1)} Ret, output logic Exception);"]
lines += ["  sail_toplevel sail_globals(.sail_return(Ret), .*);"]
# the backend leaves out the flag if nothing in the export can throw
lines += ["  assign Exception = " + ("sail_globals.sail_have_exception;" if "sail_have_exception;" in top else "1'b0;")]
lines += [f"  assign out_{name} = sail_globals.out_{name};" for name in written]
lines += ["endmodule", ""]
xregs = [name for name in kinds if re.fullmatch(r"x\d+", name)]


def instance(name: str, first: str, outputs: str) -> str:
    regs = ", ".join([f".in_{n}" for n in kinds] + [f".out_{n}({outputs}_{n})" for n in written])
    return f"  sail_state {name}({first}, {regs});"


if sys.argv[3] == "pair":
    lines += ["module sail_pair (input logic [31:0] Word, Instr, output logic [2:0] Code16, Code32, output logic Same, Exception,"]
    lines += ["  output logic PC0, MisaC, Load, Store, output logic [31:0] NextPC, output logic RegChange);"]
    lines += [f"  {kind} in_{name};" for kind, name in states]
    lines += [f"  {kinds[name]} o16_{name}, o32_{name};" for name in written]
    lines += ["  logic Exc16, Exc32;"]
    lines += [instance("s16", ".arg0(1'b1), .arg1(Word), .Ret(Code16), .Exception(Exc16)", "o16")]
    lines += [instance("s32", ".arg0(1'b0), .arg1(Instr), .Ret(Code32), .Exception(Exc32)", "o32")]
    lines += ["  assign Exception = Exc16 | Exc32;"]
    lines += ["  assign Same = &{" + ", ".join(f"o16_{n} == o32_{n}" for n in written) + "};"]
    lines += [f"  assign PC0 = {'in_PC[0]' if 'PC' in kinds else chr(39) + '0'};", "  assign MisaC = in_misa.bits[2];"]
    lines += ["  assign Load = o16_mem_load;", "  assign Store = o16_mem_store;", "  assign NextPC = o16_nextPC - in_PC;"]
    changed = [f"o16_{n} != in_{n}" for n in xregs if n in written] or ["1'b0"]
    lines += ["  assign RegChange = |{" + ", ".join(changed) + "};"]
    sizes = f"registers read or written: {len(kinds)}, written: {len(written)}"
    print(sizes)
else:
    lines += ["module sail_single (input logic [31:0] Instr, output logic Ok, MisaM, output logic [31:0] XIn[32], XOut[32]);"]
    lines += [f"  {kind} in_{name};" for kind, name in states]
    lines += [f"  {kinds[name]} o_{name};" for name in written]
    lines += ["  logic Ret, Exception;", instance("s", ".arg0(Instr), .Ret(Ret), .Exception(Exception)", "o")]
    lines += ["  assign Ok = Ret & ~Exception;", "  assign MisaM = in_misa.bits[12];", "  assign XIn[0] = '0;", "  assign XOut[0] = '0;"]
    for i in range(1, 32):
        lines += [f"  assign XIn[{i}] = in_x{i};", f"  assign XOut[{i}] = o_x{i};"]
lines.append("endmodule")
(out / "spec.sv").write_text(text + "\n" + "\n".join(lines) + "\n")
