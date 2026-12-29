#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
"""List what a harness gives to the inputs of the RTL in it, other than a free value.

Usage: inputs.py <dirs.txt> <work directory>

A harness limits a proof not only with assumptions.  An input that it ties to a constant, or drives with its own logic, limits it too.  For each kind of
build this reads the design before Yosys flattens it, and prints for every RTL instance in a module that is not RTL:
  const   inputs that are tied to a constant
  logic   inputs that the harness computes
Inputs that are free, or that come from another RTL instance without a change, are not printed.
"""

import json
import re
import subprocess
import sys
from collections import defaultdict
from pathlib import Path

from collect import SKIP, table

rtl, inputs = set(), {}
for f in (Path(__file__).resolve().parents[3] / "src").rglob("*.sv"):
    text = re.sub(r"//.*", "", f.read_text(errors="replace"))
    for name, ports in re.findall(r"\bmodule\s+(\w+)(.*?)\)\s*;", text, re.S):
        rtl.add(name)
        inputs[name] = set()
        for part in re.split(r"\b(?=input\b|output\b)", ports):
            if part.startswith("input"):
                inputs[name] |= set(re.findall(r"\w+", re.sub(r"\binput\b|\blogic\b|\bvar\b|\[[^\]]*\]", " ", part)))
work = Path(sys.argv[2]).resolve()
work.mkdir(parents=True, exist_ok=True)
done = set()
bad = 0
for proof, root, source in table(sys.argv[1]):
    for script in sorted(root.rglob("*.ys")):
        text = script.read_text(errors="replace")
        if SKIP.search(str(script.relative_to(root))) or "read_slang" not in text:
            continue
        lines = re.split(r"[;\n]", text)
        end = next(i for i, x in enumerate(lines) if "read_slang" in x)
        command = lines[end]
        kind = re.sub(r"-G CLASS=\S+|-G CASE=\S+|-G K=\S+|-G N=\S+|\S*/work/\S*|/\S*/spec\.sv", "", command)
        if (proof, kind) in done:
            continue
        done.add((proof, kind))
        # Sail's own library is read as a black box and put in later; no RTL is in it
        load = "\n".join(lines[: end + 1])
        out = work / f"{len(done)}.json"
        label = f"{proof} {script.parent.relative_to(root)}"
        try:
            run = subprocess.run(["yosys", "-q", "-p", f"{load}\nproc -noopt; opt_clean; write_json {out}"], cwd=source, capture_output=True, text=True, check=False, timeout=600)
            why = (run.stdout + run.stderr).strip()[-300:] if run.returncode or not out.is_file() else ""
        except subprocess.TimeoutExpired:
            why = "timeout"
        if why:
            print(f"{label}: NOT READ: {why}", flush=True)
            bad = 1
            continue
        design = json.load(open(out))["modules"]
        out.unlink()
        top = design[re.search(r"--top (\w+)", command)[1]]
        nets = {n: x["bits"] for n, x in top["netnames"].items()}
        driver = {}
        for p in top["ports"].values():
            if p["direction"] == "input":
                driver |= {b: "free" for b in p["bits"]}
        for cell in top["cells"].values():
            src = cell["attributes"].get("src", "")
            way = "free" if cell["type"] in ("$anyseq", "$anyconst") or "any.sv" in src else "rtl" if re.search(r"(^|/)src/\w+/", src) else "logic"
            for port, direction in cell["port_directions"].items():
                if direction == "output":
                    driver |= {b: way for b in cell["connections"][port]}
        # the RTL instances in the text of the other files
        for name in sorted(set(re.findall(r"[^\s\"']+\.sv\b", command))):
            path = Path(name) if Path(name).is_absolute() else source / name
            if re.search(r"(^|/)src/\w+/", name) or not path.is_file():
                continue
            body = re.sub(r"//.*", "", path.read_text(errors="replace"))
            for m in re.finditer(r"^\s*(\w+)\s*(?=#|\w+\s*\()", body, re.M):
                if m[1] not in rtl:
                    continue
                k = m.end()
                if body[k] == "#":  # over the parameters
                    k = depth = body.index("(", k)
                    depth = 1
                    while depth:
                        k += 1
                        depth += {"(": 1, ")": -1}.get(body[k], 0)
                    k += 1
                inst = re.match(r"\s*(\w+)\s*\(", body[k:])
                if not inst:
                    continue
                found = defaultdict(lambda: defaultdict(list))
                for net, bits in nets.items():
                    hit = re.fullmatch(rf"((?:.*\.)?{inst[1]})\.(\w+)", net)
                    if hit and hit[2] in inputs[m[1]]:
                        ways = {"const" if b in ("0", "1") else driver.get(b, "free") if isinstance(b, int) else "free" for b in bits}
                        for way in ways & {"const", "logic"}:
                            found[hit[1]][way].append(hit[2] if len(ways) == 1 else hit[2] + "(part)")
                for where, ways in sorted(found.items()):
                    print(f"{label}: {m[1]} {where}: const {' '.join(sorted(ways['const'])) or '-'} | logic {' '.join(sorted(ways['logic'])) or '-'}", flush=True)
sys.exit(bad)
