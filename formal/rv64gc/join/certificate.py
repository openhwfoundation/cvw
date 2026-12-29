#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
"""Solve a question about a design again with CaDiCaL, and check its proof with cake_lpr.

Usage: certificate.py [--uf <uf_cnf.py>] [--goals "<name> ..."] <step> <output prefix> <design.il> <form>...
Prints "CHECKED certificate <step>" only if every form has the result that it says.  The forms are
  base:<k>         from the initial state no assertion fails in the first k cycles (../../common/induct.py)
  step:<k>         after k cycles in which all assertions hold, none fails in the next one (../../common/induct.py)
  no:<text>        no cycle in which all assumptions and all assertions of the design hold has the text
  some:<text>      there is such a cycle.  This has no certificate.  It shows that the answer to no:<text> is not empty
  free-no:<text>   free-some:<text>   the same, and nothing is assumed about the cycle
  after-no:<text>  after-some:<text>  the same, and all assumptions and assertions hold in the cycle before, but nothing is assumed about this one
  empty:<name>     the assumption <name> alone leaves out no cycle
With --uf, uf_cnf.py of ../coreall adds the rule of the uninterpreted PMP function to base and step.
With --goals, step shows only the assertions with these names (* is any text).  All others still hold in the cycles before.

The text is that of outputs.py, glue.py and alias.sh, which also give it to z3.  {x} is the wire x, and (last {x}) is its value in the cycle before.
It becomes the only property of the AIGER file of the design, and induct.py writes the CNF file.
"""

import argparse
import re
import subprocess
import sys
from pathlib import Path

here = Path(__file__).resolve().parent
induct = here.parents[1] / "common/induct.py"


class Problem(Exception):
    """why there is no certificate"""


def run(command, log):
    with open(log, "w") as f:
        return subprocess.run([str(c) for c in command], stdout=f, stderr=subprocess.STDOUT, check=False).returncode


def aiger(il, prefix, wires=(), only=None, goals=()):
    """Write <prefix>.aag, as ../../common/certify.sh does.  The wires become outputs, so that their bits have names in it.
    only: the assumption of this name becomes the only property, and nothing is assumed"""
    script = Path(f"{prefix}.ys")
    expose = "".join(f"select -assert-min 1 {w}\nexpose {w}\n" for w in ("w:" + re.sub(r"[\[\]]", "?", x) for x in wires))
    if only:
        expose += f"select -assert-count 1 t:$assume c:{only} %i\nchformal -assert -remove\nchformal -assume2assert c:{only}\nchformal -assume -remove\nopt_clean -purge\n"
    if goals:  # as in order.sh
        expose += "".join(f"select -assert-min 1 t:$assert c:{g} %i\n" for g in goals)
        expose += f"select -set goals t:$assert {' '.join(f'c:{g}' for g in goals)}{' %u' * (len(goals) - 1)} %i\nselect -set rest t:$assert @goals %d\n"
        expose += "chformal -assert -delay 1 @rest\nchformal -assert2assume @rest\n"
    script.write_text(f"read_rtlil {il}\nchformal -cover -remove\n{expose}memory_map\ndffunmap\ntechmap\ndffunmap\naigmap\nopt_clean -purge\nwrite_aiger -ascii -symbols {prefix}.aag\n")
    if run(["yosys", "-q", "-s", script], f"{prefix}.yosys.log"):
        raise Problem(f"see {prefix}.yosys.log")
    return Path(f"{prefix}.aag")


def solve(cnf, sat=False):
    """No solution, with a checked proof; or, with sat, that there is a solution"""
    proof = Path(f"{cnf}.lrat")
    code = run(["cadical", "-q", *(["-n"] if sat else ["--lrat", "--no-binary"]), cnf, *([] if sat else [proof])], f"{cnf}.log")
    if code != (10 if sat else 20):
        raise Problem(f"cadical exit {code} (10 is satisfiable, 20 is unsatisfiable), see {cnf}.log")
    if not sat:
        run(["cake_lpr", cnf, proof], f"{cnf}.check")
        if "s VERIFIED UNSAT" not in Path(f"{cnf}.check").read_text().splitlines():
            raise Problem(f"cake_lpr rejected the proof, see {cnf}.check")
        proof.unlink()


def induction(aag, prefix, form, uf=None):
    kind, k = form.split(":")
    files = {"base": Path(f"{prefix}.base.cnf"), "step": Path(f"{prefix}.step.cnf")}
    if run([sys.executable, induct, aag, k, files["base"], files["step"]], f"{prefix}.cnf.log"):
        raise Problem(f"see {prefix}.cnf.log")
    if uf and run([sys.executable, uf, aag, int(k) + (kind == "step"), files[kind]], f"{prefix}.uf.log"):
        raise Problem(f"see {prefix}.uf.log")
    files["base" if kind == "step" else "step"].unlink()
    solve(files[kind])


class Design:
    """an ASCII AIGER file with names, and the gates that a query adds"""

    def __init__(self, path):
        text = Path(path).read_text().split("\n")
        head = [int(x) for x in text[0].split()[1:]]
        head += [0] * (9 - len(head))
        self.maxvar, inputs, latches, outputs, ands, bads, constraints = head[:7]
        rows = iter(text[1:])
        self.inputs, self.latches, out, self.bads, self.constraints, self.ands = ([next(rows) for _ in range(n)] for n in (inputs, latches, outputs, bads, constraints, ands))
        self.wires, self.names = {}, {}
        lists = {"i": self.inputs, "o": out, "b": self.bads, "c": self.constraints}
        for line in rows:
            if m := re.match(r"([iobc])(\d+) \\?(.*)$", line):
                value = int(lists[m[1]][int(m[2])])
                self.names[m[1], m[3]] = value
                if m[1] in "io" and (bit := re.match(r"(.*?) ?\[(\d+)\]$", m[3])):
                    self.wires.setdefault(bit[1], {})[int(bit[2])] = value

    def wire(self, name):
        for kind in "oi":  # expose leaves an input of the design as it is
            if (kind, name) in self.names:
                return [self.names[kind, name]]
        bits = self.wires.get(name, {})
        if not bits or sorted(bits) != list(range(len(bits))):
            raise Problem(f"no wire {name}")
        return [bits[i] for i in range(len(bits))]

    def both(self, a, b):
        self.maxvar += 1
        self.ands.append(f"{2 * self.maxvar} {a} {b}")
        return 2 * self.maxvar

    def all(self, bits):
        result = 1
        for b in bits:
            result = b if result == 1 else self.both(result, b)
        return result

    def last(self, bit):
        self.maxvar += 1
        self.latches.append(f"{2 * self.maxvar} {bit} {2 * self.maxvar}")  # it starts with any value
        return 2 * self.maxvar

    def term(self, words):
        """the bits of the next term, the lowest one first"""
        word = words.pop(0)
        if word in ("true", "false"):
            return [int(word == "true")]
        if word.startswith("{"):
            return self.wire(word[1:-1])
        if word[:2] in ("#b", "#x"):
            return [int(b) for x in word[:1:-1] for b in reversed(f"{int(x, 16):04b}" if word[1] == "x" else x)]
        if word != "(":
            raise Problem(f"cannot read {word}")
        name = words.pop(0)
        if name == "(":
            if words[:2] != ["_", "extract"] or words[4] != ")":
                raise Problem(f"cannot read {words[:5]}")
            high, low = int(words[2]), int(words[3])
            del words[:5]
            name = "extract"
        parts = []
        while words[0] != ")":
            parts.append(self.term(words))
        del words[0]
        if name == "extract" and len(parts) == 1 and len(parts[0]) > high >= low:
            return parts[0][low : high + 1]
        if name == "last" and len(parts) == 1:
            return [self.last(b) for b in parts[0]]
        if len({len(p) for p in parts}) == 1:
            if name in ("and", "or") and len(parts[0]) == 1:
                flip = name == "or"
                return [self.all([p[0] ^ flip for p in parts]) ^ flip]
            if name == "not" and len(parts) == 1 and len(parts[0]) == 1:
                return [parts[0][0] ^ 1]
            if name == "=" and len(parts) > 1:
                return [self.all([self.both(self.both(a, b ^ 1) ^ 1, self.both(a ^ 1, b) ^ 1) for p in parts[1:] for a, b in zip(parts[0], p)])]
        if name == "ite" and len(parts) == 3 and len(parts[0]) == 1 and len(parts[1]) == len(parts[2]):
            c = parts[0][0]
            return [self.both(self.both(c, a) ^ 1, self.both(c ^ 1, b) ^ 1) ^ 1 for a, b in zip(parts[1], parts[2])]
        raise Problem(f"cannot read {name} with {[len(p) for p in parts]} bits")

    def write(self, path, text, kind):
        words = re.findall(r"\{[^}]*\}|[()]|[^\s()]+", text)
        bad = self.term(words)
        if words or len(bad) != 1:
            raise Problem(f"cannot read {text}")
        rules = [*self.constraints, *(str(int(b) ^ 1) for b in self.bads)]
        if kind == "after":
            bad = [self.both(bad[0], self.last(self.all([int(r) for r in rules])))]
        if kind:
            rules = []
        head = f"aag {self.maxvar} {len(self.inputs)} {len(self.latches)} 0 {len(self.ands)} 1 {len(rules)}"
        Path(path).write_text("\n".join([head, *self.inputs, *self.latches, str(bad[0]), *rules, *self.ands]) + "\n")


def query(aag, prefix, text, kind, sat):
    Design(aag).write(f"{prefix}.aag", text, kind)
    k = int(kind == "after" or "(last " in text)  # then the CNF file needs a cycle before.  The new property says nothing about that one, because its registers are free
    if run([sys.executable, induct, f"{prefix}.aag", k, f"{prefix}.base.cnf", f"{prefix}.cnf"], f"{prefix}.cnf.log"):
        raise Problem(f"see {prefix}.cnf.log")
    Path(f"{prefix}.base.cnf").unlink()
    solve(f"{prefix}.cnf", sat)


def certify(step, prefix, il, forms, uf=None, aag=None, goals=()):
    """Print the line of the step, and return whether it is good.  aag: this file has all wires of the texts already"""
    try:
        Path(prefix).parent.mkdir(parents=True, exist_ok=True)
        if not aag:
            only = [f.partition(":")[2] for f in forms if f.startswith("empty:")]
            aag = aiger(il, prefix, ["*UfKey", "*UfRes"] if uf else wires_of(forms), *only, goals=goals)
        for i, form in enumerate(forms):
            kind, _, text = form.partition(":")
            if kind in ("base", "step"):
                induction(aag, prefix, form, uf)
            elif kind == "empty":
                induction(aag, prefix, "step:0")
            elif kind.rpartition("-")[0] in ("", "free", "after") and kind.rpartition("-")[2] in ("no", "some"):
                query(aag, f"{prefix}.{i}", text, kind.rpartition("-")[0], kind.endswith("some"))
            else:
                raise Problem(f"no form {kind}")
    except (Problem, OSError, ValueError, IndexError) as e:
        print(f"FAIL certificate {step}: {e}", flush=True)
        return False
    print(f"CHECKED certificate {step}", flush=True)
    return True


def wires_of(texts):
    return sorted({w for t in texts for w in re.findall(r"\{([^}]*)\}", t)})


def main():
    parser = argparse.ArgumentParser()
    for name in ("--uf", "--goals"):
        parser.add_argument(name, default="")
    for name in ("step", "prefix", "il"):
        parser.add_argument(name)
    parser.add_argument("forms", nargs="+")
    args = parser.parse_args()
    return 0 if certify(args.step, args.prefix, args.il, args.forms, args.uf, goals=args.goals.split()) else 1


if __name__ == "__main__":
    sys.exit(main())
