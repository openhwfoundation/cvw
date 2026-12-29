#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
"""Check the modules that stand for RTL and give any value: every output bit has a free cell of its own, new in every cycle.

Usage: any.py --steps | any.py <dirs.txt> <work directory>

Such a module needs no proof beside the RTL.  LIST has the file, the module, and the outputs that are not free, with the step that is about them.
"""

import json
import re
import subprocess
import sys
from pathlib import Path

from collect import table

LIST = [
    ("units", "mdu_equiv.sv", "mul", {}),
    ("units", "regfile_any.sv", "regfile", {}),
    ("units", "fregfile_any.sv", "fregfile", {}),
    ("fpu", "regfile_any.sv", "regfile", {}),
    ("fpu", "fregfile_free.sv", "fregfile", {}),
    ("fpu", "fma_any.sv", "fma", {}),
    ("mmu", "bpred_any.sv", "bpred", {"BPRedirectD"}),
    ("sail", "pmp_free.sv", "pmp_perm", {}),
]
steps = [f"any value: {proof} {name} {module}" + (" but " + " ".join(fixed) if fixed else "") for proof, name, module, fixed in LIST]
if sys.argv[1] == "--steps":
    print(*steps, sep="\n")
    sys.exit()
root = Path(__file__).resolve().parents[3]
source = {}
for proof, _, where in table(sys.argv[1]):
    source.setdefault(proof, where)
work = Path(sys.argv[2]).resolve()
work.mkdir(parents=True, exist_ok=True)
bad = 0
for step, (proof, name, module, fixed) in zip(steps, LIST):
    text = re.sub(r"//.*", "", (source[proof] / name).read_text())
    head = re.search(rf"^module {module}\b(.*?)^\);", text, re.S | re.M)[1]
    ports = head[head.index("\n") :]  # the parameters are on the first line
    names = re.findall(r"parameter(?: cvw_t)? (\w+)|, *(\w+)", head[: head.index("\n")])
    given = ", ".join(f".{a or b}({ {'P': 'P', 'XLEN': '64', 'FLEN': '64', 'E_SUPPORTED': '0', 'LATCH_BASED': '0'}[a or b] })" for a, b in names)
    log = work / f"{proof}.{name}.log"
    wrapper, out = work / f"{proof}.{name}", work / f"{proof}.{name}.json"
    wrapper.write_text(f"""`include "config.vh"
import cvw::*;
`include "parameter-defs.vh"
module free_outputs ({re.sub(r"XLEN|FLEN", "64", ports.replace("P.XLEN", "64").replace("P.FLEN", "64"))}
);
  {module} #({given}) dut(.*);
endmodule
""")
    # undriven wires become free cells here in the same way as in the build scripts
    run = subprocess.run(
        [
            "yosys",
            "-q",
            "-p",
            f"plugin -i slang; read_slang --top free_outputs -I {root}/config/rv64gc -I {root}/config/shared {root}/src/cvw.sv {root}/formal/rv32imc/core/any.sv "
            f"{source[proof] / name} {wrapper}; hierarchy -check -top free_outputs; setundef -undriven -anyseq; prep -top free_outputs -flatten; setundef -undriven -anyseq; opt_clean; write_json {out}",
        ],
        capture_output=True,
        text=True,
        check=False,
    )
    log.write_text(run.stdout + run.stderr)
    if run.returncode:
        print(f"FAIL {step}: see {log}")
        bad = 1
        continue
    design = json.load(open(out))["modules"]["free_outputs"]
    free = {b for c in design["cells"].values() if c["type"] == "$anyseq" for b in c["connections"]["Y"]}
    bits = [(p, b) for p, x in design["ports"].items() if x["direction"] == "output" for b in x["bits"]]
    wrong = {p for p, b in bits if b not in free}
    if wrong != set(fixed) or len({b for p, b in bits if p not in fixed}) != len([b for p, b in bits if p not in fixed]):
        print(f"FAIL {step}: not free: {wrong}")
        bad = 1
    else:
        print(f"PASS {step}\n  {len(bits)} bits")
sys.exit(bad)
