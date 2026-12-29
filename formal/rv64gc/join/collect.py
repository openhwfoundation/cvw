#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
"""Compare every assumption in the designs that the solvers got with ledger.txt.

Usage: collect.py <dirs.txt>                   list the assumptions, one line for each: proof, top module, name, kind, designs
       collect.py <dirs.txt> <ledger.txt>      compare; exit 0 only if nothing is missing

It reads each .smt2 file that Yosys wrote, not the source text, so an assumption that a macro, a generate block or a build script adds is found too.
The kind is
  assume   it has to be in the ledger
  lemma    a proof in steps: another design of the same directory proves an assertion of this name, and no two of them assume each other
  delayed  order.sh: a theorem of the same top module, known for the last cycle
The comparison fails if an assumption has no entry or two, if an entry has no assumption, if a theorem that an entry names is not an assertion of
that design, or if a build reads a SystemVerilog file that is neither RTL nor in the ledger.
"""

import re
import sys
from collections import defaultdict
from fnmatch import fnmatchcase
from pathlib import Path

# designs that only search for examples, or that hold a planted error or an uninterpreted copy of another design
SKIP = re.compile(r"(^|/)(mut\w*|\w*mutants|m_\w+|guide\d*|cover|noflush|noinval|small)(/|$)|\.theorem\.smt2$|(^|/)theorem\.smt2$|(^|/)mutant\.smt2$|(^|/)t5/|cover\.smt2$|\.enabled(\.uf)?\.smt2$|\.uf\.smt2$")


def read(path):
    top, assumed, proved = "", set(), set()
    with open(path, errors="replace") as f:
        for line in f:
            if line.startswith("; yosys-smt2-topmod "):
                top = line.split()[2]
            elif line.startswith("; yosys-smt2-assume "):
                assumed.add(line.split(None, 3)[3].strip())
            elif line.startswith("; yosys-smt2-assert "):
                proved.add(line.split(None, 3)[3].strip())
    return top, assumed, proved


def circle(steps):
    """An assertion that needs itself, over the steps of one directory; steps: (assumed, proved) of each design."""
    needs = defaultdict(set)
    for assumed, proved in steps:
        for goal in proved:
            needs[goal] |= assumed - proved
    state = {}

    def visit(goal):
        if state.get(goal) == "open":
            return goal
        if goal not in state:
            state[goal] = "open"
            for other in needs.get(goal, ()):
                if (bad := visit(other)) is not None:
                    return bad
            state[goal] = "done"
        return None

    sys.setrecursionlimit(100000)
    return next((bad for goal in list(needs) if (bad := visit(goal)) is not None), None)


def table(path):
    """dirs.txt: proof, output directory | source directory.  same.py reads the lines with copies"""
    rows = []
    for line in Path(path).read_text().splitlines():
        if line.strip() and not line.startswith(("#", "copies ")):
            left, _, source = line.partition("|")
            name, root = left.split()
            rows.append((name, Path(root), Path(source.strip())))
            if not Path(root).is_dir():
                sys.exit(f"collect.py: {root} is not a directory")
    return rows


def collect(rows):
    """assumptions: (proof, top, name, kind) -> designs; theorems: (proof, top) -> names; files: (proof, file); old: designs older than a source;
    reads: (proof, top, file)"""
    found, theorems, files, old, reads = defaultdict(set), defaultdict(set), set(), [], set()
    for name, root, source in rows:
        paths = sorted(p for p in root.rglob("*.smt2") if not SKIP.search(str(p.relative_to(root))))
        if not paths:
            sys.exit(f"collect.py: no design in {root}")
        designs = {p: read(p) for p in paths}
        by_dir, by_top = defaultdict(list), defaultdict(set)
        for path, (top, assumed, proved) in designs.items():
            by_dir[path.parent].append((assumed, proved))
            if "order" not in path.parts:
                by_top[top] |= proved
                theorems[name, top] |= proved
        for directory, steps in by_dir.items():
            if directory.name != "order" and (bad := circle(steps)) is not None:
                sys.exit(f"collect.py: {directory}: {bad} is proved with itself")
        for path, (top, assumed, proved) in designs.items():
            for a in assumed:
                if "order" in path.parts and a in by_top[top]:
                    kind = "delayed"
                elif any(a in other for _, other in by_dir[path.parent]):
                    kind = "lemma"
                else:
                    kind = "assume"
                found[name, top, a, kind].add(str(path.relative_to(root)))
        for script in root.rglob("*.ys"):
            if not SKIP.search(str(script.relative_to(root))):
                for f in re.findall(r"[^\s\"']+\.sv\b", script.read_text(errors="replace")):
                    if not re.search(r"(^|/)src/", f):
                        files.add((name, Path(f).name))
                        reads |= {(name, top, Path(f).name) for path, (top, _, _) in designs.items() if path.parent == script.parent}
        newest = max(p.stat().st_mtime for p in source.glob("*.sv"))
        for p in paths:
            if p.stat().st_mtime < newest:
                old.append(str(p))
    return found, theorems, files, old, reads


ENTRY = re.compile(r"^([abcde]|model|file|left) +(\S+) +(\S+)(?: +(\S.*))?$")


def ledger(path):
    """entries: dict with class, proof, top, names, by (list of (proof, top, theorem)), compare"""
    entries = []
    for number, line in enumerate(Path(path).read_text().splitlines(), 1):
        if not line.strip() or line.startswith("#"):
            continue
        if not line.startswith(" "):
            m = ENTRY.match(line)
            if not m:
                sys.exit(f"{path}:{number}: not an entry")
            entries.append({"line": number, "class": m[1], "proof": m[2], "top": m[3], "names": (m[4] or "").split(), "by": [], "also": [], "says": "", "compare": ""})
            continue
        key, _, text = line.strip().partition(" ")
        if key == "<":
            words = text.split(";")[0].split()
            if len(words) < 3:
                sys.exit(f"{path}:{number}: a theorem needs proof, top module and name")
            entries[-1]["by"] += [(words[0], words[1], w) for w in words[2:]]
        elif key == "|":
            if len(text.split(";")[0].split()) < 3:
                sys.exit(f"{path}:{number}: a theorem needs proof, top module and name")
            entries[-1]["also"] += [(*text.split()[:2], w) for w in text.split(";")[0].split()[2:]]
        elif key == "=":
            entries[-1]["says"] += text + " "
        elif key == "~":
            entries[-1]["compare"] += text + " "
        else:
            sys.exit(f"{path}:{number}: a line starts with = or < or | or ~")
    return entries


def glob(name):
    return re.sub(r"\[", "[[]", name)  # only * is special


def wanted(theorem, pattern, name):
    """the theorem for this assumption: % is the last part of its name, and * is what the last * of the pattern matched"""
    star = re.fullmatch(re.escape(pattern).replace(r"\*", "(.*)"), name)
    theorem = theorem.replace("%", name.rsplit(".", 1)[-1])
    return theorem.replace("*", star[star.lastindex], 1) if star and star.lastindex else theorem


def compare(found, theorems, files, entries):
    bad = []
    used = defaultdict(int)
    for proof, top, name, kind in sorted(found):
        if kind != "assume":
            continue
        hits = [(e, n) for e in entries if e["class"] in "abcde" and e["proof"] == proof and e["top"] == top for n in e["names"] if fnmatchcase(name, glob(n))]
        if len(hits) != 1:
            bad.append(f"{proof} {top} {name}: {len(hits)} entries in the ledger")
        for e, pattern in hits:
            used[e["line"], pattern] += 1
            for p, t, theorem in e["by"] + e["also"]:
                want = wanted(theorem, pattern, name)
                if not any(fnmatchcase(x, glob(want)) for x in theorems.get((p, t), ())):
                    bad.append(f"ledger line {e['line']}: {p} {t} proves no {want}")
    listed = set()
    for e in entries:
        if e["class"] in "abcde":
            bad += [f"ledger line {e['line']}: {e['proof']} {e['top']} no longer assumes {n}" for n in e["names"] if not used[e["line"], n]]
            if e["class"] == "b" and not e["by"]:
                bad.append(f"ledger line {e['line']}: class b without a theorem")
        else:
            if e["class"] != "left":
                listed |= {(e["proof"], f) for f in [e["top"], *e["names"]]}
            for p, t, theorem in e["by"] + e["also"]:
                if not any(fnmatchcase(x, glob(theorem)) for x in theorems.get((p, t), ())):
                    bad.append(f"ledger line {e['line']}: {p} {t} proves no {theorem}")
        if not e["compare"]:
            bad.append(f"ledger line {e['line']}: no comparison")
    here = {p for p, _ in files}
    bad += [f"ledger: no build of {p} reads {f}" for p, f in sorted(listed - files) if p in here]
    bad += [f"{p}: the build reads {f}, which is not in the ledger" for p, f in sorted(files - listed)]
    return bad


def main():
    found, theorems, files, old, _ = collect(table(sys.argv[1]))
    if len(sys.argv) == 2:
        for (proof, top, name, kind), where in sorted(found.items()):
            print(proof, top, name, kind, ",".join(sorted(where)[:3]) + ("" if len(where) < 4 else f" and {len(where) - 3} more"), sep="\t")
        for proof, f in sorted(files):
            print(proof, "file", f, sep="\t")
        return
    entries = ledger(sys.argv[2])
    bad = compare(found, theorems, files, entries)
    for line in bad:
        print("MISSING", line)
    for path in old:
        print("OLD", path, "is older than a source file")
    names = {k[:3] for k in found if k[3] == "assume"}
    for letter in "abcde":
        print(f"class {letter}:", sum(any(fnmatchcase(n, glob(x)) for x in e["names"]) for p, t, n in names for e in entries if e["class"] == letter and (e["proof"], e["top"]) == (p, t)))
    for word in ("OPEN", "PAPER", "MISMATCH"):
        for e in entries:
            if e["compare"].startswith(word):
                print(word, e["proof"], e["top"], " ".join(e["names"]))
    print(f"{len(names)} assumptions, {len(bad)} not in order")
    sys.exit(bool(bad))


if __name__ == "__main__":
    main()
