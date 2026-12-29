# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
"""Steps that decode.py and extract.py share.  They stop with an error if the official text is not what they expect."""

import pathlib
import re
import shutil
import sys

here = pathlib.Path(__file__).resolve().parent
sys.path.append(str(here / "../../rv32imc/sail"))
from clauses import single_clauses  # noqa: E402, F401

out = pathlib.Path(sys.argv[2])


def copy_model() -> None:
    """Copy the official model to the output directory, and set what the simulator would set."""
    shutil.rmtree(out, ignore_errors=True)
    shutil.copytree(sys.argv[1], out)
    # A command line option of the simulator, false unless --enable-experimental-extensions is given
    old = 'val sys_enable_experimental_extensions = pure "sys_enable_experimental_extensions" : unit -> bool'
    replace("prelude/prelude.sail", old, "val sys_enable_experimental_extensions : unit -> bool\nfunction sys_enable_experimental_extensions() = false")


def between(text: str, start: str, end: str) -> str:
    """Return text from the first start up to the next end, both of which must exist."""
    first = text.index(start)
    return text[first : text.index(end, first)]


def replace(name: str, old: str, new: str, times: int = 1) -> None:
    """Replace old in an output file, where it must occur the given number of times."""
    text = (out / name).read_text()
    if text.count(old) != times:
        sys.exit(f"{sys.argv[0]}: {name} has {text.count(old)} times {old!r}")
    (out / name).write_text(text.replace(old, new))


def use_table() -> None:
    """Replace the official currentlyEnabled by table.sail, which enabled.sh proves equal to it."""
    for path in out.rglob("*.sail"):
        text = path.read_text()
        new = re.sub(r"(?m)^function clause currentlyEnabled\(Ext_\w+\) *=(?:[^\n]*\n)(?:[ \t]+[^\n]*\n)*", "", text)
        if "function clause currentlyEnabled" in new:
            sys.exit(f"{sys.argv[0]}: unexpected text in {path}")
        if new != text:
            path.write_text(new)
    replace("core/extensions.sail", "scattered function currentlyEnabled\n", "")
    replace("core/extensions.sail", "termination_measure currentlyEnabled(ext) = currentlyEnabled_measure(ext)\n", "")
    replace("postlude/insts_end.sail", "end currentlyEnabled\n", "")
    table = (here / "table.sail").read_text()
    # A call with a constant extension becomes the row of that extension: a copy of the whole table for each of the thousands of
    # calls would make the export much too large.  A row that reads registers becomes a function.
    rows = dict(re.findall(r"(?m)^ +(Ext_\w+) *=> (.*),$", table))
    small = ""

    def row(match: re.Match[str]) -> str:
        nonlocal small
        name = match.group(1)
        value = rows.get(name, "false")
        if value in ("true", "false"):
            return value
        if f"w_on_{name}(" not in small:
            small += f"function w_on_{name}() -> bool = {value}\n"
        return f"w_on_{name}()"

    for path in sorted(out.rglob("*.sail")):
        text = path.read_text()
        new = re.sub(r"\bcurrentlyEnabled\((Ext_\w+)\)", row, text)
        if new != text:
            path.write_text(new)
    text = (out / "core/extensions.sail").read_text()
    declared = re.findall(r"(?m)^val currentlyEnabled : .*\n", text)
    if len(declared) != 1:
        sys.exit(f"{sys.argv[0]}: no declaration of currentlyEnabled")
    names = re.findall(r"function (w_on_\w+)", small)
    replace("core/extensions.sail", declared[0], declared[0] + "".join(f"val {name} : unit -> bool\n" for name in names))
    replace("postlude/insts_end.sail", "end execute\n", f"end execute\n\n{table}\n{small}\n")
