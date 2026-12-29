#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
"""Every module that stands for RTL in a proof, found in the build files, against stands.txt.

Usage: stands.py <dirs.txt>                                list what the builds have in the place of RTL: file, module, proof, top module
       stands.py <dirs.txt> <ledger.txt> <stands.txt>      compare, and print the table; exit 0 only if nothing is missing

What stands for RTL is
  a module with the name of an RTL module in a file that is not in src/        a file of a class model entry of ledger.txt (models with another name)
  a file that Yosys gets with techmap -map                                     each Yosys command that is not in PLAIN
  a file of ALSO: a proof uses it for what the RTL does or asks, as a specification or as a list of requirements
A copy of a file of src/ is compared with src/.  collect.py finds every other file of a build that is not in the ledger, so a model with a new name is found there.

A design with no .ys file beside it that reads sources does not show what it was built from.  It needs a line in stands.txt:  direct <proof> <design>: <what it is>
An entry of stands.txt:  stand <file> <what it stands for>
  step <proof>: <name>   a step of the check.sh of that proof (join is this directory).  It has to exist
  user <proof> <top>: <text>   how the conditions of this user compare with those of the steps.  Every user that the builds have must be there, and no other
  state <STATE> <text>   BESIDE  a step runs it beside the RTL and compares all outputs in every cycle, but for the conditions in the names of the steps
                         FREE    every output has any value in every cycle, or the text says which has not
                         RTL     it is the RTL, or only passes the ports on
                         MAP     a change that Yosys makes
                         SPEC    a specification or a list of requirements.  It gives no signal of the RTL a value
                         OPEN    linked by reading only
"""

import re
import subprocess
import sys
from collections import defaultdict
from fnmatch import fnmatchcase
from pathlib import Path

from collect import SKIP, ledger, read, table

here = Path(__file__).resolve().parent
SRC = here.parents[2] / "src"
MODULE = re.compile(r"^\s*module\s+(?:automatic\s+)?(\w+)", re.M)
ALSO = {"cache_env.sv", "bus_env.sv", "tlb_leaf.sv", "tlb_page.sv", "walk_spec.sv", "walk_rules.sv", "core_rules.sv", "fpu_env.sv", "commit_equiv.sv"}
# commands that do not change what a design does, or that only read, write, name or remove what has no effect
PLAIN = set(
    """plugin read_slang read_rtlil read_verilog hierarchy prep proc flatten opt opt_clean opt_expr check stat select logger design make do exec delete
  write_smt2 write_rtlil write_aiger setattr rename tee cd wreduce aigmap dffunmap log""".split()
)


def shows_files(script):
    """does this build read source text, or a design of another directory, which has its own build file?"""
    text = script.read_text(errors="replace")
    return "read_slang" in text or any(Path(f).parent != script.parent for f in re.findall(r"read_rtlil (\S+)", text))


def rtl_copy(path):
    """a file of the src/ of another tree, with the content that it has here"""
    parts = path.resolve().parts
    for i, part in enumerate(parts):
        if part == "src" and path.is_file():
            here_too = SRC.joinpath(*parts[i + 1 :])
            if here_too.is_file() and here_too.read_bytes() == path.read_bytes():
                return True
    return False


def find(rows):
    """(file, proof, top) -> modules; problems; designs without a build file"""
    names = defaultdict(set)
    for f in SRC.rglob("*.sv"):
        for m in MODULE.findall(f.read_text(errors="replace")):
            names[m].add(f.name)
    models = {(e["proof"], f) for e in ledger(here / "ledger.txt") if e["class"] == "model" for f in [e["top"], *e["names"]]}
    found, bad, modules, tops, direct = defaultdict(set), [], {}, {}, set()
    for proof, root, source in rows:
        for design in root.rglob("*.smt2"):
            if not SKIP.search(str(design.relative_to(root))) and not any(shows_files(y) for y in design.parent.glob("*.ys")):
                direct.add((proof, str(design.relative_to(root))))
        for script in root.rglob("*.ys"):
            if SKIP.search(str(script.relative_to(root))):
                continue
            text = script.read_text(errors="replace")
            folder = script.parent
            if folder not in tops:
                tops[folder] = {read(p)[0] for p in folder.glob("*.smt2") if not SKIP.search(str(p.relative_to(root)))}
            here_tops = tops[folder] or set(re.findall(r"-?-top\s+(\w+)", text))
            for f in set(re.findall(r"[^\s\"']+\.s?v\b", text)):
                path = Path(f) if Path(f).is_absolute() else source / f
                if path.resolve().is_relative_to(SRC) or rtl_copy(path):
                    continue
                if not path.is_file():
                    bad.append(f"{proof}: {path} is gone")
                    continue
                if path not in modules:
                    body = path.read_text(errors="replace")
                    modules[path] = MODULE.findall(body)
                    twin = next((s for m in modules[path] for s in SRC.rglob(path.name)), None)
                    if twin and twin.read_text(errors="replace") == body:
                        modules[path] = ["same"]
                if modules[path] == ["same"]:
                    for top in here_tops:
                        found["copies of src/", proof, top].add(path.stem)
                    continue
                rtl = {m for m in modules[path] if m in names}
                if rtl or path.name in ALSO or (proof, path.name) in models or (path.suffix == ".v" and re.search(rf"-map\s+{re.escape(f)}", text)):
                    for top in here_tops:
                        found[path.name, proof, top] |= rtl or set(modules[path])
            for command in re.split(r"[;\n]", text):
                words = command.split()
                if words and re.fullmatch(r"[a-z]\w+", words[0]) and words[0] not in PLAIN and "-map" not in words:
                    kept = " ".join(w for w in words[1:] if w.startswith("-"))
                    found[f"yosys:{words[0]}{' ' + kept if kept else ''}", proof, "all"].add(words[0])
    return found, sorted(set(bad)), direct


def entries(path):
    rows, direct = [], set()
    for number, line in enumerate(Path(path).read_text().splitlines(), 1):
        if not line.strip() or line.startswith("#"):
            continue
        key, _, text = line.strip().partition(" ")
        text = text.strip()
        if key == "direct":
            direct.add(tuple(text.partition(": ")[0].split()))
        elif key == "stand" and not line.startswith(" "):
            name, _, what = text.partition(" | ")
            rows.append({"name": name.strip(), "what": what, "steps": [], "users": {}, "state": "", "text": "", "line": number})
        elif key == "step":
            rows[-1]["steps"].append(tuple(text.split(": ", 1)))
        elif key == "user":
            who, _, how = text.partition(": ")
            proof, *top = who.split()
            for t in top:
                rows[-1]["users"][proof, t] = how
        elif key == "state":
            rows[-1]["state"], _, rows[-1]["text"] = text.partition(" ")
        else:
            sys.exit(f"{path}:{number}: a line starts with stand, step, user or state")
    return rows, direct


def main():
    rows = table(sys.argv[1])
    found, bad, direct = find(rows)
    if len(sys.argv) == 2:
        for (name, proof, top), what in sorted(found.items()):
            print(name, proof, top, ",".join(sorted(what)), sep="\t")
        print(*bad, sep="\n")
        return
    listed, known = entries(sys.argv[3])
    bad += [f"{p} {d}: no .ys file beside it, and stands.txt has no line direct for it" for p, d in sorted(direct - known)]
    bad += [f"stands.txt: no design {p} {d} without a .ys file" for p, d in sorted(known - direct)]
    steps = {}
    for proof, _, source in rows:
        if proof not in steps:
            run = subprocess.run(["bash", source / "check.sh", "--steps"], capture_output=True, text=True, check=False)
            steps[proof] = set(run.stdout.splitlines())
    used = set()
    for e in listed:
        for proof, top in e["users"]:
            hits = {k for k in found if k[1:] == (proof, top) and fnmatchcase(k[0], e["name"])}
            if proof == "all":
                hits = {k for k in found if fnmatchcase(k[0], e["name"])}
            if not hits:
                bad.append(f"stands.txt line {e['line']}: no build of {proof} {top} has {e['name']}")
            used |= hits
        for proof, step in e["steps"]:
            if step not in steps.get(proof, ()):
                bad.append(f"stands.txt line {e['line']}: {proof} has no step: {step}")
        if e["state"] not in ("BESIDE", "FREE", "RTL", "MAP", "SPEC", "OPEN"):
            bad.append(f"stands.txt line {e['line']}: no state")
        if e["state"] in ("BESIDE", "FREE", "MAP") and not e["steps"] and not e["text"]:
            bad.append(f"stands.txt line {e['line']}: neither a step nor a reason")
        if e["state"] == "BESIDE" and not e["steps"]:
            bad.append(f"stands.txt line {e['line']}: no step runs it beside the RTL")
    bad += [f"{proof} {top}: {name} stands for RTL ({' '.join(sorted(found[name, proof, top]))}) and is not in stands.txt" for name, proof, top in sorted(set(found) - used)]
    for e in listed:
        print(f"{e['state']:7}{e['name']:34}{e['what']}")
        for proof, step in e["steps"]:
            print(f"{'':9}step  {proof}: {step}")
        for (proof, top), how in e["users"].items():
            print(f"{'':9}user  {proof} {top}: {how}")
        if e["text"]:
            print(f"{'':9}{e['text']}")
    for line in bad:
        print("MISSING", line)
    print(
        f"{len(listed)} stand-ins with {len(used)} users,",
        ", ".join(f"{sum(e['state'] == s for e in listed)} {s}" for s in ("BESIDE", "FREE", "RTL", "MAP", "SPEC", "OPEN")) + f"; {len(bad)} not in order",
    )
    sys.exit(bool(bad))


if __name__ == "__main__":
    main()
