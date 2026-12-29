#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
"""Prove each assertion of a combinational design with its own query.

Usage: sweep.py <design.smt2> [-j jobs] [-a regex] [-t seconds] [-k regex of assertions] [-s bitwuzla|cvc5|yices] [-w wire regex]... [-o result file]

For a design whose assertions are together too hard for one query.  Each query takes all assumptions, and asks whether one assertion can fail.
It prints a line for each assertion that is not proved, and "PASS <n> assertions" only if every selected one is.
Assertions inside the Sail model, which have no name of their own, are taken 500 at a time.
-a names assertions that are proved from all the others with a name.  That is sound because all of them have to pass, and the others do not use these.
--cover asks for each cover instead whether the assumptions allow it, and prints a line for each one that they do not.
-w puts the values of the matching wires of a counterexample into the result file.
"""

import argparse
import re
import subprocess
import sys
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor, as_completed

SOLVERS = {"bitwuzla": ["bitwuzla", "-m"], "cvc5": ["cvc5", "--produce-models"], "yices": ["yices-smt2"]}
ap = argparse.ArgumentParser()
ap.add_argument("smt2")
ap.add_argument("-j", type=int, default=1)
ap.add_argument("-t", type=int, default=3600)
ap.add_argument("-k", default=".")
ap.add_argument("-a", default="^$")
ap.add_argument("-s", default="bitwuzla", choices=SOLVERS)
ap.add_argument("-w", action="append", default=[])
ap.add_argument("-o", default="/dev/null")
ap.add_argument("--cover", action="store_true", help="covers instead of assertions")
ap.add_argument("-d", default="^$", help="do without the assumptions with these names")
ap.add_argument("--first", action="store_true", help="stop after the first counterexample")
args = ap.parse_args()

text = open(args.smt2).read()
top = re.search(r"^; yosys-smt2-topmod (\S+)", text, re.M).group(1)
goals = [(int(i), n) for i, n in re.findall(r"^; yosys-smt2-assert (\d+) (\S+)", text, re.M)]
if not goals or len(goals) != len(re.findall(rf"^\(define-fun \|{top}_a \d+\|", text, re.M)):
    sys.exit("sweep.py: cannot read the list of assertions")
if re.search(r"^; yosys-smt2-(register|memory|cell) ", text, re.M):
    sys.exit("sweep.py: the design is not one combinational module")
named = [g for g in goals if not g[1].startswith("$")]
inner = [i for i, name in goals if name.startswith("$")]
goals = [([i], name) for i, name in named] + [(inner[n : n + 500], f"sail_{n // 500}") for n in range(0, len(inner), 500)]
if args.cover:
    goals = [([int(i)], n) for i, n in re.findall(r"^; yosys-smt2-cover (\d+) (\S+)", text, re.M)]
goals = [g for g in goals if re.search(args.k, g[1])]
if not goals:
    sys.exit("FAIL there is nothing to ask")
kind = f"{top}_c" if args.cover else f"{top}_a"
good = "sat" if args.cover else "unsat"
assumed = re.findall(r"^; yosys-smt2-assume (\d+) (\S+)", text, re.M)
kept = [f"{top}_u {i}" for i, n in assumed if not re.search(args.d, n)]
if args.d != "^$" and len(kept) == len(assumed):
    sys.exit("sweep.py: no assumption has this name")
size = sum(len(g[0]) for g in goals)
wires = [w for w in re.findall(r"^; yosys-smt2-wire (\S+) \d+", text, re.M) if any(re.search(p, w) for p in args.w)]


def constant(line: str) -> str:
    """One line of the file, with constants instead of functions of the state."""
    line = re.sub(rf"\(\|({top}[^|]*)\| state\)", r"|\1|", line)
    line = re.sub(rf"^\(define-fun \|({top}[^|]*)\| \(\(state \|{top}_s\|\)\)", r"(define-fun |\1| ()", line)
    return re.sub(rf"^\(declare-fun \|({top}[^|]*)\| \(\|{top}_s\|\)", r"(declare-fun |\1| ()", line)


lines = [x for x in text.split("\n") if x and not x.startswith((";", "(declare-sort", f"(define-fun |{top}_t|"))]
lines = [x for x in lines if not re.match(rf"\(declare-fun \|{top}_is\|", x)]
lines = [constant(x) for x in re.split(r"\n(?=\()", "\n".join(re.sub(r" ; .*", "", x) for x in lines))]
if any(re.search(r"\bstate\b", re.sub(r"\|[^|]*\||;.*", "", x)) for x in lines):
    sys.exit("sweep.py: a use of the state is left")
where = {}
uses = []
for i, line in enumerate(lines):
    names = re.findall(r"\|([^|]*)\|", line)
    if not re.match(r"\((define|declare)-fun \|", line) or names[0] in where:
        sys.exit("sweep.py: cannot read the definitions")
    where[names[0]] = i
    uses.append(names[1:])


def cone(roots: list[str]) -> str:
    """The definitions that the roots need, in their order."""
    needed = set()
    todo = [where[x] for x in roots]
    while todo:
        i = todo.pop()
        if i not in needed:
            needed.add(i)
            todo += [where[x] for x in uses[i]]
    return "\n".join(lines[i] for i in sorted(needed)) + "\n"



def run(goal: tuple[list[int], str]) -> tuple[str, str, float]:
    numbers, name = goal
    start = time.time()
    true = [f"{top}_h", *(kept if args.d != "^$" else [f"{top}_u"])]
    if re.search(args.a, name):
        true += [f"{top}_a {i}" for i, other in named if not re.search(args.a, other)]
    body = "(set-logic QF_BV)\n" + cone(true + [f"{kind} {i}" for i in numbers] + [f"{top}_n {w}" for w in wires])
    body += "".join(f"(assert |{x}|)\n" for x in true)
    if numbers and args.cover:
        body += f"(assert |{kind} {numbers[0]}|)\n"
    elif numbers:
        body += "(assert (not (and true " + " ".join(f"|{top}_a {i}|" for i in numbers) + ")))\n"
    body += "(check-sat)\n"
    if wires:
        body += "(get-value (" + " ".join(f"|{top}_n {w}|" for w in wires) + "))\n"
    with tempfile.NamedTemporaryFile("w", suffix=".smt2") as f:
        f.write(body)
        f.flush()
        try:
            out = subprocess.run([*SOLVERS[args.s], f.name], capture_output=True, text=True, timeout=args.t).stdout
        except subprocess.TimeoutExpired:
            out = "timeout"
    status = out.split("\n", 1)[0].strip()
    if status == "sat" and numbers:
        for wire, value in zip(wires, re.findall(r"\s(#b[01]+|true|false)\)", out)):
            value = hex(int(value[2:], 2)) if value[0] == "#" else value
            results.write(f"  {name} {wire} {value}\n")
    return name, status if status in ("sat", "unsat", "timeout") else "error", time.time() - start


with open(args.o, "w") as results, ThreadPoolExecutor(args.j) as pool:
    # assumptions that contradict each other would prove everything
    if run(([], "assumptions"))[1] != "sat":
        sys.exit("FAIL the assumptions are not shown to be satisfiable")
    done = []
    for job in as_completed([pool.submit(run, g) for g in goals]):
        done.append(job.result())
        results.write("{} {} {:.1f}\n".format(*done[-1]))
        results.flush()
        if args.first and done[-1][1] == "sat":
            pool.shutdown(wait=False, cancel_futures=True)
            break
bad = [r for r in done if r[1] != good]
for name, status, seconds in bad:
    print(f"{'FAIL' if status in ('sat', 'unsat') else 'OPEN'} {name} {status} {seconds:.0f} s")
print(f"PASS {size} {'covers' if args.cover else 'assertions'}" if not bad else f"{len(done) - len(bad)} of {len(done)} queries hold")
sys.exit(bool(bad))
