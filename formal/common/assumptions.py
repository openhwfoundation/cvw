#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
"""Check that the elaborated designs assume what assumptions.txt says, and nothing else.

Usage: assumptions.py <assumptions.txt> <output directory> [design.il...]

It reads the designs that the solvers get, not the source text, so it also finds an assume in src/ or in generated code.
It looks at every *.il file under the output directory, or only at the ones named.  Each has to match a pattern of
assumptions.txt.  The first match counts, and the indented lines below it are the assumptions as <file>: <source lines>:

    refine.il
      formal/rv32e/rv32e_refine.sv: always_comb if (~Started) start_in_reset: assume (reset);

A changed condition on that line fails too.  "steps <pattern>" is for designs that prove some assertions and assume others.
There, an assumption can also be an assertion that another step proves, as long as no step depends on itself.
"sources <pattern>" is for a proof whose assumptions another list explains one by one.  The indented lines
are the files that may have some, and those in any other file fail.
"skip <pattern>" is for other files.  Each of the other patterns has to match a file unless designs are named.

Some *.smt2 files that the solvers get have no *.il file of the same name, for example a build with only some of the assertions.
(For sby, design_prep.il belongs to design_smt2.smt2.)
Each of their assumptions has to be in one that has.  Those have to have as many assumptions as their *.il file.

Prints one ASSUME line for each assumption, and the reason for each failure.  Exits 0 only if everything is as listed.
"""

import fnmatch
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
# Cells that chformal -lower turns into others, or that restrict which runs count.  None may be left.
FORBIDDEN = ("$check", "$fair", "$live", "$equiv")
failed = False


def fail(text: str) -> None:
    global failed
    failed = True
    print(f"unexpected: {text}")


def cells(design: pathlib.Path, *kinds: str) -> list[str]:
    """Return the src attribute, <file>:<line>.<column>-<line>.<column>, of each cell of these kinds."""
    found = []
    source = ""
    with design.open() as file:
        for line in file:
            words = line.split(maxsplit=2)
            if words[:2] == ["attribute", "\\src"]:
                source = words[2].strip().strip('"')
            elif words[:1] == ["cell"]:
                if words[1] in kinds:
                    found.append(source or "no source line")
                source = ""
            elif words[:1] != ["attribute"]:
                source = ""
    return found


def in_smt2(path: pathlib.Path) -> list[str]:
    """Return the label, or for an assumption without one its src attribute, of each assumption that Yosys lists in an *.smt2 file."""
    with path.open(errors="replace") as file:
        return [line.split()[-1] for line in file if line.startswith("; yosys-smt2-assume ")]


def from_file(source: str, names: list[str]) -> tuple[str, int]:
    """Return the file and line of a src attribute, or an empty string for the file if it is not one of these."""
    match = re.match(r"[./]*(.*?):(\d+)\.", source)
    if not match:
        return "", 0
    return next((n for n in names if f"/{n}".endswith(f"/{match[1]}") or f"/{match[1]}".endswith(f"/{n}")), ""), int(match[2])


def is_site(source: str, assumption: str) -> str:
    """Return <file>:<line> if the src attribute is the listed assumption, or else an empty string.

    The path in the attribute is relative to the directory where Yosys ran, so compare its end.
    """
    name, _, text = assumption.partition(": ")
    match = re.match(r"[./]*(.*?):(\d+)\.\d+-(\d+)\.", source)
    if not match or not (f"/{name}".endswith(f"/{match[1]}") or f"/{match[1]}".endswith(f"/{name}")):
        return ""
    first, last = int(match[2]), int(match[3])
    lines = (ROOT / name).read_text().splitlines()[first - 1 : last]
    if " ".join(" ".join(lines).split()) != " ".join(text.split()):
        return ""
    return f"{name}:{first}"


# assumptions.txt: the kind, pattern and assumptions of each entry
entries: list[tuple[str, str, list[str]]] = []
for line in pathlib.Path(sys.argv[1]).read_text().splitlines():
    if not line.strip() or line.startswith("#"):
        continue
    if line[0] == " ":
        entries[-1][2].append(line.strip())
    else:
        *kind, pattern = line.split()
        entries.append((kind[0] if kind else "design", pattern, []))

out = pathlib.Path(sys.argv[2]).resolve()
designs = [pathlib.Path(name).resolve() for name in sys.argv[3:]] or sorted(out.rglob("*.il"))
if not designs:
    fail(f"no design in {out}")
used: set[str] = set()  # patterns that match a design
sites: dict[str, tuple[str, set[str]]] = {}  # <file>:<line>: its text, and the patterns that have it
proves: dict[str, set[str]] = {}  # src of an assertion: the steps that prove it
needs: dict[str, set[str]] = {}  # step: the src of each assertion that it assumes
for design in designs:
    name = str(design.relative_to(out))
    entry = next((e for e in entries if fnmatch.fnmatchcase(name, e[1])), None)
    if entry is None:
        fail(f"{name} is not in {sys.argv[1]}")
        continue
    kind, pattern, expected = entry
    used.add(pattern)
    if kind == "skip":
        continue
    for source in cells(design, *FORBIDDEN):
        fail(f"{name}: a cell of type {', '.join(FORBIDDEN)} at {source}")
    if kind == "sources":
        for source in cells(design, "$assume"):
            found, line = from_file(source, expected)
            if found:
                text = (ROOT / found).read_text().splitlines()[line - 1].strip() if (ROOT / found).is_file() else "in a generated copy"
                sites.setdefault(f"{found}:{line}", (text, set()))[1].add(pattern)
            else:
                fail(f"{name}: assume at {source}")
        continue
    left = list(expected)
    for source in cells(design, "$assume"):
        found = next((a for a in left if is_site(source, a)), None)
        if found:
            left.remove(found)
            site = is_site(source, found)
            sites.setdefault(site, (found.partition(": ")[2], set()))[1].add(pattern)
        elif kind == "steps":
            needs.setdefault(name, set()).add(source)
        else:
            fail(f"{name}: assume at {source}")
    for assumption in left:
        fail(f"{name}: the assumption is gone, or its line has changed: {assumption}")
    if kind == "steps":
        for source in cells(design, "$assert"):
            proves.setdefault(source, set()).add(name)

if len(sys.argv) == 3:
    for kind, pattern, _ in entries:
        if pattern not in used and kind != "skip":
            fail(f"no design matches {pattern}")
    skipped = [pattern for kind, pattern, _ in entries if kind == "skip"]
    known: set[str] = set()  # assumptions of the *.smt2 files that have an *.il file
    alone: dict[str, list[str]] = {}  # those of the others
    for path in sorted(out.rglob("*.smt2")):
        design = path.with_name("design_prep.il") if path.name == "design_smt2.smt2" else path.with_suffix(".il")  # names that sby gives
        name = str(design.relative_to(out))
        if any(fnmatch.fnmatchcase(name, pattern) for pattern in skipped):
            continue
        assumed = in_smt2(path)
        if not design.is_file():
            alone[str(path.relative_to(out))] = assumed
            continue
        known.update(assumed)
        if len(assumed) != len(cells(design, "$assume")):
            fail(f"{path.relative_to(out)}: {len(assumed)} assumptions, but {len(cells(design, '$assume'))} in {name}")
    for name, assumed in alone.items():
        for assumption in set(assumed) - known:
            fail(f"{name}: assumes {assumption}, which no *.smt2 file with an *.il file does")


def visit(step: str, path: list[str]) -> None:
    """Follow what a step assumes to the steps that prove it, and fail if one of them is on the way there."""
    if step in path:
        fail(f"steps assume each other: {' '.join([*path, step])}")
        return
    if step in done:
        return
    for source in needs.get(step, ()):
        provers = proves.get(source, set())
        near = {p for p in provers if pathlib.Path(p).parent == pathlib.Path(step).parent} or provers
        if not near:
            fail(f"{step}: assume at {source}, which no step proves")
        for prover in sorted(near):
            visit(prover, [*path, step])
    done.add(step)


done: set[str] = set()
for step in list(needs):
    visit(step, [])

for site, (text, patterns) in sorted(sites.items()):
    print(f"ASSUME {site}: {text} [{' '.join(sorted(patterns))}]")
print(f"{len(designs)} designs, {len(sites)} assumptions, {'NOT as listed' if failed else 'as listed'}")
sys.exit(int(failed))
