#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
"""Repair two errors in the SystemVerilog that Sail writes: lost results, and the length of a vector after an update.

Usage: exceptions.py <directory> [paths]

With paths, it also adds assertions that the conditions of paths that join exclude each other; see check.sh.

Sail 0.20.3 connects the exception output of some modules to an exception from the middle of the function instead of the
last one.  The others are computed and then lost, so "no exception" would hold for the wrong reason.  This gives each such
module the OR of its own output and all the exceptions that nothing reads.  That can only report more exceptions than Sail
throws, so a proof of ~sail_have_exception stays sound.  The same error can hit the other outputs.  There the output becomes the
version that the module assigns last, which is the one after all paths have joined.

Sail 0.20.3 also gives a vector of variable length, after an assignment to a part of it, the length of that part.  Its bits are
right.  This gives it the length that it had before, as the assignment v[hi .. lo] = x means.
"""

import pathlib
import re
import sys

SIGNAL = r"\bsail_have_exception_\d+\b"
path = pathlib.Path(sys.argv[1]) / "spec.sv"
used = set(re.findall(r"--top (\w+)", (path.parent / "tops").read_text()))
text = path.read_text()
changed = 0
results = []


def last(name: str, ports: str, body: str) -> str:
    """Give every output but the exceptions the version that is assigned last."""
    for kind, base, number in re.findall(r"(?m)^ *output (.*?)\b(\w+)_(\d+)(?: */\*.*?\*/)?,?$", ports):
        versions = re.findall(rf"(?m)^ *{base}_(\d+) = ", body)
        if base in ("sail_have_exception", "sail_current_exception") or not versions or versions[-1] == number or f"w_early_{base}" in body:
            continue
        results.append(f"{name}.{base}")
        body = re.sub(rf"\b{base}_{number}\b", f"w_early_{base}", body)
        body = f"\n    {kind}w_early_{base};{body}\n    assign {base}_{number} = {base}_{versions[-1]};"
    return body


def repair(match: re.Match[str]) -> str:
    global changed
    name, ports, body = match.groups()
    if name not in used or name == "sail_toplevel" or "w_own_exception" in body:
        return match.group(0)
    body = last(name, ports, body)
    lost = []
    port = re.search(rf"output (?:bit|logic) ({SIGNAL})", ports)
    declared = re.findall(rf"(?m)^ *(?:bit|logic) ({SIGNAL});$", body)
    for signal in declared:
        lines = [line for line in body.splitlines() if re.search(rf"\b{signal}\b", line) and not re.fullmatch(rf" *(?:bit|logic) {signal};", line)]
        # one line, which drives it: an assignment or the output of an instance
        if len(lines) == 1 and "= 1'h0;" not in lines[0]:
            lost.append(signal)
    if not lost:
        return f"\nmodule {name}({ports}\n);{body}\nendmodule"
    if not port:
        sys.exit(f"exceptions.py: {name} loses {lost} and has no exception output")
    changed += 1
    body = re.sub(rf"\b{port.group(1)}\b", "w_own_exception", body)
    return f"\nmodule {name}({ports}\n);\n    bit w_own_exception;{body}\n    assign {port.group(1)} = w_own_exception | {' | '.join(lost)};\nendmodule"


text = re.sub(r"(?s)\nmodule (\w+)\((.*?)\n\);(.*?)\nendmodule", repair, text)
merges = 0


def exclude(match: re.Match[str]) -> str:
    """Where paths join, Sail selects a value by the conditions zphiz3<n>, zphiz3<n+1>, ... of the paths.  Assert that no two hold at once."""
    global merges
    name, rest = match.groups()
    if name not in used or name == "sail_toplevel" or "path_" in rest:
        return match.group(0)
    joins = {}
    for value in re.findall(r"= (zphiz3\d+ \?[^;]*);", rest):
        conditions = sorted({int(n) for n in re.findall(r"\bzphiz3(\d+)\b", value)})
        if conditions != list(range(conditions[0], conditions[0] + len(conditions))):
            sys.exit(f"exceptions.py: unexpected conditions in {name}")
        joins[conditions[0]] = max(len(conditions), joins.get(conditions[0], 0))
    merges += len(joins)
    checks = "".join(f"\n    always_comb path_{n}: assert ($onehot0({{{', '.join(f'zphiz3{i}' for i in range(n, n + k + 1))}}}));" for n, k in joins.items())
    return f"\nmodule {name}({rest}{checks}\nendmodule"


if len(sys.argv) > 2:
    text = re.sub(r"(?s)\nmodule (\w+)\((.*?)\nendmodule", exclude, text)
text, lengths = re.subn(r"'\{\{[^;\n]*?\+ 128'h1\}\[[89]:0\], \((\w+)\.sb_bits & \(~", r"'{\1.sb_size, (\1.sb_bits & (~", text)
path.write_text(text)
print(f"exceptions.py: {changed} modules and {lengths} vector lengths changed, last version for {results}, {merges} joins checked")
