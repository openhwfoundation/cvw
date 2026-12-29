#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
"""Check that the theorems named in the ledger do not need each other in a circle within one cycle.

Usage: order.py <dirs.txt> <ledger.txt> <order.txt>      exit 0 only if there is no circle

A theorem needs every assumption of its design, and every model that the design reads, in the same cycle, except what order.txt says that it needs only
for the last cycle.  An assumption or a model needs the theorems that the ledger names with <.  Inside one design the solver sees all theorems together:
the induction uses the others only for the last cycle.
The proofs of USERS have the models of the caches, and each proves the requirements for its own use.  So a cache theorem counts once for each,
with the requirements that this proof shows.
"""

import sys
from pathlib import Path

from collect import collect, fnmatchcase, glob, ledger, table, wanted

# cache_model.sv is the model of both caches, but these designs have only one
USERS = ("coreall", "mmu")
# why is about the same RTL, and up to the last cycle about the same runs.  So the requirements that coreall proves for the RTL hold in it too.  For the cycle in
# which an exclusion comes, order.sh proves them again
SAME_RUN = {"why": "coreall"}
ABSENT = {("ifu_walk", "dcache_refine"), ("lsu_walk", "icache_refine")}


def matches(name, patterns):
    return any(fnmatchcase(name, glob(p)) for p in patterns)


found, theorems, _, _, reads = collect(table(sys.argv[1]))
entries = ledger(sys.argv[2])
groups = []
for number, line in enumerate(Path(sys.argv[3]).read_text().splitlines(), 1):
    if line.strip() and not line.startswith("#"):
        head, later, _ = (x.split() for x in line.split(";"))
        if later[0] == "ALL":  # ALL patterns BUT names
            later, but = later[1 : later.index("BUT")], later[later.index("BUT") + 1 :]
            names = {n for p, t, n, kind in found if [p, t] == head[:2]}
            if set(but) - names:
                sys.exit(f"{sys.argv[3]}:{number}: {head[0]} {head[1]} has no {set(but) - names}")
            later = [n for n in names if matches(n, later) and n not in but]
        known = {n for p, t, n, kind in found if (p, t) == (head[0], head[1])} | {f for p, t, f in reads if (p, t) == (head[0], head[1])}
        for p in later:
            if not matches("", [p]) and not any(matches(n, [p.split(":")[0]]) for n in known):
                sys.exit(f"{sys.argv[3]}:{number}: {head[0]} {head[1]} has no {p}")
        for p in head[2:]:
            if not any(matches(x, [p]) for x in theorems[head[0], head[1]]):
                sys.exit(f"{sys.argv[3]}:{number}: {head[0]} {head[1]} proves no {p}")
        groups.append((head[0], head[1], tuple(head[2:]), tuple(later)))


def group(proof, top, theorem, user):
    """the groups that have this theorem; a pattern of the ledger can stand for theorems of several groups"""
    names = [x for x in theorems[proof, top] if fnmatchcase(x, glob(theorem))]
    result = set()
    for x in names:
        first = next((g for g in groups if g[:2] == (proof, top) and matches(x, g[2])), None)
        result.add(first or (proof, top, ("all",), ()))
    if proof == "cache":
        return {(*g[:4], user) for g in result}
    return result


def needs(node):
    proof, top, _, later = node[:4]
    user = node[4] if proof == "cache" else SAME_RUN.get(proof, proof if proof in USERS else "mmu")
    names = {n for p, t, n, kind in found if kind == "assume" and (p, t) == (proof, top)}
    files = {f for p, t, f in reads if (p, t) == (proof, top)}
    for e in entries:
        if e["proof"] != proof:
            continue
        if e["class"] == "model" and (proof, top) in {b[:2] for b in e["by"]}:
            continue  # the design that compares the model with the RTL
        if e["class"] == "model":
            used = [f for f in [e["top"], *e["names"]] if f in files and f not in later]  # the whole model
        elif e["class"] in ("file", "left") or e["top"] != top:
            continue
        else:
            used = [n for n in names if matches(n, e["names"]) and not matches(n, later)]
        for p, t, theorem in e["by"]:
            if (p, t) == (proof, top) or (top, t) in ABSENT or (proof == "cache" and p in USERS and p != user and user in {b[0] for b in e["by"]}):
                continue
            for name in used:
                want = next((wanted(theorem, x, name) for x in e["names"] if fnmatchcase(name, glob(x))), theorem)
                if f"{name}:{theorem}" not in later:
                    for g in group(p, t, want, user):
                        yield g, f"{name} < {want}"


state, path = {}, []


def visit(node):
    if state.get(node) == "open":
        print("CIRCLE")
        start = next(i for i, (n, _) in enumerate(path) if n == node)
        for n, why in path[start:]:
            print("  ", *n[:2], *n[2], ":", why)
        sys.exit(1)
    if node in state:
        return
    state[node] = "open"
    for other, why in needs(node):
        path.append((node, why))
        visit(other)
        path.pop()
    state[node] = "done"


for (proof, top), names in list(theorems.items()):
    groups.append((proof, top, ("all",), ()))
for g in groups:
    for user in USERS:
        visit((*g, user) if g[0] == "cache" else g)
print(f"no circle among {len(state)} groups of theorems")
