"""pair.py: put the step that ACL2 wrote and the step of yosys beside each other, one comparison for each output bit

usage: pair.py <acl2.aig> <acl2.vars> <signals.lsp> <netlist.json> <top> <output prefix> [<part of a signal name>...]

Both are functions from the same bits (inputs, registers, cut nets) to the same bits (outputs, probes, next registers).
On the side of ACL2 a bit may also be X.  A bit of ACL2 covers a bit of yosys if it is equal or X.  The free bits of ACL2 cover those of yosys.
<prefix>.aag has three outputs for each bit: "differ" (the bit of ACL2 does not cover the one of yosys, or is Z), which must never be 1,
and for known.py "unknown" (ACL2 says X although every free bit is 0 or 1) and the value in yosys.
<prefix>.map has a line with a name for each of these triples.
Nets of kind stage are free, and also shown equal.  That is only sound without a circle, which is checked here.
SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
"""

import json
import re
import sys


class Aig:
    """an and-inverter graph with shared nodes; a literal is 2 * node + inverted, and 0 is false"""

    def __init__(self):
        self.gates = []  # (left, right) or None for an input
        self.inputs = []
        self.seen = {}

    def input(self, name):
        self.gates.append(None)
        self.inputs.append(name)
        return 2 * len(self.gates)

    def land(self, a, b):
        if a > b:
            a, b = b, a
        if a == 0 or a == b ^ 1:
            return 0
        if a == 1 or a == b:
            return b
        if (a, b) not in self.seen:
            self.gates.append((a, b))
            self.seen[a, b] = 2 * len(self.gates)
        return self.seen[a, b]

    def xor(self, a, b):
        return self.land(self.land(a, b) ^ 1, self.land(a ^ 1, b ^ 1) ^ 1)

    def write(self, path, outs):
        """ASCII AIGER; nodes are already in order, but inputs have to come first"""
        order = [i for i, g in enumerate(self.gates) if g is None] + [i for i, g in enumerate(self.gates) if g is not None]
        new = {0: 0}
        for k, i in enumerate(order):
            new[i + 1] = k + 1
        lit = lambda x: 2 * new[x >> 1] + (x & 1)  # noqa: E731
        with open(path, "w") as f:
            n = len(self.inputs)
            f.write(f"aag {len(self.gates)} {n} 0 {len(outs)} {len(self.gates) - n}\n")
            f.writelines(f"{2 * k + 2}\n" for k in range(n))
            f.writelines(f"{lit(o)}\n" for o in outs)
            for i in order[n:]:
                a, b = self.gates[i]
                f.write(f"{2 * new[i + 1]} {max(lit(a), lit(b))} {min(lit(a), lit(b))}\n")
            f.writelines(f"i{k} {name}\n" for k, name in enumerate(self.inputs))


def read_signals(path):
    return [(k, n, int(w)) for k, n, w in re.findall(r'\("(\w+)" "([^"]+)" (\d+)\)', open(path).read())]


def read_acl2(path, variables, bits, aig):
    """binary AIGER without latches; returns the literals of its outputs"""
    data = open(path, "rb").read()
    end = data.index(b"\n")
    _, m, i, latches, o, a = data[:end].split()[:6]
    m, i, latches, o, a = int(m), int(i), int(latches), int(o), int(a)
    assert latches == 0 and m == i + a
    names = [int(x) for x in open(variables).read().split()]
    assert len(names) == i
    lits = [0] + [bits[n - 1] for n in names]  # variable 2k + 1 is the upper half of free bit k, 2k + 2 the lower half
    pos = end + 1
    outs = []
    for _ in range(o):
        end = data.index(b"\n", pos)
        outs.append(int(data[pos:end]))
        pos = end + 1

    def delta():
        nonlocal pos
        x = shift = 0
        while True:
            c = data[pos]
            pos += 1
            x |= (c & 127) << shift
            shift += 7
            if c < 128:
                return x

    get = lambda x: lits[x >> 1] ^ (x & 1)  # noqa: E731
    for g in range(i + 1, m + 1):
        left = 2 * g - delta()
        right = left - delta()
        lits.append(aig.land(get(left), get(right)))
    return [get(x) for x in outs]


def order(aig, needs):
    """nothing that a cut bit is computed from, on either side, may be computed from that bit; needs: the functions for each cut bit"""
    name_of, k = {}, 0
    for i, g in enumerate(aig.gates):
        if g is None:
            name_of[i + 1], k = aig.inputs[k], k + 1
    # the cut bits as numbers; the cut bits below each node as a set of bits
    number = {n: j for j, n in enumerate(needs)}
    below = [0] * (len(aig.gates) + 1)
    for i, g in enumerate(aig.gates):
        if g is None:
            j = number.get(name_of[i + 1].removeprefix("x "))
            below[i + 1] = 0 if j is None else 1 << j
        else:
            below[i + 1] = below[g[0] >> 1] | below[g[1] >> 1]
    uses = {}
    for n, lits in needs.items():
        uses[number[n]] = 0
        for x in lits:
            uses[number[n]] |= below[x >> 1]
    done = 0
    while uses:
        ready = [j for j, u in uses.items() if u & ~done == 0]
        assert ready, "the cut nets are in a circle: " + " ".join(n for n in needs if number[n] in uses)
        for j in ready:
            done |= 1 << j
            del uses[j]
    return len(needs)


def main():
    acl2, variables, signals, netlist, top, prefix, *parts = sys.argv[1:]
    sigs = read_signals(signals)
    aig = Aig()
    mod = json.load(open(netlist))["modules"][top]
    nets = {n: x["bits"] for n, x in mod["netnames"].items()}
    for _, name, width in sigs:
        if name not in nets:  # an array: word 0 is the lowest
            nets[name] = [b for i in range(width) for b in nets.get(f"{name}[{i}]", [])]

    # the free bits, in the order of step.lsp
    free, free4, value = [], [], {"0": 0, "1": 1}
    for kind, name, width in sigs:
        if kind in ("in", "reg", "cut", "stage"):
            assert len(nets[name]) == width, name
            for b, net in enumerate(nets[name]):
                # a net of kind stage can be a constant or another net of that kind
                assert net not in value or kind == "stage", f"{name}[{b}] is another free bit or a constant"
                if net not in value:
                    value[net] = aig.input(f"{name}[{b}]")
                x = aig.input(f"x {name}[{b}]")
                free += [value[net], value[net]]
                # X is (1 0)
                free4 += [aig.land(value[net] ^ 1, x ^ 1) ^ 1, aig.land(value[net], x ^ 1)]

    drive, next_state, edges = {}, {}, set()
    for name, c in mod["cells"].items():
        con = c["connections"]
        if c["type"] == "$_AND_":
            drive[con["Y"][0]] = (con["A"][0], con["B"][0])
        elif c["type"] == "$_NOT_":
            drive[con["Y"][0]] = (con["A"][0],)
        elif c["type"] in ("$_DFF_P_", "$_DFF_N_"):
            assert con["C"] == nets["clk"], f"{name} has another clock"
            edges.add(c["type"])
            next_state[con["Q"][0]] = con["D"][0]
        elif c["type"] == "$anyseq":
            for net in con["Y"]:
                drive[net] = ()
        else:
            raise AssertionError(f"{name} is a {c['type']}")
    # every register is in the list, and all have the same edge
    assert len(edges) == 1
    registers = {net for k, n, w in sigs if k == "reg" for net in nets[n]}
    assert set(next_state) == registers, "the list of registers is not that of the netlist"

    def lit(net):
        """the literal of a net, without recursion"""
        todo = [net]
        while todo:
            n = todo[-1]
            if n in value:
                todo.pop()
                continue
            assert n in drive, f"net {n} has no driver that is allowed here"
            wait = [x for x in drive[n] if x not in value]
            if wait:
                todo += wait
                continue
            d = [value[x] for x in drive[n]]
            value[n] = aig.land(*d) if len(d) == 2 else d[0] ^ 1 if d else aig.input(f"any{n}")
            todo.pop()
        return value[net]

    halves = read_acl2(acl2, variables, free4, aig)
    known = read_acl2(acl2, variables, free, aig)
    outs, lines, needs, at = [], [], {}, 0
    for kind, name, width in sigs:
        if kind in ("in", "cut"):
            continue
        for b, net in enumerate(nets[name]):
            upper, lower = halves[at : at + 2]
            unknown = aig.xor(*known[at : at + 2])
            at += 2
            if parts and not any(p in name for p in parts):
                continue
            if kind == "stage" and net in drive:  # what drives it, not its free value
                d = [lit(x) for x in drive[net]]
                mine = aig.land(*d) if len(d) == 2 else d[0] ^ 1
            else:
                mine = lit(next_state[net] if kind == "reg" else net)
            # covered: (1 0), or both halves are the bit
            covered = aig.land(aig.land(mine, upper ^ 1) ^ 1, aig.land(mine ^ 1, lower) ^ 1)
            outs += [covered ^ 1, unknown, mine]
            lines.append(f"{kind} {name}[{b}]")
            if kind == "stage":
                needs[f"{name}[{b}]"] = [upper, lower, mine]
    assert at == len(halves), "the two sides have different numbers of bits"
    if not parts:
        print(f"{order(aig, needs)} cut bits in {len({n.rsplit('[', 1)[0] for n in needs})} nets have an order")
    aig.write(prefix + ".aag", outs)
    open(prefix + ".map", "w").write("\n".join(lines) + "\n")
    print(f"{len(lines)} bits; {sum(o == 0 for o in outs[::3])} equal and {sum(o == 0 for o in outs[1::3])} never unknown by structure alone; {len(aig.gates)} nodes")


main()
