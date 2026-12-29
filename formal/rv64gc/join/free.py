#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
"""Check that every output bit of a module comes from an $anyseq cell of its own, and that a list of models has the outputs of the RTL.

Usage: free.py <design.json of free_outputs> <src directory> <model.sv>...
"""

import json
import re
import sys
from pathlib import Path


def outputs(text):
    """module name -> names of its outputs"""
    text = re.sub(r"//.*", "", text)
    result = {}
    for name, ports in re.findall(r"\bmodule\s+(\w+)(.*?)\)\s*;", text, re.S):
        result[name] = set()
        for part in re.split(r"\b(?=input\b|output\b)", ports):
            if part.startswith("output"):
                part = re.sub(r"\boutput\b|\blogic\b|\bvar\b|\[[^\]]*\]", " ", part)
                result[name] |= set(re.findall(r"\w+", part))
    return result


design = json.load(open(sys.argv[1]))["modules"]["free_outputs"]
free = [bit for c in design["cells"].values() if c["type"] == "$anyseq" for bit in c["connections"]["Y"]]
bits = [(name, bit) for name, port in design["ports"].items() if port["direction"] == "output" for bit in port["bits"]]
bad = [name for name, bit in bits if bit not in free]
if len({bit for _, bit in bits}) != len(bits):
    bad.append("two output bits have one source")
rtl = {}
for path in Path(sys.argv[2]).rglob("*.sv"):
    rtl |= outputs(path.read_text())
seen = set()
for path in sys.argv[3:]:
    for name, names in outputs(Path(path).read_text()).items():
        if names != rtl.get(name):
            bad.append(f"{name}: outputs {names} but the RTL has {rtl.get(name)}")
        seen |= names
        print(name, *sorted(names))
if seen != set(design["ports"]):
    bad.append(f"free_outputs.sv does not have {sorted(seen ^ set(design['ports']))}")
print(f"{len(bits)} output bits, all free" if not bad else f"NOT FREE: {sorted(set(bad))}")
sys.exit(bool(bad))
