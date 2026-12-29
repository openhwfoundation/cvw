#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
"""Check the circuit that bound.py wrote, with Yosys as the only reader of both files and with nothing from bound.py.

Usage: check_bound.py <design.json> <small.json> [seed]

The files are write_json of design.il and small.il.  The wires are matched by name.  Then
  every cell of design.il is in small.il without a change, or is replaced;
  the output of a replaced cell is driven by one new $mux, and the new cells behind it read only the operands of the old cell;
  one $anyseq is behind it, which belongs to no other cell;
  on 400 inputs for each replaced cell, many of them small, it gives the old value or the free value, and the old one at least once;
  every new cell is behind a replaced one.
The assertions in cells.il prove the function for all inputs.  This finds a wrong wire, which bound.py would put into both.
"""

import json
import random
import sys
from collections import Counter

random.seed(int(sys.argv[3]) if len(sys.argv) > 3 else 1)
TESTS = 400
CONSTANT = ("0", "1")


def load(path):
    numbers = {}                                                          # one object for each number, to save memory
    with open(path) as file:
        modules = json.load(file, parse_int=lambda s: numbers.setdefault(s, int(s)))["modules"]
    if len(modules) != 1: sys.exit(f"FAIL {path} is not one flat module")
    return next(iter(modules.values()))


def need(ok, *what):
    if not ok: sys.exit("FAIL " + " ".join(str(w)[:400] for w in what))


old, new = load(sys.argv[1]), load(sys.argv[2])

# the bits of the new circuit get the numbers of the old one
name, back = {}, {}
for wire, value in old["netnames"].items():
    need(wire in new["netnames"], "a wire is lost:", wire)
    bits, others = value["bits"], new["netnames"][wire]["bits"]
    need(len(bits) == len(others), "another width:", wire)
    for x, y in zip(bits, others):
        need(name.setdefault(y, x) == x and back.setdefault(x, y) == y, "bits are joined or separated:", wire)
need(all(name.get(c, c) == c for c in ("0", "1", "x", "z")), "a constant is a wire")


def renamed(bits): return tuple(b if isinstance(b, str) else name.get(b, ("new", b)) for b in bits)


def same(a, b):
    return (a["type"] == b["type"] and a["parameters"] == b["parameters"] and a["connections"].keys() == b["connections"].keys()
            and all(tuple(bits) == renamed(b["connections"][p]) for p, bits in a["connections"].items()))


replaced = [n for n in old["cells"] if n not in new["cells"]]
for n, c in old["cells"].items(): need(n not in new["cells"] or same(c, new["cells"][n]), "a cell is changed:", n)
added = {n: c for n, c in new["cells"].items() if n not in old["cells"]}
driver = {}
for n, c in added.items():
    need("Y" in c["connections"], "a new cell without output Y:", c["type"], n)
    for b in renamed(c["connections"]["Y"]):
        need(b not in driver and b not in CONSTANT, "two drivers:", n)
        driver[b] = n


def number(bits, signed=False):
    v = sum(b << i for i, b in enumerate(bits))
    return v - (1 << len(bits)) if signed and bits[-1] else v


def result(c, a, b, size):
    """what Yosys defines for the cell, or None if it is undefined"""
    kind = c["type"]
    signed_a, signed_b = (int(c["parameters"][p], 2) for p in ("A_SIGNED", "B_SIGNED"))
    width = max(len(a), size)
    if kind in ("$mul", "$div", "$mod"):
        x, y = (number(v, signed_a and signed_b) for v in (a, b))
        if kind == "$mul": r = x * y
        elif y == 0: return None
        else:
            q = abs(x) // abs(y) * (1 if (x < 0) == (y < 0) else -1)
            r = q if kind == "$div" else x - q * y
    else:
        need(kind in ("$shl", "$sshl", "$shr", "$sshr"), "a cell of this kind was replaced:", kind)
        x, y = number(a, signed_a), number(b)
        if kind in ("$shl", "$sshl"): r = x << y if y < 4096 else 0
        else: r = (x if kind == "$sshr" and signed_a else x & (1 << width) - 1) >> y
    return [r >> i & 1 for i in range(size)]


def evaluate(c, value):
    pins = {p: [int(b) if b in CONSTANT else value[b] for b in renamed(bits)] for p, bits in c["connections"].items() if p != "Y"}
    kind, size = c["type"], len(c["connections"]["Y"])
    if kind == "$mux": return pins["B"] if pins["S"][0] else pins["A"]
    if kind == "$logic_not": return [int(not any(pins["A"]))] + [0] * (size - 1)
    if kind == "$eq":
        need(len(pins["A"]) == len(pins["B"]), "an $eq of two widths")
        return [int(pins["A"] == pins["B"])] + [0] * (size - 1)
    r = result(c, pins["A"], pins["B"], size)
    need(r is not None, "a new cell divides by 0")
    return r


def operand(size, small):
    """a number that is often small or a power of two, sometimes with one high bit"""
    if not small: return random.getrandbits(size)
    high = 1 << random.randrange(8, size) if size > 8 else 1
    return random.choice((0, 1, 2, 4, 8, 16, 32, 64, 128, 127, 255, random.getrandbits(8), 256, 1 << 31, high + (1 << random.randrange(8)), high + 1))


used = set()
for n in replaced:
    c = old["cells"][n]
    a, b, y = (tuple(c["connections"][p]) for p in "ABY")
    need(y[0] in driver, "no new cell drives", n)
    top = driver[y[0]]
    need(added[top]["type"] == "$mux" and renamed(added[top]["connections"]["Y"]) == y, "the output is not one $mux:", n)
    # the new cells behind it, inputs first
    operands, order, seen, todo = set(a + b), [], set(), [(top, False)]
    while todo:
        m, ready = todo.pop()
        if ready: order.append(m); continue
        if m in seen: continue
        seen.add(m)
        todo.append((m, True))
        for p, bits in added[m]["connections"].items():
            for x in renamed(bits):
                if p == "Y" or x in CONSTANT or x in operands: continue
                need(x in driver, "it reads something else than the operands:", n)
                todo.append((driver[x], False))
    need(not used & seen, "a new cell belongs to two old ones:", n)
    used |= seen
    free = [m for m in order if added[m]["type"] == "$anyseq"]
    need(len(free) == 1, len(free), "free values instead of one:", n)
    inputs = [x for x in dict.fromkeys(a + b) if x not in CONSTANT]
    need(all(isinstance(x, int) for x in inputs), "an operand has undefined bits:", n)
    normal = 0
    for k in range(TESTS):
        value = {x: random.getrandbits(1) if k % 3 else 0 for x in inputs}
        if k % 6 < 4:
            for bits, small in ((a, k % 2), (b, True)):
                v = operand(len(bits), small)
                value.update((x, v >> i & 1) for i, x in enumerate(bits) if x in value)
        expect = result(c, *([int(x) if x in CONSTANT else value[x] for x in bits] for bits in (a, b)), len(y))
        got = []
        for other in (0, 1):
            v = dict(value)
            for m in order:
                pins = renamed(added[m]["connections"]["Y"])
                v.update(zip(pins, [other] * len(pins) if m == free[0] else evaluate(added[m], v)))
            got.append([v[x] for x in y])
        if got != [[0] * len(y), [1] * len(y)]:
            need(expect is not None and got == [expect, expect], "a wrong value:", c["type"], n)
            normal += 1
    need(normal, "never the old value:", n)
need(set(added) == used, "new cells that belong to no old one:", len(set(added) - used))
kinds = ", ".join(f"{k} {t}" for t, k in Counter(old["cells"][n]["type"] for n in replaced).items())
print(f"PASS {len(old['cells']) - len(replaced)} cells are unchanged, and {len(replaced)} are replaced: {kinds or 'none'}")
