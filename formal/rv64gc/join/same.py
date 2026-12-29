#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
"""Check that a file that one proof is about is the same file in the proofs that use it.

Usage: same.py <dirs.txt>      exit 0 only if every file of SHARED has one content in all builds.  Comments do not count

The helpers work in copies, so a build can read an old model or specification.  The paths come from the scripts that Yosys got.
"""

import hashlib
import re
import sys
from collections import defaultdict
from pathlib import Path

from collect import SKIP, table

SHARED = """cache_model cache_env bus_env tlb_on_model tlb_leaf tlb_page walk_spec fpu_model rv64gc_spec rv64gc_priv rv64gc_fpspec
  tlb_model pmp_model mul_model unit_models bpred_models fpu_model2 fregfile_model""".split()
# another model with the same name; and the three files that ../why/patch.py changes in its copy of ../coreall, after it has compared them with coreall.sha256
OTHER = {("mmu", "pmp_model.sv"), ("why", "tlb_on_model.sv"), ("why", "cache_env.sv"), ("why", "bus_env.sv")}
SPECS = {"rv64gc_spec.sv", "rv64gc_priv.sv"}  # an unfinished proof may have a new specification.  It is compared when the proof has its own line

raw = defaultdict(set)


def code_of(path):
    """the hash of the code without comments and spaces"""
    code = re.sub(r"//.*", "", path.read_text(errors="replace"))
    return hashlib.sha256(" ".join(code.split()).encode()).hexdigest()


def digest(path):
    raw[path.name].add(path.read_bytes())
    return code_of(path)


def origin(path, source):
    """The source file that has the content of this copy.  Two parts can have different files with one name.  A copy that no source file matches counts itself"""
    places = [*source.rglob(path.name), *source.parent.glob(f"*/{path.name}")]
    return next((p for p in places if p.is_file() and code_of(p) == code_of(path)), path) if path.is_file() else path


gone = False
seen = defaultdict(lambda: defaultdict(set))
rows, read = table(sys.argv[1]), defaultdict(set)
for proof, root, source in rows:
    read[proof] |= {Path(f) for y in root.rglob("*.ys") if not SKIP.search(str(y.relative_to(root))) for f in re.findall(r"[^\s\"']+\.sv\b", y.read_text(errors="replace"))}
for proof, root, source in rows:
    # a build can read a changed copy (*_renamed.sv): then the source file counts
    names = {p.name for p in read[proof]}
    # a model with any outputs in reset is made from the file that the same part uses in its other build, and that one is compared
    read[proof] = {p for p in read[proof] if p.parent.name != "reset"}
    # a copy that the build made in one of its output directories: the source file with the same content counts
    roots = [r.resolve() for name, r, _ in rows if name == proof]
    own = {origin(p, source) if p.is_absolute() and any(p.resolve().is_relative_to(r) for r in roots) else p for p in read[proof]}
    for path in {p if p.is_absolute() else source / p for p in own} | {p for p in source.glob("*.sv") if p.name not in names}:
        if path.stem in SHARED and "mutants" not in path.parts and (proof, path.name) not in OTHER:
            if path.is_file():
                seen[path.name][digest(path)].add((proof, str(path.resolve())))
            else:
                print(f"{path} is gone")
                gone = True
for line in Path(sys.argv[1]).read_text().splitlines():
    if line.startswith("copies "):
        folder = Path(line.split()[1])
        if not folder.is_dir():
            sys.exit(f"same.py: {folder} is not a directory")
        for path in folder.rglob("*.sv"):
            if "work" not in path.relative_to(folder).parts and path.stem in SHARED and path.name not in SPECS:
                seen[path.name][digest(path)].add((folder.name, str(path)))
bad = 0
for name in (f"{s}.sv" for s in SHARED):
    if len(seen[name]) > 1:
        bad += 1
        print(f"{name} differs:")
        for value, users in seen[name].items():
            for proof, path in sorted(users):
                print("  ", value[:8], proof, path)
    else:
        print(f"{name}: one content{', but the comments differ' if len(raw[name]) > 1 else ''}, read by", *sorted({p for users in seen[name].values() for p, _ in users}))
sys.exit(bool(bad) or gone)
