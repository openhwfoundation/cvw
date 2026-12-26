#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
"""Check that the state after Sail's own reset is the one the core proof starts from, and satisfies the invariant of step_equiv.sv.

Usage: reset.py <sail-riscv model directory> <output directory> <configuration>

Sail's interpreter runs the official reset() from the initial values of the registers, and prints the registers.  This is one
run, but reset() has no input.  The only changes to the model are three functions that it leaves to the simulator: the
experimental extensions are off, the reservation is not kept, and events are not reported.
"""

import pathlib
import re
import shutil
import subprocess
import sys

out = pathlib.Path(sys.argv[2])
shutil.rmtree(out, ignore_errors=True)
shutil.copytree(sys.argv[1], out)
project = (out / "riscv.sail_project").read_text()
(out / "riscv.sail_project").write_text(project[: project.index("\nunit_tests {")])


def replace(name: str, old: str, new: str) -> None:
    """Replace the only occurrence of old in an output file."""
    text = (out / name).read_text()
    if text.count(old) != 1:
        sys.exit(f"reset.py: {name} does not contain exactly one {old!r}")
    (out / name).write_text(text.replace(old, new))


replace("prelude/prelude.sail", 'val sys_enable_experimental_extensions = pure "sys_enable_experimental_extensions" : unit -> bool', "val sys_enable_experimental_extensions : unit -> bool\nfunction sys_enable_experimental_extensions() = false")
replace("core/events.sail", '= impure {cpp: "event_callback", c: "event_callback"} ', "")
text = (out / "sys/sys_reservation.sail").read_text()
cancel = re.search(r"(?m)^val cancel_reservation = .*\n", text).group(0)
replace("sys/sys_reservation.sail", cancel, "val cancel_reservation : unit -> unit\nfunction cancel_reservation() = ()\n")

# ../core/rv32imc_refine.sv starts in machine mode with 0 in x1-x31 and in every CSR field of csrs_t
ZERO = ["mstatus.bits", "mie.bits", "mtvec.bits", "mscratch", "mepc", "mtval", "mcause.bits", "mcounteren.bits", "mcountinhibit.bits", "minstret"]
ZERO += [f"x{i}" for i in range(1, 32)]
# What the invariant requires of the other registers (OkIn and inv_in in step_equiv.sv)
CHECKS = {
    "cur_privilege": lambda v: v == "Machine",
    "misa.bits": lambda v: int(v, 16) == 0x40101104,
    "mip.bits": lambda v: int(v, 16) & ~0x888 == 0,
    "written_trigger_index": lambda v: v == "None(())",
    "hart_state": lambda v: v == "HART_ACTIVE(())",
    "vtype.bits": lambda v: int(v, 16) & 0x20 == 0,  # assumed by decode_equiv.sv
    **{name: lambda v: int(v, 0) == 0 for name in (*ZERO, "medeleg.bits", "mideleg.bits", "menvcfg.bits", "elp", "minstretcfg.bits")},
    "mhpmevent": lambda v: sum(numbers(v)) == 0,
    "mhpmcounter": lambda v: sum(numbers(v)) == 0,
}


def numbers(vector: str) -> list[int]:
    """Return the 32 elements of a vector."""
    values = [int(n, 16) for n in re.findall(r"0x[0-9A-Fa-f]+", vector)]
    if len(values) != 32:
        sys.exit("reset.py: expected 32 elements")
    return values


script = "".join(f"{command}\n:run\n" for command in ["reset()", *CHECKS]) + ":quit\n"
(out / "script").write_text(script)
run = subprocess.run(
    ["sail", "--no-warn", "--config", str(pathlib.Path(sys.argv[3]).resolve()), "--project", "riscv.sail_project", "--all-modules", "--is", "script"],
    cwd=out,
    capture_output=True,
    text=True,
    check=False,
)
print(run.stdout + run.stderr)
results = re.findall(r"(?m)^Result = (.*)$", run.stdout)
if "Error" in run.stdout + run.stderr or len(results) != len(CHECKS) + 1:
    sys.exit("reset.py: Sail did not run reset() and print every register")
bad = [name for (name, check), value in zip(CHECKS.items(), results[1:]) if not check(value)]
if bad:
    sys.exit(f"reset.py: unexpected value after reset: {', '.join(bad)}")
print("reset.py: PASS")
