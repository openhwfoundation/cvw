#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
"""Make the SystemVerilog that Sail generates readable by yosys-slang, and wrap it for the checkers in this directory.

Usage: wrap.py <generated wallyspec.sv> <directory> pair|single

Writes spec.sv: the generated file with the repairs that ../../../common/sail_sv.py explains, and with the starting values of the
registers (in_*) as input ports of sail_toplevel, so that the checker chooses them.  misa is one of them.

Signed / and % of 128 bits go to the functions of sdiv.svh, which sdiv_lemma.sv proves equal to them for operands below 2^64 in magnitude;
an assertion says that the operands are.  Each assertion of the Sail model gets a name sail_ok<number>, and lib.sh proves them all.

After it comes a wrapper.  "single" gives sail_single, which runs one 32-bit instruction from an arbitrary state.  "pair" gives
sail_pair, which runs two copies of the step function from the same state, one on a 16-bit word and one on a 32-bit instruction,
and compares everything that they write.  The in_* signals have no driver: they are arbitrary, and lib.sh gives each one
free value before it optimizes.  The instance name sail_globals is the scope that Sail uses for its global constants.
"""

import itertools
import pathlib
import re
import sys

sys.path.append(str(pathlib.Path(__file__).resolve().parents[3] / "common"))
from sail_sv import repair

out = pathlib.Path(sys.argv[2])
# sail_sv.py stops at operations on vectors of computed width that it does not know.  These three go to functions.  A left shift must be cut
# to the width of the vector, which Sail forgets as it does for sums; the other two cannot leave the width.
VECTOR = {
    r"'\{(\w+)\.sb_size, \1\.sb_bits (<<|>>) signed'\((\w+)\)\};": lambda m: f"logic_shift{'left' if m[2] == '<<' else 'right'}({m[1]}, {m[3]});",
    r"'\{(\w+)\.sb_size, \(\(~\(128'h1 << signed'\((.+?)\)\)\) & \1\.sb_bits\) \| \(128'\(\{(\w+)\}\) << signed'\(\2\)\)\};": r"vector_update(\1, \2, \3);",
}
FUNCTIONS = """
function automatic sail_bits logic_shiftleft(sail_bits a, logic [127:0] n);
   return '{a.sb_size, (a.sb_bits << n) & ~({128{1'b1}} << a.sb_size)};
endfunction
function automatic sail_bits logic_shiftright(sail_bits a, logic [127:0] n);
   return '{a.sb_size, a.sb_bits >> n};
endfunction
function automatic sail_bits vector_update(sail_bits a, logic [127:0] n, logic value);
   return '{a.sb_size, ((~(128'h1 << n)) & a.sb_bits) | (128'(value) << n)};
endfunction
"""
text = pathlib.Path(sys.argv[1]).read_text()
for operation, function in VECTOR.items():
    text = re.sub(operation, function, text)
text = repair(text, FUNCTIONS + (pathlib.Path(__file__).resolve().parent / "sdiv.svh").read_text())
WIDE = re.compile(r"= signed'\(((?:(?!;).)*?)\) ([/%]) signed'\(((?:(?!;).)*?)\);", re.S)
DIVIDE = {"/": "sdiv_quot", "%": "sdiv_rem"}
text = WIDE.sub(lambda m: f"= {DIVIDE[m[2]]}({m[1]}, {m[3]});\n        assert (sdiv_in_range({m[1]}, {m[3]}));", text)
if re.search(r" [/%] ", text[text.index('`include "sail_modules.sv"') :].split("\nmodule ", 1)[1]):
    sys.exit("wrap.py: a division that is not in the expected form")
count = itertools.count()
text = re.sub(r"(?m)^( *)assert \(", lambda m: f"{m[1]}sail_ok{next(count)}: assert (", text)
if re.search(r"(?<!: )\bassert \(", text):
    sys.exit("wrap.py: an assertion without a name")

start = text.index("\nmodule sail_toplevel(")
end = text.index("endmodule", start)
top = text[start:end]
states = re.findall(r"(?m)^    (\S.*?) in_(\w+);$", top)  # (type, register)
kinds = {name: kind for kind, name in states}
written = [name for name in re.findall(r"(?m)^    \S.*? out_(\w+);$", top) if name in kinds]
top = re.sub(r"(?m)^    \S.*? in_\w+;\n", "", top)
top = re.sub(r"(?m)^    sail_setup_reg_\w+ \w+\(in_\w+\);\n", "", top)
ports = "".join(f"    input {kind} in_{name},\n" for kind, name in states)
top = top.replace("module sail_toplevel(\n", "module sail_toplevel(\n" + ports, 1)
text = text[:start] + top + text[end:]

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
xregs = [f"x{i}" for i in range(1, 32)]


def instance(name: str, first: str, outputs: str) -> str:
    regs = ", ".join([f".in_{n}" for n in kinds] + [f".out_{n}({outputs}_{n})" for n in written])
    return f"  sail_state {name}({first}, {regs});"


def misa(letter: str) -> str:
    return f"in_misa.bits[{ord(letter) - ord('A')}]" if "misa" in kinds else "1'b1"


other = [n for n in written if n not in xregs]
if sys.argv[3] == "pair":
    # Retires: Sail accepts the 16-bit word, and the 32-bit instruction is the same one or has the same effect
    lines += ["module sail_pair (input logic [15:0] Half, input logic [31:0] Instr, output logic Illegal, Good, RegChange, MisaC, FpOn);"]
    lines += [f"  {kind} in_{name};" for kind, name in states]
    lines += [f"  {kinds[name]} o16_{name}, o32_{name};" for name in written]
    lines += ["  logic [1:0] Code16, Code32;", "  logic Exc16, Exc32;"]
    if len(args) == 2:  # same.sail
        lines += [instance("s", ".arg0(Half), .arg1(Instr), .Ret(Code16), .Exception(Exc16)", "o16")]
        lines += ["  assign Code32 = 2'd1;", "  assign Exc32 = 1'b0;"]
        lines += [f"  assign o32_{name} = in_{name};" for name in written]
    else:  # compressed.sail
        lines += [instance("s16", ".arg0(1'b1), .arg1(Half), .arg2(Instr), .Ret(Code16), .Exception(Exc16)", "o16")]
        lines += [instance("s32", ".arg0(1'b0), .arg1(Half), .arg2(Instr), .Ret(Code32), .Exception(Exc32)", "o32")]
    lines += ["  assign Illegal = Code16 == 0;"]
    same = " & ".join(["Code16 == 1", "Code32 == 1", "~Exc16", "~Exc32"] + [f"(o16_{n} == o32_{n})" for n in written])
    lines += [f"  assign Good = {same};"]
    changed = " | ".join(["1'b0"] + [f"(o16_{n} != in_{n})" for n in written if n in xregs])
    lines += [f"  assign RegChange = {changed};", f"  assign MisaC = {misa('C')};"]
    # Floating point is on.  vsstatus counts only in virtual modes, which this configuration does not have.
    on = [misa("D"), misa("F")] + (["(in_mstatus.bits[14:13] != 0)"] if "mstatus" in kinds else [])
    on += ["(in_vsstatus.bits[14:13] != 0)"] if "vsstatus" in kinds else []
    lines += [f"  assign FpOn = {' & '.join(on)};"]
else:
    lines += ["module sail_single (input logic [31:0] Instr, output logic Ok, Same, MisaM, output logic [63:0] PC, XIn[32], XOut[32]);"]
    lines += [f"  {kind} in_{name};" for kind, name in states]
    lines += [f"  {kinds[name]} o_{name};" for name in written]
    lines += ["  logic Ret, Exception;", instance("s", ".arg0(Instr), .Ret(Ret), .Exception(Exception)", "o")]
    lines += ["  assign Ok = Ret & ~Exception;", f"  assign MisaM = {misa('M')};", "  assign XIn[0] = '0;", "  assign XOut[0] = '0;"]
    # Same: no register but x1-x31 changes
    lines += ["  assign Same = " + " & ".join(["1'b1"] + [f"(o_{n} == in_{n})" for n in other]) + ";"]
    if "PC" in kinds:
        lines += ["  assign PC = in_PC;"]
    else:
        lines += ["  (* anyseq *) logic [63:0] AnyPC;", "  assign PC = AnyPC;"]
    for i in range(1, 32):
        lines += [f"  assign XIn[{i}] = in_x{i};", f"  assign XOut[{i}] = o_x{i};"]
lines.append("endmodule")
(out / "spec.sv").write_text(text + "\n" + "\n".join(lines) + "\n")
print(f"wrap.py: {len(kinds)} registers read or written, {len(written)} written, other than x1-x31: {' '.join(other) or 'none'}")
