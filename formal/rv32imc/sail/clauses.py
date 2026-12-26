# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
"""Two changes to a copy of the model, shared by decode.py and extract.py: copies of single decoder clauses, and table.sail.

The decoder is one mapping of many clauses.  The time of Sail's SystemVerilog backend is exponential in their number, so after
each clause this adds a mapping that holds only a copy of that clause.  The decoder takes the first clause that matches.
"""

import pathlib
import re
import sys

KEYWORD = r"private |\$|mapping|function|union|val|//|end|scattered|register|let|enum|struct|type|overload"


def single_clauses(out: pathlib.Path, names: list[str]) -> list[tuple[str, str, str]]:
    """Add the mappings w_enc_0, w_enc_1, ... to the files, and return the mapping, file and left side of each clause."""
    clauses: list[tuple[str, str, str]] = []
    for name in names:
        if not (out / name).exists():
            continue
        text = (out / name).read_text()
        parts = []
        last = 0
        for match in re.finditer(r"(?m)^mapping clause (encdec|encdec_compressed) *=", text):
            end = match.end() + re.search(rf"\n(?=[ \t]*\n|{KEYWORD})", text[match.end() :]).start()
            body = text[match.end() : end].strip()
            left = body.split("<->")[0].strip()
            if name == "postlude/insts_end.sail" and left in ("ILLEGAL(s)", "C_ILLEGAL(s)"):
                continue
            width = 32 if match[1] == "encdec" else 16
            copy = f"\n\nmapping w_enc_{len(clauses)} : instruction <-> bits({width}) = {{\n  {body}\n}}\n"
            parts += [text[last:end], copy]
            last = end
            clauses.append((match[1], name, " ".join(left.split())))
        (out / name).write_text("".join(parts) + text[last:])
    return clauses


def use_table(out: pathlib.Path) -> None:
    """Replace the official currentlyEnabled by table.sail, which enabled_equiv.sv proves equal to it."""
    for path in out.rglob("*.sail"):
        text = path.read_text()
        new = re.sub(r"(?m)^function clause currentlyEnabled\(Ext_\w+\) *=(?:[^\n]*\n)(?:[ \t]+[^\n]*\n)*", "", text)
        if "function clause currentlyEnabled" in new:
            sys.exit(f"clauses.py: unexpected text in {path}")
        if new != text:
            path.write_text(new)
    table = (pathlib.Path(__file__).resolve().parent / "table.sail").read_text()
    for name, old, new in (
        ("core/extensions.sail", "scattered function currentlyEnabled\n", ""),
        ("core/extensions.sail", "termination_measure currentlyEnabled(ext) = currentlyEnabled_measure(ext)\n", ""),
        ("postlude/insts_end.sail", "end currentlyEnabled\n", ""),
        ("postlude/insts_end.sail", "end execute\n", "end execute\n\n" + table + "\n"),
    ):
        text = (out / name).read_text()
        if text.count(old) != 1:
            sys.exit(f"clauses.py: {name} does not contain exactly one {old!r}")
        (out / name).write_text(text.replace(old, new))
