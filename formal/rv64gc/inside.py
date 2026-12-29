#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
"""Every file that a Yosys script of the output reads is in this tree, in the output, or belongs to a tool.

Usage: inside.py <root of the tree> <output directory> <directory of the tools>...      exit 0 only if that is so
"""

import re
import sys
from pathlib import Path

places = [Path(p).resolve() for p in sys.argv[1:]]
out = Path(sys.argv[2])
scripts = outside = 0
seen = {}
for script in out.rglob("*.ys"):
    scripts += 1
    text = script.read_text(errors="replace")
    for name in re.findall(r"(?<![\w./*-])(/[^\s\"';]+)", text) + re.findall(r"(?<![\w./-])((?:\.\./)+[^\s\"';]+)", text):
        if name not in seen:
            # a relative name starts at the directory of a part, which is three levels below the root
            path = (Path(name) if name.startswith("/") else places[0] / "formal/rv64gc/part" / name).resolve()
            seen[name] = any(path.is_relative_to(p) for p in places)
        if not seen[name]:
            outside += 1
            if outside <= 20:
                print(f"{script.relative_to(out)} reads {name}")
print(f"{scripts} scripts, {len(seen)} files and directories, {outside} times outside of the tree")
sys.exit(outside > 0 or scripts == 0)
