#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
"""Make wide arithmetic small, so that a certificate is possible.

Usage: bound.py <design.il> <out.il> <cells.il>

Sail computes sizes and offsets of an access as 64-bit and 128-bit integers, although the numbers are small.  Each such cell becomes
  the operands are small ? the result for their low bits : any value
and a division or a remainder becomes
  the divisor is 1, 2, 4, ... 128 and the dividend is not negative ? a shift or a mask : any value.
Whatever the old circuit does, the new one can do too, so an assertion that holds in out.il holds in design.il.
The other direction is not needed: a counterexample in the new circuit may be one of the new values.
cells.il has each different cell once, with an assertion that the new one gives the old result if "any value" is the old result.
"""

import hashlib
import re
import sys

KEEP = 8                                                                  # bits of an operand that remain
ZERO, ONE = (None, "0"), (None, "1")
lines = open(sys.argv[1]).read().split("\n")
wires = {}


def split(sig):
    """a signal as a list of (wire, bit) or (None, constant), lowest bit first"""
    sig = sig.strip()
    if sig.startswith("{"):
        parts = re.findall(r"(?:\\|\$)\S+(?: \[[0-9:]+\])*|\d+'[01xzms-]+|-?\d+", sig[1:-1])
        return [b for p in reversed(parts) for b in split(p)]
    if re.fullmatch(r"-?\d+", sig): return [(None, str(int(sig) >> i & 1)) for i in range(32)]
    m = re.fullmatch(r"(\d+)'([01xzms-]*)", sig)
    if m:
        assert len(m.group(2)) == int(m.group(1)), sig
        return [(None, c) for c in reversed(m.group(2))]
    m = re.fullmatch(r"(\S+)((?: \[\d+(?::\d+)?\])*)", sig)
    assert m, sig
    bits = [(m.group(1), i) for i in range(wires[m.group(1)])]
    for hi, lo in re.findall(r"\[(\d+)(?::(\d+))?\]", m.group(2)): bits = bits[int(lo or hi) : int(hi) + 1]
    return bits


def text(bits):
    return "{ " + " ".join(f"1'{b}" if w is None else f"{w} [{b}]" if wires[w] > 1 else w for w, b in reversed(bits)) + " }"


class Writer:
    """new wires and cells for one module"""

    def __init__(self): self.wires, self.cells, self.count = [], [], 0

    def wire(self, width):
        self.count += 1
        name = f"$bound_{self.count}"
        wires[name] = width
        self.wires.append(f"  wire width {width} {name}")
        return [(name, i) for i in range(width)]

    def make(self, kind, y, signed=0, name=None, **ports):
        if isinstance(y, int): y = self.wire(y)
        self.count += 1
        self.cells.append(f"  cell {kind} {name or f'$bound_{self.count}'}")
        if kind in ("$anyseq", "$mux"): self.cells.append(f"    parameter \\WIDTH {len(y)}")
        elif kind != "$assert":
            for p, bits in ports.items(): self.cells += [f"    parameter \\{p}_WIDTH {len(bits)}", f"    parameter \\{p}_SIGNED {signed}"]
            self.cells.append(f"    parameter \\Y_WIDTH {len(y)}")
        self.cells += [f"    connect \\{p} {text(bits)}" for p, bits in ports.items()]
        if kind != "$assert": self.cells.append(f"    connect \\Y {text(y)}")
        self.cells.append("  end")
        return y


def shape(kind, a, b):
    """the bits that must be zero for the small cell, or None if the cell can stay"""
    if kind in ("$div", "$mod"):
        return None if len(a) < 32 or all(x[0] is None for x in b) else b[KEEP:]
    high = []
    for bits in (a, b) if kind == "$mul" else (b,):
        if len(bits) >= 32 and any(x[0] for x in bits[KEEP:]): high += bits[KEEP:]
    return high or None


def rewrite(w, kind, signed, a, b, size, other, y):
    """drive y with the new cell, where the bits other stand for any value"""
    zero = shape(kind, a, b)
    if kind in ("$div", "$mod"):
        if signed: zero = zero + [a[-1]]
        a = a + [ZERO] * (size - len(a))                                  # not negative
        result = other
        for i in range(KEEP):
            power = w.make("$eq", 1, A=b[:KEEP], B=[ONE if j == i else ZERO for j in range(KEEP)])
            value = a[i:] + [ZERO] * i if kind == "$div" else a[:i] + [ZERO] * (len(a) - i)
            result = w.make("$mux", size, A=result, B=value[:size], S=power)
    else:
        def low(bits):
            return bits[:KEEP] if len(bits) >= 32 and any(x[0] for x in bits[KEEP:]) else bits
        if kind == "$mul":
            assert not signed
            a, b = low(a), low(b)
            width = min(size, len(a) + len(b))
            result = w.make("$mul", width, A=a, B=b) + [ZERO] * (size - width)
        else:
            right = kind == "$sshr" and signed
            if not right: a = a + [a[-1] if signed else ZERO] * (size - len(a))
            result = w.make("$sshr" if right else "$shl" if kind == "$sshl" else "$shr" if kind == "$sshr" else kind, size, signed=int(right), A=a, B=low(b))
    # constants and copies of a bit once
    zero = sorted({x for x in zero if x[0]}) + ([] if all(x[0] or x == ZERO for x in zero) else [ONE])
    w.make("$mux", y, A=other, B=result, S=w.make("$logic_not", 1, A=zero or [ZERO]))


# the last module is the flat circuit
start = max(i for i, line in enumerate(lines) if line.startswith("module "))
end = max(i for i, line in enumerate(lines) if line == "end")
cells, cell = [], None
for i in range(start, end):
    s = lines[i].split("  # ")[0].strip()
    assert not s.startswith(("process", "memory")), "the circuit must be flat, without processes"
    if s.startswith("wire "):
        m = re.search(r" width (\d+)", s)
        wires[s.split()[-1]] = int(m.group(1)) if m else 1
    elif s.startswith("cell "): cell = {"kind": s.split()[1], "first": i}
    elif s == "end": cell["last"] = i; cells.append(cell); cell = None
    elif cell is not None and s.startswith(("connect ", "parameter ")): cell[s.split()[-2] if s[0] == "p" else s.split()[1]] = s.split(" ", 2)[2] if s[0] == "c" else s.split()[-1]

new, check, seen, done = Writer(), Writer(), set(), {}
for c in cells:
    kind = c["kind"]
    if kind not in ("$mul", "$div", "$mod", "$shl", "$shr", "$sshl", "$sshr"): continue
    a, b, y = (split(c[p]) for p in ("\\A", "\\B", "\\Y"))
    signed = int(c["\\A_SIGNED"])
    assert signed == int(c["\\B_SIGNED"]) or kind[1] == "s"
    if shape(kind, a, b) is None: continue
    rewrite(new, kind, signed, a, b, len(y), new.make("$anyseq", len(y)), y)
    done[kind] = done.get(kind, 0) + 1
    first = c["first"]
    while (lines[first - 1] or "").startswith("  attribute"): first -= 1
    for i in range(first, c["last"] + 1): lines[i] = None
    # the same cell with inputs of its own
    number = {x: i for i, x in enumerate(dict.fromkeys(x for x in a + b if x[0]))}
    key = kind, signed, len(y), tuple(number.get(x, x) for x in a), tuple(number.get(x, x) for x in b)
    if key in seen: continue
    seen.add(key)
    free = check.make("$anyseq", len(number))
    a, b = ([free[number[x]] if x[0] else x for x in bits] for bits in (a, b))
    old = check.make(kind, len(y), signed=signed, A=a, B=b)
    small = check.wire(len(y))
    rewrite(check, kind, signed, a, b, len(y), old, small)
    # the name says all of the cell, so that a cell of several parts is proved once
    check.make("$assert", [], name="\\cell_" + hashlib.sha256(repr(key).encode()).hexdigest()[:20], A=check.make("$eq", 1, A=old, B=small), EN=[ONE])

lines[end:end] = new.cells
lines[start + 1 : start + 1] = new.wires
open(sys.argv[2], "w").write("\n".join(line for line in lines if line is not None))
open(sys.argv[3], "w").write("\n".join(["attribute \\top 1", "module \\cells", *check.wires, *check.cells, "end", ""]))
print("made small: " + ", ".join(f"{n} {k}" for k, n in done.items()) + f"; {len(seen)} different")
