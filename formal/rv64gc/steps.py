#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
"""Read the output of the check.sh of one part, and give each of its steps one line with the name of the part in front.

Usage: <part>/check.sh ... | steps.py <part> <file with the output of check.sh --steps>      exit 0 only if every step passed
       steps.py --names <part> <that file>                                                    print the names that it will use
       steps.py --one <part> <that file>                                                      print the steps that rest on one solver only

A step of the list without a result fails.  So does a result that is not in the list, or a second one for the same step.
step_kinds.txt says which steps have a certificate.  They have to end with CHECKED, and no other step may.
The names have no colon, as formal/README.md asks, because formal-wally takes what is behind a colon as the reason.
"""

import re
import sys
from pathlib import Path


def shown(part, step):
    return f"{part} {step}".replace(":", ",")


def kinds(part, steps):
    """step -> kind, from step_kinds.txt; None if no line fits"""
    lines = [s.split(None, 2) for s in (Path(__file__).parent / "step_kinds.txt").read_text().splitlines() if s.strip() and not s.startswith("#")]
    return {s: next((kind for p, kind, name in lines if p in (part, "*") and re.fullmatch(name, s)), None) for s in steps}


def solver(step, kind):
    """bitwuzla, yices, cvc5, z3: uf_, ufr_ and ufs_ are other models of an operator, and cvc5int and z3int other modes of cvc5 and z3"""
    name = kind.partition("=")[0].partition(":")[2] or step[step.rindex("(") + 1 : -1]
    return re.sub(r"^uf[rs]?_|int$", "", name)


def one_solver(part, steps):
    """the proof steps that no certificate and no other solver confirms: (step, solver)"""
    kind = kinds(part, steps)
    certified = {s for s in steps if kind[s] in ("certificate", "maybe")}
    proofs = {s: solver(s, kind[s]) for s in steps if (kind[s] or "").startswith("proof")}

    def base(step):
        return re.sub(r" \(\w+\)$", "", step)

    for step, by in proofs.items():
        name = base(step)
        twins = {name, f"certificate {name}", f"certificate {kind[step].partition('=')[2]}"}
        if m := re.fullmatch(r"(.*) first cycles?", name):
            twins |= {f"certificate {m[1]}.base"}
        if m := re.fullmatch(r"(.*) induction", name):
            twins |= {f"certificate {m[1]}.step", f"certificate cert.{m[1]}.step"}
        if not twins & (certified - {step}) and not any(base(s) == name and other != by for s, other in proofs.items()):
            yield step, by


def main():
    if sys.argv[1] in ("--names", "--one"):
        part, steps = sys.argv[2], Path(sys.argv[3]).read_text().splitlines()
        print(*([shown(part, s) for s in steps] if sys.argv[1] == "--names" else [f"ONE SOLVER {shown(part, s)}: {by}" for s, by in one_solver(part, steps)]), sep="\n")
        return 0
    part, steps = sys.argv[1], Path(sys.argv[2]).read_text().splitlines()
    done, failed, kind = set(), not steps, kinds(part, steps)
    for line in sys.stdin:
        line = line.rstrip("\n")
        if m := re.match(r"(PASS|CHECKED|FAIL) +(.*)", line):
            # what follows the name and a colon is the reason; a name can have a colon itself
            step = max((s for s in steps if m[2] == s or m[2].startswith(s + ":")), key=len, default=None)
            result, reason = m[1], m[2][len(step or "") :].lstrip(": ")
            if step is None:
                result, step, reason = "FAIL", m[2], "not in the list of steps"
            elif step in done:
                result, reason = "FAIL", f"a second result, {line}"
            elif result != "FAIL" and kind[step] is None:
                result, reason = "FAIL", "step_kinds.txt has no line for it"
            elif result == "PASS" and (kind[step] == "certificate" or (kind[step] == "maybe" and reason != "nothing left to prove")):
                result, reason = "FAIL", "PASS, but it needs a certificate (CHECKED)"
            elif result == "CHECKED" and kind[step] not in ("certificate", "maybe"):
                result, reason = "FAIL", "CHECKED, but step_kinds.txt has it as a step without a certificate"
            done.add(step)
            failed |= result == "FAIL"
            line = f"{result} {shown(part, step)}{': ' + reason if reason else ''}"
        elif line.startswith("ASSUME "):
            line = f"ASSUME {part}/{line.removeprefix('ASSUME ')}"
        elif re.match(r"(CAUGHT|MISSED|RESET|KNOWN|ERROR|UNFINISHED) ", line):  # results of mutants
            line = f"{part} {line}"
        print(line, flush=True)
    for step in steps:
        if step not in done:
            failed = True
            print(f"FAIL {shown(part, step)}: no result", flush=True)
    return int(failed)


sys.exit(main())
