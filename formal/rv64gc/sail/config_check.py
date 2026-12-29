#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
"""Check that config/rv64gc/act/sail.json and config/rv64gc/config.vh describe the same processor.

Usage: config_check.py <sail.json as ../../rv32imc/sail/config.py writes it> <config.vh>

Every *_SUPPORTED parameter that names an extension must agree with Sail, and every extension that Sail has on must have such a
parameter or an entry in IMPLIED.  A name that is not known here is an error.
"""

from __future__ import annotations

import json
import re
import sys

sail = json.load(open(sys.argv[1]))
text = re.sub(r"//[^\n]*", "", open(sys.argv[2]).read())
errors = []


def number(value: str) -> int | None:
    match = re.fullmatch(r"(?:\d+)?'([hbd])([0-9a-fA-F_]+)|(\d+)", value.strip())
    if not match:
        return None
    return int(match.group(3)) if match.group(3) else int(match.group(2), {"h": 16, "b": 2, "d": 10}[match.group(1)])


vh = {name: number(value) for name, value in re.findall(r"localparam\s+(?:logic\s*)?(?:\[[^]]*\]\s*)?(\w+)\s*=\s*([^;]+);", text)}


def expect(what: str, found: object, wanted: object) -> None:
    if found != wanted:
        errors.append(f"{what}: Sail {found}, config.vh {wanted}")


def on(name: str) -> bool:
    entry = sail["extensions"][name]
    return entry["supported"] if isinstance(entry, dict) else entry


# Extensions
OTHER = """BUS DCACHE ICACHE VECTORED_INTERRUPTS BIGENDIAN DTIM IROM BOOTROM UNCORE_RAM EXT_MEM EXT_IO CLINT GPIO UART PLIC SDC SPI PWM BPRED E Q""".split()
known = {name.upper(): name for name in sail["extensions"]}
mapped = set()
for param, value in vh.items():
    if not param.endswith("_SUPPORTED") or (name := param.removesuffix("_SUPPORTED")) in OTHER:
        continue
    if name not in known:
        errors.append(f"{param} names no extension of Sail")
        continue
    mapped.add(known[name])
    expect(known[name], on(known[name]), bool(value))
expect("E", sail["base"]["E"], bool(vh["E_SUPPORTED"]))
if vh["Q_SUPPORTED"] or vh["BIGENDIAN_SUPPORTED"]:
    errors.append("Sail has no Q extension and no big-endian mode")
# On in Sail without a parameter of their own, and why
IMPLIED = {
    "A": ["ZAAMO", "ZALRSC"], "B": ["ZBA", "ZBB", "ZBS"], "Zfhmin": ["ZFH"],
    "Svbare": ["S"], "Sstvala": ["S"], "Sstvecd": ["S"], "Sscounterenw": ["S", "ZIHPM"], "Ssccptr": ["S"], "Svade": ["SVADU"],
    "Svvptc": ["S"], "Zic64b": ["ZICBOM"], "Ziccamoa": ["ZAAMO"], "Ziccif": ["ICACHE"], "Ziccrse": ["ZALRSC"],
    "Zihintntl": [], "Zihintpause": [], "Zkt": [], "Ssstrict": [],     # hints, data-independent timing, and "no nonstandard behavior": no state
}
for name, entry in sail["extensions"].items():
    if name in ("C", "V", "Stateen"):
        continue
    if on(name) and name not in mapped:
        if name not in IMPLIED:
            errors.append(f"Sail has {name}, and config.vh does not mention it")
        for param in IMPLIED.get(name, []):
            expect(f"{name}, implied by {param}", True, bool(vh.get(param + "_SUPPORTED")))
expect("V", sail["extensions"]["V"]["support_level"], "Disabled")
for name in ("Smstateen", "Ssstateen"):
    expect(name, sail["extensions"]["Stateen"][name]["supported"], False)
expect("mutable misa", any(isinstance(e, dict) and e.get("mutable_misa") for e in sail["extensions"].values()), False)


# Numbers.  A register field without a parameter is compared by step_equiv.sv.
def bits(value: object) -> int:
    value = value["value"] if isinstance(value, dict) else value
    return value if isinstance(value, int) else int(value.replace("_", ""), 0)


expect("xlen", sail["base"]["xlen"], vh["XLEN"])
expect("PMP entries", sail["memory"]["pmp"]["usable_count"], vh["PMP_ENTRIES"])
expect("PMP grain", sail["memory"]["pmp"]["grain"], vh["PMP_G"])
expect("cache block", 8 << sail["platform"]["cache_block_size_exp"], vh["DCACHE_LINELENINBITS"])
expect("cache block", 8 << sail["platform"]["cache_block_size_exp"], vh["ICACHE_LINELENINBITS"])
expect("counters", bits(sail["base"]["writable_hpm_counters"]), (1 << vh["COUNTERS"]) - 1)
expect("physical address", sail["memory"]["physaddr_bits"], 56)
expect("ASID", sail["memory"]["asidlen"], 16)
expect("CLINT", bits(sail["platform"]["clint"]["base"]), vh["CLINT_BASE"])

# Memory map: each region of Sail against the regions of config.vh.  access_equiv.sv compares the attributes.
regions = [(bits(r["base"]), bits(r["size"]), r["attributes"]["mem_type"]) for r in sail["memory"]["regions"]]
devices = [n for n in ("CLINT", "GPIO", "UART", "PLIC", "SDC", "SPI", "PWM", "EXT_IO") if vh[n + "_SUPPORTED"]]
for name in ("BOOTROM", "UNCORE_RAM"):
    if (vh[name + "_BASE"], vh[name + "_RANGE"] + 1) not in [r[:2] for r in regions]:
        errors.append(f"Sail has no region like {name}")
io = [r for r in regions if r[:2] not in [(vh[n + "_BASE"], vh[n + "_RANGE"] + 1) for n in ("BOOTROM", "UNCORE_RAM")]]
for name in devices:
    if not any(base <= vh[name + "_BASE"] and vh[name + "_BASE"] + vh[name + "_RANGE"] < base + size for base, size, _ in io):
        errors.append(f"Sail has no region that holds {name}")
if vh["DTIM_SUPPORTED"] or vh["IROM_SUPPORTED"] or vh["EXT_MEM_SUPPORTED"] or len(io) != 1:
    errors.append("unexpected memory regions")

print(*[f"config_check.py: {e}" for e in errors], sep="\n", end="\n" if errors else "")
print(f"config_check.py: {len(mapped)} extensions, {len(devices)} devices and {len(regions)} regions compared")
sys.exit(bool(errors))
