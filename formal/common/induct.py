#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
"""Turn a k-induction proof over an ASCII AIGER file into two CNF files that must both be unsatisfiable.

Usage: induct.py <design.aag> <k> <base.cnf> <step.cnf>

base: from the initial state, some bad-state property holds in one of the first k cycles.
step: from any state, no bad-state property holds for k cycles and then one does.
Invariant constraints hold in every cycle of both.  If both are unsatisfiable, no bad state is ever reached.
"""

import sys


def read_aag(path: str) -> dict:
    with open(path) as file:
        header = [int(x) for x in file.readline().split()[1:]]
        header += [0] * (9 - len(header))
        maxvar, inputs, latches, outputs, ands, bads, constraints, justice, fairness = header
        if justice or fairness:
            sys.exit("induct.py: justice and fairness are not supported")
        rows = [[int(x) for x in file.readline().split()] for _ in range(inputs + latches + outputs + bads + constraints + ands)]
    position = inputs
    latch_rows = rows[position : position + latches]
    position += latches + outputs
    bad_rows = [row[0] for row in rows[position : position + bads]]
    position += bads
    constraint_rows = [row[0] for row in rows[position : position + constraints]]
    position += constraints
    if not bad_rows:
        sys.exit("induct.py: the design has no properties")
    return {"maxvar": maxvar, "latches": latch_rows, "bads": bad_rows, "constraints": constraint_rows, "ands": rows[position:]}


def unroll(design: dict, frames: int, initial: bool) -> tuple[int, list[list[int]]]:
    """Return the CNF of the first frames cycles, with the literal of AIGER literal x in cycle t given by lit(x, t)."""
    # Variable 1 is true.  AIGER variable v in cycle t is CNF variable 1 + t * maxvar + v.
    clauses = [[1]]
    maxvar = design["maxvar"]

    def lit(x: int, t: int) -> int:
        var = 1 if x < 2 else 1 + t * maxvar + x // 2
        positive = x % 2 == 1 if x < 2 else x % 2 == 0
        return var if positive else -var

    def equal(a: int, b: int) -> None:
        clauses.extend([[-a, b], [a, -b]])

    for t in range(frames):
        for out, a, b in design["ands"]:
            o, p, q = lit(out, t), lit(a, t), lit(b, t)
            clauses.extend([[-o, p], [-o, q], [o, -p, -q]])
        for constraint in design["constraints"]:
            clauses.append([lit(constraint, t)])
        for state, following, *reset in design["latches"]:
            if t + 1 < frames:
                equal(lit(state, t + 1), lit(following, t))
            if t == 0 and initial:
                value = reset[0] if reset else 0
                if value != state:  # a latch that resets to itself starts with any value
                    equal(lit(state, 0), lit(value, 0))
    unroll.lit = lit
    return 1 + frames * maxvar, clauses


def write(path: str, variables: int, clauses: list[list[int]]) -> None:
    with open(path, "w") as file:
        file.write(f"p cnf {variables} {len(clauses)}\n")
        file.writelines(" ".join(map(str, clause)) + " 0\n" for clause in clauses)


def main() -> None:
    design = read_aag(sys.argv[1])
    k = int(sys.argv[2])
    variables, clauses = unroll(design, k, initial=True)
    clauses.append([unroll.lit(bad, t) for t in range(k) for bad in design["bads"]])
    write(sys.argv[3], variables, clauses)
    variables, clauses = unroll(design, k + 1, initial=False)
    clauses.extend([-unroll.lit(bad, t)] for t in range(k) for bad in design["bads"])
    clauses.append([unroll.lit(bad, k) for bad in design["bads"]])
    write(sys.argv[4], variables, clauses)
    print(f"{sys.argv[1]}: {len(design['bads'])} properties, {len(design['constraints'])} constraints, {len(design['latches'])} state bits")


main()
