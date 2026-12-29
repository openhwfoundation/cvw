"""signals.py: list the signals that both readings of the FPU are compared on

usage: signals.py <netlist.json> <top> > <signals.lsp>

Taken from yosys's netlist, so a register cannot be forgotten.  Kinds: in, out: ports; reg: registers;
cut: nets left free (the read ports of the register file and the product); stage: nets inside the logic where the comparison
is cut in two: they are shown equal, and what follows them may use that; probe: other nets that are shown equal.
SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
"""

import json
import sys

FMA = "fpu.fma."
STAGE = "fpu.fdivsqrt.fdivsqrtiter.iterations[%d].stage.fdivsqrtstage.%s"
CUT = ["fpu.fregfile.rd1", "fpu.fregfile.rd2", "fpu.fregfile.rd3", FMA + "mult.Pm"]
STAGES = [STAGE % (i, n) for i in range(4) for n in ("WS", "WC", "U", "UM", "udigit") if i > 0 or n == "udigit"]
STAGES += [FMA + n for n in ("Am", "ASticky", "KillProd", "InvA", "add.PreSum", "add.NegSum", "add.NegPreSum")]
STAGES += ["fpu.postprocess." + n for n in ("ShiftIn", "ShiftAmt", "Shifted", "CvtNegRes")]
PROBE = ["fpu.fregfile.we4", "fpu.fregfile.wd4", FMA + "mult.Xm", FMA + "mult.Ym"]

mod = json.load(open(sys.argv[1]))["modules"][sys.argv[2]]
nets = {n: x["bits"] for n, x in mod["netnames"].items()}
names = {}
for n, b in nets.items():
    names.setdefault(tuple(b), []).append(n)


def port(way):
    return [n for n, x in mod["ports"].items() if x["direction"] == way and n != "clk"]


def register(cell):
    found = names[tuple(cell["connections"]["Q"])]
    return next((n for n in found if n.endswith(".q")), found[0])


regs = [(register(c), len(c["connections"]["Q"])) for c in mod["cells"].values() if c["type"].endswith("ff")]
if sys.argv[2] == "fregfile":  # alone, and not cut
    CUT = STAGES = PROBE = []
    memory = [c["parameters"] for c in mod["cells"].values() if c["type"] == "$mem_v2"]
    regs = [(p["MEMID"].lstrip("\\"), int(p["SIZE"], 2) * int(p["WIDTH"], 2)) for p in memory]
print("; written by signals.py\n(defconst *signals* '(")
for n, width in regs:
    print(f'("reg" "{n}" {width})')
for kind, group in (("in", port("input")), ("cut", CUT), ("stage", STAGES), ("out", port("output")), ("probe", PROBE)):
    for n in group:
        print(f'("{kind}" "{n}" {len(nets[n])})')
print("))")
