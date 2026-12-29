#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
"""For each model that a proof runs beside the RTL: does that proof fix every output, in every cycle?

Usage: outputs.py --steps | outputs.py <dirs.txt> <outputs.txt> <work directory>

A line of outputs.txt:  <proof> <design.smt2> <module> <instance of the RTL> <instance of the model> <output or *> [when <condition>]
The outputs come from the RTL's text, so none can be forgotten.  For each one z3 looks for a cycle in which all assumptions and all assertions of the
design hold and the model's output is not the RTL's.  There must be none.  With "when", there must be none under the condition, and there has to be
one without it: so the file shows exactly where a model gives something else.  A condition is SMT text, and {x} is the wire x.
certificate.py asks CaDiCaL the same about the .il file beside the .smt2 file.
"""

import re
import subprocess
import sys
from pathlib import Path

from certificate import certify
from collect import table

here = Path(__file__).resolve().parent
ports = {}
for f in (here.parents[2] / "src").rglob("*.sv"):
    text = re.sub(r"//.*", "", f.read_text(errors="replace"))
    for name, body in re.findall(r"\bmodule\s+(\w+)(.*?)\)\s*;", text, re.S):
        ports[name] = []
        for part in re.split(r"\b(?=input\b|output\b)", body):
            if part.startswith("output"):
                ports[name] += re.findall(r"\w+", re.sub(r"\boutput\b|\blogic\b|\bvar\b|\[[^\]]*\]", " ", part))


def lines(path):
    for line in Path(path).read_text().splitlines():
        if line.strip() and not line.startswith("#"):
            left, _, condition = line.partition(" when ")
            yield (*left.split(), condition.strip())


def step_names(path):
    """one name for each line; the design is in it if two lines would have the same name"""
    rows = list(lines(path))
    short = [f"outputs: {proof} {module} {model}: {output}{' when ' + condition if condition else ''}" for proof, _, module, _, model, output, condition in rows]
    return [s if short.count(s) == 1 else s.replace("outputs: ", f"outputs: {row[1].removesuffix('.smt2')}, ", 1) for s, row in zip(short, rows)]


if sys.argv[1] == "--steps":
    print(*(f"{c}{s}" for s in step_names(here / "outputs.txt") for c in ("", "certificate ")), sep="\n")
    sys.exit()
rows = table(sys.argv[1])
work = Path(sys.argv[3])
work.mkdir(parents=True, exist_ok=True)
bad = 0
names = step_names(sys.argv[2])
listed = {}
for proof, name, module, _, model, output, condition in lines(sys.argv[2]):
    if output != "*":
        listed.setdefault((proof, name, module, model), set()).add(output)
for number, (proof, name, module, rtl, model, output, condition) in enumerate(lines(sys.argv[2])):
    step = names[number]
    paths = [root / name for p, root, _ in rows if p == proof and (root / name).is_file() and f" {model}." in (root / name).read_text(errors="replace")]
    if not paths:
        print(f"FAIL {step}: no design {name}")
        bad = 1
        continue
    design = paths[0].read_text(errors="replace")
    top = re.search(r"^; yosys-smt2-topmod (\S+)", design, re.M)[1]
    wires = set(re.findall(rf"^\(define-fun \|{top}_n ([^|]*)\|", design, re.M))
    # an output with a line of its own is not in the line with *
    wanted = [output] if output != "*" else [x for x in ports[module] if x not in listed.get((proof, name, module, model), ())]
    missing = [w for x in wanted for w in (f"{rtl}.{x}", f"{model}.{x}") if w not in wires]
    if missing or not wanted:
        print(f"FAIL {step}: no wire {' '.join(missing)}")
        bad = 1
        continue

    def solve(text, number=number, top=top, design=design):
        query = work / f"{number}.smt2"
        expand = re.sub(r"\{([^}]*)\}", lambda m: f"(|{top}_n {m[1]}| s)", text)
        query.write_text(f"{design}\n(declare-const s |{top}_s|)\n(assert (and (|{top}_a| s) (|{top}_u| s)))\n(assert {expand})\n(check-sat)\n")
        run = subprocess.run(["timeout", "900", "z3", query], capture_output=True, text=True, check=False)
        return run.stdout.strip() or "timeout"

    each = {x: f"(not (= {{{rtl}.{x}}} {{{model}.{x}}}))" for x in wanted}
    differ = f"(or {' '.join(each.values())})"
    answer = solve(f"(and {condition or 'true'} {differ})")
    also = solve(differ) if condition and answer == "unsat" else "sat"
    if answer == "unsat" and also == "sat":
        print(f"PASS {step}\n  {' '.join(wanted)}", flush=True)
    else:
        wrong = [x for x in wanted if solve(f"(and {condition or 'true'} {each[x]})") != "unsat"] if answer != "unsat" else []
        print(f"FAIL {step}: {answer}/{also}: {' '.join(wrong)}", flush=True)
        bad = 1
    forms = [f"no:(and {condition or 'true'} {differ})", f"some:{differ if condition else 'true'}"]
    if not certify(step, work / f"cert/{number}", paths[0].with_suffix(".il"), forms):
        bad = 1
sys.exit(bad)
