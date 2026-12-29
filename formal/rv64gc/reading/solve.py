"""solve.py: show that no "differ" output of pair.py can be 1, one signal after another

usage: solve.py <prefix> <seconds for each solver run> <jobs> [[--not] <part of a signal name>...]

cadical looks for an assignment; if there is none, cake_lpr checks its proof.  Prints one line for each signal.
SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
"""

import os
import re
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

prefix, limit, jobs, *parts = sys.argv[1:]
others = parts[:1] == ["--not"]  # all signals but those
chosen = lambda name: not parts or any(p in name for p in parts) != others  # noqa: E731
with open(prefix + ".aag") as f:
    _, m, n, _, o, a = f.readline().split()
    n, o, a = int(n), int(o), int(a)
    for _ in range(n):
        f.readline()
    outs = [int(f.readline()) for _ in range(o)]
    gate = {}
    for _ in range(a):
        x, p, q = map(int, f.readline().split())
        gate[x >> 1] = (p, q)
    inputs = [f.readline().split(" ", 1)[1].strip() for _ in range(n)]
names = open(prefix + ".map").read().splitlines()
signals = {}
for k, name in enumerate(names):
    signal, bit = re.fullmatch(r"(.*)\[(\d+)\]", name).groups()
    # the register file, a word at a time
    signals.setdefault(signal + (f" word {int(bit) // 64}" if signal.endswith("rf") else ""), []).append((name, outs[3 * k]))


def solve(item):
    signal, bits = item
    bits = [(b, x) for b, x in bits if x != 0]
    if not bits:
        return signal, "SAME", "", 0
    cone, todo = set(), [x >> 1 for _, x in bits]
    while todo:
        g = todo.pop()
        if g not in cone:
            cone.add(g)
            todo += [x >> 1 for x in gate.get(g, ())]
    number = {g: k + 1 for k, g in enumerate(sorted(cone))}
    lit = lambda x: -number[x >> 1] if x & 1 else number[x >> 1]  # noqa: E731
    clauses = [[lit(x) for _, x in bits]]
    for g in cone:
        if g == 0:
            clauses.append([-number[0]])
        elif g in gate:
            p, q = gate[g]
            clauses += [[-number[g], lit(p)], [-number[g], lit(q)], [number[g], -lit(p), -lit(q)]]
    base = f"{prefix}.{re.sub('[^A-Za-z0-9]+', '_', signal)}"
    with open(base + ".cnf", "w") as f:
        f.write(f"p cnf {len(cone)} {len(clauses)}\n" + "".join(" ".join(map(str, c)) + " 0\n" for c in clauses))
    run = subprocess.run(["cadical", "-q", "-t", limit, "--lrat", "--no-binary", base + ".cnf", base + ".lrat"], capture_output=True, text=True)
    answer, note = "UNFINISHED", f"{limit} s"
    if run.returncode == 10:
        true = {int(x) for line in run.stdout.splitlines() if line.startswith("v ") for x in line.split()[1:]}
        answer = "DIFFERENT"
        note = " ".join(b for b, x in bits if lit(x) in true)
        with open(base + ".example", "w") as f:
            f.writelines(f"{name}\n" for k, name in enumerate(inputs) if number.get(k + 1) in true)
    elif run.returncode == 20:
        check = subprocess.run(["cake_lpr", base + ".cnf", base + ".lrat"], capture_output=True, text=True)
        answer, note = ("EQUAL", "") if "s VERIFIED UNSAT" in check.stdout else ("UNFINISHED", "the certificate was not accepted")
    for end in (".lrat", ".cnf"):
        if os.path.exists(base + end):
            os.remove(base + end)
    return signal, answer, note, len(clauses)


bad = 0
with ThreadPoolExecutor(int(jobs)) as pool:
    for signal, answer, note, size in pool.map(solve, [s for s in signals.items() if chosen(s[0])]):
        print(f"{answer} {signal} ({len(signals[signal])} bits, {size} clauses) {note}", flush=True)
        bad |= answer not in ("SAME", "EQUAL")
sys.exit(bad)
