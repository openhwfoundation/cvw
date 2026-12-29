#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
"""One-step induction with each assertion as its own query.

Usage: induct.py <refine.smt2> [-j jobs] [-t seconds] [-k goal regex] [-o result file] [-w wire regex]...

Every query assumes all assertions in cycle 0 and all assumptions in cycles 0 and 1, and asks whether the one assertion can fail in
cycle 1.  It prints a line for each assertion that is not proved, and 'PASS <n>' only if every selected one is.
With -r, only the steps with reset = 1 in cycle 0 or 1, for a build with FREE_IN_RESET=1.
With -w, the values of the matching wires in both cycles go to the result file for each failure.
"""

import argparse
import re
import subprocess
import sys
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor, as_completed

ap = argparse.ArgumentParser()
ap.add_argument("smt2")
ap.add_argument("-j", type=int, default=4)
ap.add_argument("-t", type=int, default=600)
ap.add_argument("-k", default=".")
ap.add_argument("-o", default="")
ap.add_argument("-w", action="append", default=[])
ap.add_argument("-r", action="store_true")
args = ap.parse_args()

text = open(args.smt2).read()
top = re.search(r"^; yosys-smt2-topmod (\S+)", text, re.M).group(1)
goals = [(int(i), n) for i, n in re.findall(r"^; yosys-smt2-assert (\d+) (\S+)", text, re.M)]
if len(goals) != len(re.findall(rf"^\(define-fun \|{top}_a \d+\|", text, re.M)) or not goals:
    sys.exit("induct.py: cannot read the list of assertions")
picked = [g for g in goals if re.search(args.k, g[1])]
wires = [w for w, _ in re.findall(r"^; yosys-smt2-wire (\S+) (\d+)", text, re.M) if any(re.search(p, w) for p in args.w)]


def instance(line: str, this: int) -> str:
    """The copy of one line of the SMT-LIB file for cycle this, with constants in place of functions of the state."""
    line = re.sub(rf"\(\|({top}[^|]*)\| state\)", rf"|\1@{this}|", line)
    line = re.sub(rf"\(\|({top}[^|]*)\| next_state\)", rf"|\1@{this + 1}|", line)
    line = re.sub(rf"^\(define-fun \|({top}[^|]*)\| \((?:\((?:next_)?state \|{top}_s\|\) ?)+\)", rf"(define-fun |\1@{this}| ()", line)
    return re.sub(rf"^\(declare-fun \|({top}[^|]*)\| \(\|{top}_s\|\)", rf"(declare-fun |\1@{this}| ()", line)


lines = [x for x in text.split("\n") if x and not x.startswith(";") and not x.startswith("(declare-sort")]
trans = next(i for i, x in enumerate(lines) if x.startswith(f"(define-fun |{top}_t|"))
if any(x.startswith("(define-fun") for x in lines[trans + 1 :]):
    sys.exit("induct.py: the transition relation is not the last definition")
# X.UfRes is the value of one uninterpreted function of X.UfKey, the same for every X and both cycles
keys = re.findall(r"^; yosys-smt2-wire (\S+)\.UfKey (\d+)", text, re.M)
sizes = {w: re.search(rf"^; yosys-smt2-wire {re.escape(w)}\.UfRes (\d+)", text, re.M) for w, _ in keys}
if len({k for _, k in keys}) > 1 or not all(sizes.values()):
    sys.exit("induct.py: cannot read the uninterpreted function")
prelude = ("(set-logic QF_UFBV)\n" if keys else "(set-logic QF_BV)\n") + "\n".join(instance(x, 0) for x in lines[:trans]) + "\n" + "\n".join(instance(x, 1) for x in lines[:trans])
prelude += "\n" + "\n".join(instance(x, 0) for x in lines[trans:]) + "\n"
if keys:
    prelude += f"(declare-fun uf ((_ BitVec {keys[0][1]})) (_ BitVec {sizes[keys[0][0]].group(1)}))\n"
    prelude += "".join(f"(assert (= |{top}_n {w}.UfRes@{s}| (uf |{top}_n {w}.UfKey@{s}|)))\n" for w, _ in keys for s in (0, 1))
if "state)" in prelude:
    sys.exit("induct.py: a use of the state is left")
prelude += "".join(f"(assert |{top}_{x}|)\n" for x in ("h@0", "h@1", "u@0", "u@1", "a@0", "t@0"))

if args.r:
    prelude += f"(assert (or |{top}_n reset@0| |{top}_n reset@1|))\n"


def value(term: str) -> str:
    term = term.strip()
    return hex(int(term[2:], 2))[2:] if term.startswith("#b") else {"true": "1", "false": "0"}.get(term, term)


def run(goal: tuple[int, str]) -> tuple[str, str, float, str]:
    num, name = goal
    start = time.time()
    body = prelude + (f"(assert (not |{top}_a {num}@1|))\n" if num >= 0 else "") + "(check-sat)\n"
    if wires:
        body += "(get-value (" + " ".join(f"|{top}_n {w}@{s}|" for w in wires for s in (0, 1)) + "))\n"
    with tempfile.NamedTemporaryFile("w", suffix=".smt2") as f:
        f.write(body)
        f.flush()
        try:
            out = subprocess.run(["bitwuzla", "-m", f.name], capture_output=True, text=True, timeout=args.t).stdout
        except subprocess.TimeoutExpired:
            return name, "timeout", time.time() - start, ""
    status = out.split("\n", 1)[0].strip() or "error"
    values = [value(v) for v in re.findall(r"\s(#b[01]+|true|false)\)", out)] if status == "sat" else []
    table = "\n".join(f"  {w:44} {values[2 * i]:>18} {values[2 * i + 1]:>18}" for i, w in enumerate(wires)) if len(values) == 2 * len(wires) else ""
    return name, status, time.time() - start, table


# A contradiction in the hypotheses would prove everything.
if run((-1, "hypotheses"))[1] != "sat":
    sys.exit("FAIL the hypotheses are not shown to be satisfiable")
results = []
with ThreadPoolExecutor(args.j) as pool, open(args.o or "/dev/null", "w") as f:
    for done in as_completed([pool.submit(run, g) for g in picked]):
        name, status, secs, table = done.result()
        results.append(done.result())
        f.write(f"{name} {status} {secs:.1f}\n" + (table + "\n" if table else ""))
        f.flush()
bad = [r for r in results if r[1] != "unsat"]
for name, status, secs, _ in bad:
    print(f"{'FAIL' if status == 'sat' else 'OPEN'} {name} {status} {secs:.1f}s")
print(f"solver time {sum(r[2] for r in results):.0f}s, slowest {max(results, key=lambda r: r[2])[0]} {max(r[2] for r in results):.0f}s")
print(f"PASS {len(results)} assertions" if not bad else f"{len(results) - len(bad)} of {len(results)} assertions hold")
sys.exit(bool(bad))
