#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
"""Finish a CNF file of common/induct.py for certify.sh.

Usage: uf_cnf.py <design.aag> <cycles in the CNF> <file.cnf> [-r] [-s shares]

Rule of the uninterpreted PMP function, if the design has it: for each pair of instances, over all cycles of the file, if all bits of
UfKey are equal, all bits of UfRes are equal.  A new variable of a key bit can be true only if the two bits differ, so these clauses
cut off nothing that a function allows.
-r  only runs with reset = 1 in one of the cycles
file.cnf.0 is the file without its goal, for a test that the assumptions do not contradict each other.
-s  also writes file.cnf.1 to file.cnf.<shares>.  The last clause of induct.py says that some property fails.  Each of these files has a
    part of that clause, and together the parts have all of it, so file.cnf is unsatisfiable if all of them are.
"""

import argparse
import itertools
import re
import sys


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("aag")
    ap.add_argument("frames", type=int)
    ap.add_argument("cnf")
    ap.add_argument("-r", action="store_true")
    ap.add_argument("-s", type=int, default=1)
    args = ap.parse_args()
    frames = args.frames
    with open(args.aag) as file:
        lines = file.read().split("\n")
    header = [int(x) for x in lines[0].split()[1:]]
    maxvar, inputs, latches, outputs = header[:4]
    bads = header[5]
    rows = [int(x) for x in lines[1 + inputs + latches : 1 + inputs + latches + outputs]]
    ports: dict[tuple[str, str], dict[int, int]] = {}
    for line in lines:
        if m := re.match(r"o(\d+) \\?(\S*)(UfKey|UfRes)(?:\[| )(\d+)\]?$", line):
            ports.setdefault((m[2], m[3]), {})[int(m[4])] = rows[int(m[1])]
    names = sorted({n for n, _ in ports})
    shapes = {(len(ports.get((n, "UfKey"), {})), len(ports.get((n, "UfRes"), {}))) for n in names}
    if names and (len(shapes) != 1 or 0 in next(iter(shapes))):
        sys.exit(f"uf_cnf.py: cannot read the function: {len(names)} instances, sizes {shapes}")
    width, result = next(iter(shapes)) if names else (0, 0)

    def lit(x: int, t: int) -> int:  # the numbering of common/induct.py
        var = 1 if x < 2 else 1 + t * maxvar + x // 2
        return var if (x % 2 == 1 if x < 2 else x % 2 == 0) else -var

    calls = [([lit(ports[n, "UfKey"][b], t) for b in range(width)], [lit(ports[n, "UfRes"][b], t) for b in range(result)]) for t in range(frames) for n in names]
    with open(args.cnf) as file:
        head = file.readline().split()
        body = file.read().rstrip("\n").split("\n")
    variables, count = int(head[2]), int(head[3])
    if variables != 1 + frames * maxvar or count != len(body):
        sys.exit("uf_cnf.py: the CNF file has another number of cycles or clauses")
    goal = body.pop().split()[:-1]
    if len(goal) % bads or len(goal) not in (bads, bads * frames):
        sys.exit("uf_cnf.py: the last clause is not the goal")
    new = []
    if args.r:
        resets = [int(lines[1 + int(m[1])]) for line in lines if (m := re.match(r"i(\d+) \\?reset$", line))]
        if len(resets) != 1:
            sys.exit("uf_cnf.py: cannot find the input reset")
        new.append([lit(resets[0], t) for t in range(frames)])
    for (key1, res1), (key2, res2) in itertools.combinations(calls, 2):
        differ = []
        for a, b in zip(key1, key2):
            if a == b:
                continue
            variables += 1
            differ.append(variables)
            new += [[-variables, a, b], [-variables, -a, -b]]
        for a, b in zip(res1, res2):
            new += [[*differ, -a, b], [*differ, a, -b]]
    body += [" ".join(map(str, c)) + " 0" for c in new]

    def write(path: str, part: list[str]) -> None:
        with open(path, "w") as file:
            file.write(f"p cnf {variables} {len(body) + bool(part)}\n" + "\n".join(body) + "\n" + (" ".join(part) + " 0\n" if part else ""))

    write(args.cnf, goal)
    write(args.cnf + ".0", [])
    if args.s > 1:
        parts = [goal[i :: args.s] for i in range(args.s)]
        if not all(parts) or sorted(itertools.chain(*parts)) != sorted(goal):
            sys.exit("uf_cnf.py: the shares do not make up the goal")
        for i, part in enumerate(parts, 1):
            write(f"{args.cnf}.{i}", part)
    print(f"{args.cnf}: {len(names)} instances of the function in {frames} cycles, {width} bits to {result}, {len(new)} clauses added, {len(goal)} goals in {args.s} shares")


main()
