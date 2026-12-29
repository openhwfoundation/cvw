"""known.py: how much a comparison of pair.py says: ACL2 could cover everything with X

usage: known.py <prefix> <number of patterns>

Random values, 0 or 1, for all free bits.  FAIL if ACL2 has X for a bit in all patterns, or if any bit differs.
Prints the bits for which ACL2 can have X, with how often, and the bits that had only one value.
SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
"""

import random
import re
import sys

random.seed(1)
prefix, count = sys.argv[1], int(sys.argv[2])
ones = (1 << count) - 1
names = open(prefix + ".map").read().splitlines()
with open(prefix + ".aag") as f:
    _, m, n, _, o, a = f.readline().split()
    v = [0] * (2 * int(m) + 2)
    v[1] = ones
    nodes = [int(f.readline()) for _ in range(int(n))]
    outs = [int(f.readline()) for _ in range(int(o))]
    gates = [tuple(map(int, f.readline().split())) for _ in range(int(a))]
    inputs = [f.readline().split(" ", 1)[1] for _ in range(int(n))]
for x, name in zip(nodes, inputs):
    # known values only: X is for the proof.  Some bits are the same in most patterns.
    if name.startswith("x "):
        v[x] = 0
    elif random.random() < 0.7:
        v[x] = random.getrandbits(count)
    else:
        v[x] = random.choice([0, ones]) ^ (random.getrandbits(count) & random.getrandbits(count) & random.getrandbits(count))
    v[x ^ 1] = v[x] ^ ones
for x, p, q in gates:
    v[x] = v[p] & v[q]
    v[x ^ 1] = v[x] ^ ones
bad, some, single = [], {}, {}
for k, name in enumerate(names):
    differ, unknown, value = (v[x] for x in outs[3 * k : 3 * k + 3])
    signal = re.sub(r"\[\d+\]$", "", name)
    if differ or unknown == ones:
        bad.append(name)
    if unknown:
        some.setdefault(signal, []).append(bin(unknown).count("1"))
    if value & ~unknown == 0 or (value ^ ones) & ~unknown == 0:
        single.setdefault(signal, []).append(name[len(signal) :])
for signal, often in some.items():
    print(f"X {signal}: {len(often)} bits, in at most {100 * max(often) / count:.1f} % of the patterns")
for signal, bits in single.items():
    print(f"ONE VALUE {signal}: {len(bits)} bits {' '.join(bits[:12])}")
print(f"{len(names)} bits, {len(names) - sum(map(len, single.values()))} seen with both values, {len(bad)} always X or different", *bad[:20])
sys.exit(bool(bad))
