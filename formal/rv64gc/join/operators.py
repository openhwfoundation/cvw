#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
"""List each kind of *, / and % that the build scripts of the units replace with uf.v: operator, UF_WIDE, signs and widths.  Usage: operators.py <output directory>"""

import re
import sys
from pathlib import Path

kinds = set()
for script in Path(sys.argv[1]).rglob("*.uf.ys"):
    text = script.read_text()
    source = Path(re.search(r"read_rtlil (\S+)", text)[1])
    if not source.is_file():
        sys.exit(f"operators.py: {source} is gone")
    for cell in re.finditer(r"cell \$(mul|div|mod)\b[^\n]*\n((?:\s+(?:parameter|attribute)[^\n]*\n)*)", source.read_text()):
        value = dict(re.findall(r"parameter (?:signed )?\\(\w+) (\S+)", cell[2]))
        kinds.add((cell[1], int("UF_WIDE" in text), *(value[k] for k in ("A_SIGNED", "B_SIGNED", "A_WIDTH", "B_WIDTH", "Y_WIDTH"))))
for kind in sorted(kinds, key=str):
    print(*kind)
