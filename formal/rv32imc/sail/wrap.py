#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
"""Make the SystemVerilog that Sail generates readable by yosys-slang.

Usage: wrap.py <generated wallyspec.sv> <directory> <Sail SystemVerilog library>

Makes the repairs that ../../common/sail_sv.py explains, and then more changes:
  - every register starts with an arbitrary value instead of Sail's initial one, which reset code overwrites later, except
    the few that only the configuration sets
  - a function that returns an undefined value of an enumeration has no driver, so the value is arbitrary
  - messages are not printed
  - modules use the values of the global constants instead of references into sail_toplevel, so that Yosys can read each module
    once.  Yosys computes the values here from the setup modules, which it also does if they stay in sail_toplevel.
  - every module is read once, and build in lib.sh then connects the instances
  - the registers before and after the step are ports of sail_toplevel; sail_state.svh declares signals for them, and
    sail_same, which is 1 if no register but x1-x31 and nextPC changes
"""

import json
import pathlib
import re
import subprocess
import sys

sys.path.append(str(pathlib.Path(__file__).resolve().parents[2] / "common"))
from sail_sv import repair

out = pathlib.Path(sys.argv[2])
text = repair(pathlib.Path(sys.argv[1]).read_text())

CONSTANT = ("htif_tohost_base", "pma_regions", "mvendorid", "marchid", "mimpid", "mhartid", "mconfigptr")


def free(match: re.Match[str]) -> str:
    return match.group(0) if match.group(1) in CONSTANT else ""


text = re.sub(r"(?m)^ +sail_setup_reg_(\w+) reg_init_\d+\(in_\w+\);\n", free, text)
text = re.sub(r"(?s)(\nmodule undefined_\w+\([^;]*\);\n)(?:(?!endmodule).)*internal_pick(?:(?!endmodule).)*endmodule", r"\1endmodule", text)
text = re.sub(r"\((\w+), (sail_stdout_\d+)\) = print_endline\(\w+, (sail_stdout_\d+)\);", r"\1 = SAIL_UNIT; \2 = \3;", text)
if "internal_pick" in text or "print_endline(" in text:
    sys.exit("wrap.py: unexpected internal_pick")

# Compute the global constants: keep only their setup in the top level
start = text.index("\nmodule sail_toplevel(")
top = text[start : text.index("\nendmodule", start)]
names = re.findall(r"(?m)^ +(\w+) = \1_1;$", top)
types = {name: kind for kind, name in re.findall(r"(?m)^ +(\S[^;()]*) (\w+);$", top)}
copies = "\n".join(f"  {types[name]} {name}, {name}_1;\n  assign {name} = {name}_1;" for name in names)
outputs = ", ".join(f"output {types[name]} O_{name}" for name in names)
assigns = "\n".join(f"  assign O_{name} = sail_globals.{name};" for name in names)
setup = "\n".join(re.findall(r"(?m)^ +sail_setup_let_\d+ \w+\(\);$", top))
(out / "constants.sv").write_text(text[:start] + f"\nmodule sail_constants;\n{copies}\n{setup}\nendmodule\nmodule constants ({outputs});\n  sail_constants sail_globals();\n{assigns}\nendmodule\n")
script = f"read_slang --top constants -I {out} -I {sys.argv[3]} {out}/constants.sv; proc; flatten; opt -full; select -assert-none t:$check t:$assert; write_json {out}/constants.json"
subprocess.run(["yosys", "-q", "-m", "slang", "-p", script], check=True)
nets = json.loads((out / "constants.json").read_text())["modules"]["constants"]["netnames"]
used = set(re.findall(r"\bsail_globals\.(\w+)", text))
params = []
for name in names:
    if name not in used:
        continue
    bits = nets[f"O_{name}"]["bits"][::-1]
    if any(isinstance(bit, int) for bit in bits):
        sys.exit(f"wrap.py: {name} is not constant")
    size, value = len(bits), "".join(bits)
    cast = "" if types[name].startswith(("bit", "logic")) else types[name] + "'"
    params.append(f"localparam {types[name]} C_{name} = {cast}({size}'b{value});")
text = re.sub(r"\bsail_globals\.(\w+)", lambda m: m.group(0) if m.group(1) not in names else "C_" + m.group(1), text)
first = text.index("\nmodule ")
text = text[:first] + "\n" + "\n".join(params) + "\n" + text[first:]
text = re.sub(r"(?m)^ +sail_setup_let_\d+ \w+\(\);\n", "", text)
for name in names:
    text = re.sub(rf"(?m)^ +(\S[^;()=]* {name}(_1)?|{name} = {name}_1);\n", "", text)

# Make the registers before and after the step ports.  Yosys cannot keep the modules if there are references into them.
start = text.index("\nmodule sail_toplevel(")
end = text.index("\nendmodule", start)
top = text[start:end]
STATE = r"(?m)^ +(\w[^;()=]*) ((?:in|out)_\w+|sail_have_exception)( \[\d+\])?;\n"
state = [r for r in re.findall(STATE, top) if r[0] != "sail_memory_writes"]
top = re.sub(STATE, lambda m: m.group(0) if m.group(1) == "sail_memory_writes" else "", top)
ports = "".join(f",\n    output {kind} {name}{size}" for kind, name, size in state)
top = top.replace("\n);", ports + "\n);", 1)
text = text[:start] + top + text[end:]

# An instance of module m is an instance of the empty module m__box, which build in lib.sh connects to m after Yosys has read every module.
INSTANCE = r"(?m)^( +)(\w+)( inst_\w+\()"
modules = {match.group(1): match.group(0) for match in re.finditer(r"(?s)\nmodule (\w+)\(.*?\);\n", text)}
bodies = dict(re.findall(r"(?s)\nmodule (\w+)(.*?)\nendmodule", text))
used, todo = set(), ["sail_toplevel"]
while todo:  # only modules that sail_toplevel uses
    found = {name for _, name, _ in re.findall(INSTANCE, bodies[todo.pop()]) if name in modules} - used
    used |= found
    todo += found
used = sorted(used)
text = re.sub(INSTANCE, lambda m: m.expand(r"\1\2__box\3") if m.group(2) in used else m.group(0), text)
boxes = "".join("\n(* blackbox *)" + modules[name].replace(f"module {name}(", f"module {name}__box(", 1) + "endmodule\n" for name in used)
(out / "spec.sv").write_text(text + boxes)
(out / "tops").write_text("--best-effort-hierarchy " + " ".join(f"--top {name}" for name in used) + "\n")
names = {name for _, name, _ in state}
kept = [n[4:] for n in sorted(names) if re.fullmatch(r"out_(?!x\d+$|nextPC$)\w+", n) and "in_" + n[4:] in names and not next(s for _, m, s in state if m == n)]
same = "logic sail_same;\nassign sail_same = " + " & ".join(f"(in_{n} == out_{n})" for n in kept) + ";\n"
declared = "".join(f"{kind} {name}{size};\n" for kind, name, size in state)
(out / "sail_state.svh").write_text("// The registers before the step (in_*) and after it (out_*)\n" + declared + same)
