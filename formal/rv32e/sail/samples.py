#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
"""Run random RV32E programs on the unmodified Sail simulator, and write what each instruction did for samples_equiv.sv.

Usage: samples.py <configuration> <output directory>

The proofs use an extract of the Sail model with a hand-written memory path and step function.  These samples compare that
extract with the whole model, in the configuration of rv32e.json, whose memory is one RAM over all 2^32 addresses.  A program
runs until it traps or reaches the instruction limit.  Addresses, jump targets and encodings are partly wrong on purpose, so
that many programs end in an illegal instruction or a misaligned access.
For each instruction class it writes <class>.svh, a table with one line for each executed instruction.
"""

import pathlib
import random
import re
import struct
import subprocess
import sys

PROGRAMS = 400
LIMIT = 60  # instructions for each program
PER_KIND = 16  # samples to keep for each instruction, and for each reason to trap
ILLEGAL = 100  # and of illegal instructions
BASE = 0x80000000
LOADS = {"lb": 0, "lh": 1, "lw": 2, "lbu": 4, "lhu": 5}
STORES = {"sb": 0, "sh": 1, "sw": 2}
BRANCHES = {"beq": 0, "bne": 1, "blt": 4, "bge": 5, "bltu": 6, "bgeu": 7}
IMMS = {"addi": 0, "slti": 2, "sltiu": 3, "xori": 4, "ori": 6, "andi": 7}
SHIFTS = {"slli": (1, 0), "srli": (5, 0), "srai": (5, 32)}
OPS = {"add": (0, 0), "sub": (0, 32), "sll": (1, 0), "slt": (2, 0), "sltu": (3, 0), "xor": (4, 0), "srl": (5, 0), "sra": (5, 32), "or": (6, 0), "and": (7, 0)}
KINDS = [*LOADS, *STORES, *BRANCHES, *IMMS, *SHIFTS, *OPS, "lui", "auipc", "jal", "jalr", "fence", "fence.tso"]
TRAPS = ["illegal-instruction", "misaligned-load", "misaligned-store/amo", "misaligned-fetch", "m-call", "software-breakpoint"]


def field(value: int, high: int, low: int) -> int:
    return value >> low & (1 << high - low + 1) - 1


def itype(op: int, f3: int, rd: int, rs1: int, imm: int) -> int:
    return field(imm, 11, 0) << 20 | rs1 << 15 | f3 << 12 | rd << 7 | op


def stype(f3: int, rs1: int, rs2: int, imm: int) -> int:
    return field(imm, 11, 5) << 25 | rs2 << 20 | rs1 << 15 | f3 << 12 | field(imm, 4, 0) << 7 | 0x23


def branch(f3: int, rs1: int, rs2: int, imm: int) -> int:
    return field(imm, 12, 12) << 31 | field(imm, 10, 5) << 25 | rs2 << 20 | rs1 << 15 | f3 << 12 | field(imm, 4, 1) << 8 | field(imm, 11, 11) << 7 | 0x63


def jal(rd: int, imm: int) -> int:
    return field(imm, 20, 20) << 31 | field(imm, 10, 1) << 21 | field(imm, 11, 11) << 20 | field(imm, 19, 12) << 12 | rd << 7 | 0x6F


def program(rng: random.Random) -> list[int]:
    """Return the words of a random program."""
    words: list[int] = []
    for rd in range(1, 16):
        value = rng.choice([0, 1, 0x7FFFFFFF, 0x80000000, 0xFFFFFFFF, rng.getrandbits(8), rng.getrandbits(32), rng.getrandbits(32), rng.getrandbits(32)])
        words += [field(value + 0x800, 31, 12) << 12 | rd << 7 | 0x37, itype(0x13, 0, rd, rd, value)]
    for _ in range(LIMIT):
        kind = rng.choice([*KINDS, "random"] if rng.random() < 0.97 else ["random", "ecall", "ebreak"])
        rd, rs1, rs2 = (rng.randrange(16) for _ in range(3))
        imm = rng.choice([rng.getrandbits(12), rng.randrange(-8, 8)])
        near = 4 * rng.randrange(1, 4) + (2 if rng.random() < 0.02 else 0)  # a jump forward, or rarely to a misaligned target
        if kind in LOADS or kind in STORES:
            size = 1 << (LOADS | STORES)[kind] % 4
            if rng.random() < 0.95:  # make the address aligned
                rs1 = rs1 or 1
                words.append(itype(0x13, 7, rs1, rs1, -4))
                imm &= -size
            words.append(itype(0x03, LOADS[kind], rd, rs1, imm) if kind in LOADS else stype(STORES[kind], rs1, rs2, imm))
        elif kind in BRANCHES:
            words.append(branch(BRANCHES[kind], rs1, rng.choice([rs1, rs2]), near))
        elif kind in IMMS:
            words.append(itype(0x13, IMMS[kind], rd, rs1, imm))
        elif kind in SHIFTS:
            words.append(itype(0x13, SHIFTS[kind][0], rd, rs1, SHIFTS[kind][1] << 5 | rng.randrange(32)))
        elif kind in OPS:
            words.append(OPS[kind][1] << 25 | rs2 << 20 | rs1 << 15 | OPS[kind][0] << 12 | rd << 7 | 0x33)
        elif kind in ("lui", "auipc"):
            words.append(rng.getrandbits(20) << 12 | rd << 7 | (0x37 if kind == "lui" else 0x17))
        elif kind == "jal":
            words.append(jal(rd, near))
        elif kind == "jalr":  # auipc, then a jump relative to it with an odd offset, whose bit 0 is dropped
            rs1 = rs1 or 1
            words += [rs1 << 7 | 0x17, itype(0x67, 0, rd, rs1, near + 4 + rng.randrange(2))]
        elif kind.startswith("fence"):
            words.append(0x8330000F if kind == "fence.tso" else itype(0x0F, 0, 0, 0, rng.getrandbits(8)))
        elif kind == "random":  # a word near a real one, often illegal
            words.append(rng.choice(words) ^ 1 << rng.randrange(32) if rng.random() < 0.5 else rng.getrandbits(30) << 2 | 3)
        else:
            words.append(0x00000073 if kind == "ecall" else 0x00100073)
    return words


def elf(segments: list[tuple[int, bytes]]) -> bytes:
    """Return an RV32E executable with these segments, which starts at BASE."""
    header = struct.pack("<4sBBBBB7xHHIIIIIHHHHHH", b"\x7fELF", 1, 1, 1, 0, 0, 2, 243, 1, BASE, 52, 0, 8, 52, 32, len(segments), 0, 0, 0)
    offset = 52 + 32 * len(segments)
    table = data = b""
    for address, content in segments:
        table += struct.pack("<IIIIIIII", 1, offset + len(data), address, address, len(content), len(content), 7, 4)
        data += content
    return header + table + data


def class_of(word: int) -> str:
    """Return the class of a word, as in sail_equiv.sv.  A word outside every class goes to one that has to refuse it."""
    f3 = field(word, 14, 12)
    op = {0x13: "shiftimm" if f3 in (1, 5) else "imm", 0x33: ("addsub", "shift", "slt", "slt", "logic", "shift", "logic", "logic")[f3]}
    return ({0x37: "jump", 0x17: "jump", 0x6F: "jump", 0x67: "jump", 0x63: "jump", 0x03: "load", 0x23: "store"} | op).get(word & 0x7F, "fence")


config, out = sys.argv[1], pathlib.Path(sys.argv[2])
out.mkdir(parents=True, exist_ok=True)
rng = random.Random(2234)
samples: dict[str, list[tuple[str, str]]] = {}  # instruction, or reason to trap: the class and the line of each sample
STEP = re.compile(r"\[\d+\] \[M\]: 0x([0-9A-F]{8}) \(0x([0-9A-F]{8})\) (\S+)")

for number in range(PROGRAMS):
    code = struct.pack(f"<{n}I", *words) if (words := program(rng)) and (n := len(words)) else b""
    low = rng.randbytes(256)
    # the first program is one load from address 0, which the memory map of a real platform would refuse
    segments = [(0, low), (BASE, struct.pack("<I", 0x00002283) + code if number == 0 else code)]
    path = out / "program.elf"
    path.write_bytes(elf(segments))
    command = ["sail_riscv_sim", "--config", config, "--inst-limit", str(LIMIT + 30), "--trace-instr", "--trace-gpr", "--trace-mem", "--trace-exception", "--disable-trap-loop-detection", path]
    result = subprocess.run(command, capture_output=True, text=True)
    if result.returncode != 0:
        sys.exit(f"samples.py: sail_riscv_sim failed: {(result.stdout + result.stderr)[-500:]}")
    memory = {address + i: byte for address, content in segments for i, byte in enumerate(content)}
    regs = [0] * 16
    text = result.stdout
    steps = list(STEP.finditer(text))
    for step, following in zip(steps, [*steps[1:], None]):
        pc, word, name = int(step[1], 16), int(step[2], 16), step[3]
        if following is None and "handling exc#" not in text[step.end() :]:
            break  # the last one: its next PC is not known
        events = text[step.end() : following.start() if following else len(text)]
        trap = re.search(r"handling exc#(\S+)", events)
        write = re.search(r"(?m)^x(\d+) <- 0x([0-9A-F]+)$", events)
        access = re.search(r"(?m)^mem\[([RW]),0x([0-9A-F]+)\] (?:->|<-) 0x([0-9A-F]+)$", events)
        # XIn is packed with x15 first
        before = "".join(f"{value:08x}" for value in reversed(regs[1:]))
        adr = data = size = loaded = 0
        if access:
            adr, data, size = int(access[2], 16), int(access[3], 16), len(access[3]) // 2
            loaded = sum(memory.get((adr & ~3) + i, 0) << 8 * i for i in range(4))
            if access[1] == "R" and data != loaded >> 8 * (adr & 3) & (1 << 8 * size) - 1:
                sys.exit(f"samples.py: program {number} loads {access[0]}, but its memory holds {loaded:08x}")
            if access[1] == "W":
                memory |= {adr + i: field(data, 8 * i + 7, 8 * i) for i in range(size)}
        if write:
            regs[int(write[1])] = int(write[2], 16)
        after = "".join(f"{value:08x}" for value in reversed(regs[1:]))
        load, store = (int(bool(access) and not trap and access[1] == way) for way in "RW")
        next_pc = 0 if trap else int(following[1], 16)
        fields = f"32'h{word:08x}, 32'h{pc:08x}, 480'h{before}, 32'h{loaded if load else 0:08x}, 1'b{int(not trap)}, 32'h{next_pc:08x}, 480'h{after}"
        fields += f", 1'b{load}, 1'b{store}, 32'h{adr:08x}, 3'd{size}, 32'h{data if store else 0:08x}"
        samples.setdefault(trap[1] if trap else name, []).append((class_of(word), f"'{{{fields}}}"))
        if trap:
            break

if missing := [kind for kind in KINDS + TRAPS if kind not in samples]:
    sys.exit(f"samples.py: no sample of {' '.join(missing)}, but of {' '.join(samples)}")
lines: dict[str, list[str]] = {}
for kind, found in samples.items():
    for name, line in rng.sample(found, min(len(found), ILLEGAL if kind == "illegal-instruction" else PER_KIND)):
        lines.setdefault(name, []).append(line)
for name, table in lines.items():
    (out / f"{name}.svh").write_text(f"localparam int N = {len(table)};\nlocalparam sample_t TABLE [N] = '{{\n  " + ",\n  ".join(table) + "\n};\n")
print(f"samples.py: {sum(map(len, samples.values()))} instructions in {PROGRAMS} programs, {sum(map(len, lines.values()))} samples")
print(", ".join(f"{len(found)} {kind}" for kind, found in samples.items()))
