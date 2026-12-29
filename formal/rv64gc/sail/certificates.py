#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
"""A certificate for each assertion of a combinational design: CaDiCaL writes a proof, and cake_lpr checks it.

Usage: certificates.py <directory> [-j jobs] [-t seconds] [-k regex] [-x regex] [-a regex] [-o result file]

The directory holds gates.aag, the gates of design.il after bound.py, gates.map, which has the names of its assertions,
and gates.names, the names of the assertions of design.il.
Each CNF has the gates that one assertion or an assumption needs, all assumptions, and the claim that the assertion fails.
-a names assertions that are proved from all the others with a name, as in sweep.py.  Assertions without a name are taken 250 at a time, as sail_<n>.
The result file has a line "unnamed checked" if there are some, and all of them have a certificate.
-x names assertions that are left out.  They are listed as "none".  -d names assumptions to do without.
Prints "CHECKED <n> assertions" only if every selected one has a certificate.  --formula <name> <file> only writes one CNF.
"""

import argparse
import json
import os
import re
import subprocess
import sys
import time
from array import array
from concurrent.futures import ThreadPoolExecutor, as_completed

HEAPS = 4000, 7000                                                        # MB for cake_lpr; a proof of 2.5 GB needs the second
ap = argparse.ArgumentParser()
ap.add_argument("dir")
ap.add_argument("-j", type=int, default=1)
ap.add_argument("-t", type=int, default=3600)
ap.add_argument("-k", default=".")
ap.add_argument("-x", default="^$")
ap.add_argument("-a", default="^$")
ap.add_argument("-d", default="^$")
ap.add_argument("-o", default="/dev/null")
ap.add_argument("--formula", nargs=2)
args = ap.parse_args()

with open(f"{args.dir}/gates.aag") as file:
    head = file.readline().split()
    if head[0] != "aag": sys.exit("certificates.py: not an ASCII AIGER file")
    maxvar, inputs, latches, outputs, ands, bads, constraints, justice, fairness = [int(x) for x in head[1:]] + [0] * (10 - len(head))
    if latches or justice or fairness: sys.exit("certificates.py: the design is not combinational")
    for _ in range(inputs + outputs): file.readline()
    bad = [int(file.readline()) for _ in range(bads)]
    constraint = [int(file.readline()) for _ in range(constraints)]
    left, right = array("i", [-1]) * (maxvar + 1), array("i", [-1]) * (maxvar + 1)
    for _ in range(ands):
        o, a, b = map(int, file.readline().split())
        if o % 2 or left[o >> 1] != -1: sys.exit("certificates.py: a gate has two drivers")
        left[o >> 1], right[o >> 1] = a, b
names = json.load(open(f"{args.dir}/gates.map"))
symbols, assumed = ([path[-1].lstrip("\\") for path in names[kind]] for kind in ("asserts", "assumes"))
if len(bad) != len(symbols) or len(constraint) != len(assumed): sys.exit("certificates.py: an assertion or an assumption has no name")
kept = [c for c, n in zip(constraint, assumed) if not re.search(args.d, n)]
if args.d != "^$" and len(kept) == len(constraint): sys.exit("certificates.py: no assumption has this name")
constraint = kept

named, inner = {}, []
for b, name in zip(bad, symbols):
    if "$" in name: inner.append(b)                                       # inside the Sail model
    elif name in named: sys.exit(f"certificates.py: two assertions are called {name}")
    else: named[name] = b
listed = [n.split("/")[-1].lstrip("\\") for n in open(f"{args.dir}/gates.names").read().split()]
wanted = {n for n in listed if "$" not in n}
if set(named) - wanted: sys.exit("certificates.py: gates.names lacks " + " ".join(sorted(set(named) - wanted)))
constant = sorted(wanted - set(named))                                    # Yosys found that they are true
goals = {n: [b] for n, b in named.items()}
for n in range(0, len(inner), 250): goals[f"sail_{n // 250}"] = inner[n : n + 250]


def lit(x):
    """AIGER literal to CNF literal.  Variable 1 is true, and AIGER variable v is variable v + 1."""
    if x < 2: return 1 if x else -1
    return -(x // 2 + 1) if x % 2 else x // 2 + 1


def formula(name, path):
    roots = constraint + goals[name]
    others = []
    if re.search(args.a, name): others = [b for n, b in named.items() if not re.search(args.a, n)]
    todo, needed = [x >> 1 for x in roots + others], bytearray(maxvar + 1)
    while todo:
        x = todo.pop()
        if left[x] != -1 and not needed[x]:
            needed[x] = 1
            todo += [left[x] >> 1, right[x] >> 1]
    units = [1] + [lit(c) for c in constraint] + [-lit(b) for b in others]
    with open(path, "w") as out:
        out.write(f"p cnf {maxvar + 1} {3 * sum(needed) + len(units) + 1}\n")
        for v in range(maxvar + 1):
            if needed[v]:
                o, a, b = v + 1, lit(left[v]), lit(right[v])
                out.write(f"-{o} {a} 0\n-{o} {b} 0\n{o} {-a} {-b} 0\n")
        out.writelines(f"{u} 0\n" for u in units)
        out.write(" ".join(str(lit(b)) for b in goals[name]) + " 0\n")


def run(name):
    start = time.time()
    base = f"{args.dir}/gates.{name}"
    try:
        formula(name, base + ".cnf")
        code = subprocess.run(["cadical", "-q", "--lrat", "--no-binary", base + ".cnf", base + ".lrat"], capture_output=True, timeout=args.t).returncode
        if code != 20: return name, "sat" if code == 10 else f"cadical_{code}", time.time() - start
        for heap in HEAPS:
            check = subprocess.run(["cake_lpr", f"--CML_HEAP_SIZE={heap}", base + ".cnf", base + ".lrat"], capture_output=True, text=True, timeout=args.t)
            if "s VERIFIED UNSAT" in check.stdout.split("\n"): return name, "checked", time.time() - start
            if "heap space exhausted" not in check.stdout + check.stderr: break
        with open(base + ".check", "w") as file: file.write(f"exit {check.returncode}\n{check.stdout[-2000:]}\n{check.stderr[-2000:]}\n")
        return name, "rejected", time.time() - start
    except subprocess.TimeoutExpired:
        return name, "timeout", time.time() - start
    finally:
        for end in (".cnf", ".lrat"):
            if os.path.exists(base + end): os.remove(base + end)


if args.formula:
    formula(*args.formula)
    sys.exit(0)
chosen = [n for n in goals if re.search(args.k, n) and not re.search(args.x, n)]
if not chosen: sys.exit("FAIL there is nothing to prove")
with open(args.o, "w") as results, ThreadPoolExecutor(args.j) as pool:
    for n in constant: results.write(f"{n} constant 0\n")
    for n in goals:
        if n not in chosen: results.write(f"{n} none 0\n")
    done = []
    for job in as_completed([pool.submit(run, n) for n in chosen]):
        done.append(job.result())
        results.write("{} {} {:.0f}\n".format(*done[-1]))
        results.flush()
    checked = {n for n, status, _ in done if status == "checked"}
    if inner and all(n in checked for n in goals if re.fullmatch(r"sail_\d+", n)): results.write("unnamed checked 0\n")
    if not inner and any("$" in n for n in listed): results.write("unnamed constant 0\n")
bad = [r for r in done if r[1] != "checked"]
for name, status, seconds in bad: print(f"{'FAIL' if status in ('sat', 'rejected') else 'OPEN'} {name} {status} {seconds:.0f} s")
print(f"CHECKED {len(done)} assertions" if not bad else f"{len(done) - len(bad)} of {len(done)} assertions have a certificate")
sys.exit(bool(bad))
