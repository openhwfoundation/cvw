#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
"""Some harnesses have lines in the place of RTL wiring: commit_equiv.sv of ../fpu and core_ctl.sv of ../mmu.  Ask the same of the RTL in the whole core.

Usage: glue.py --steps | glue.py <coreall's refine.smt2> <FPU's design of model_equiv> <MMU's lsu_walk.smt2> <MMU's pma_equiv.smt2> <work directory>

same  z3 looks for a cycle in which the line gives another value than the RTL.  Nothing is assumed about the state
rule  z3 looks for a cycle that breaks a rule which no theorem has, in a state where all assertions and assumptions of the design hold.
      The design's own induction proves these assertions, so the rule holds as far as its theorems do
stop  z3 looks for a cycle that stops the run for a reason that needs translation, although satp.MODE is Bare.  The run stops by an assumption, so the assertions and
      assumptions hold only in the cycle before.  In the same way it looks for a step of the specification to a state that ../sail does not allow
empty z3 looks for a cycle that an assumption leaves out.  Nothing else is assumed
hold  z3 looks for a cycle with the stall and without reset after which the result has changed
certificate.py asks CaDiCaL the same about the .il files beside the designs.
"""

import re
import subprocess
import sys
from pathlib import Path

from certificate import Problem, aiger, certify, wires_of

CSR = "dut.priv.priv.csr"
VALID = "(and {dut.InstrValidM} (not {dut.StallW}) (not {dut.FlushW}))"
SAME = [
    ("commit_equiv.sv InstrValidNotFlushedM", f"{{{CSR}.InstrValidNotFlushedM}}", VALID),
    ("commit_equiv.sv CSRUWriteM", f"{{{CSR}.csru.csru.CSRUWriteM}}", f"(and {{dut.CSRWriteM}} {VALID})"),
    ("commit_equiv.sv WriteMSTATUSM", f"{{{CSR}.csrsr.WriteMSTATUSM}}", f"(and {{dut.CSRWriteM}} {VALID} (= {{dut.PrivilegeModeW}} #b11) (= {{{CSR}.CSRAdrM}} #x300))"),
    ("commit_equiv.sv WriteSSTATUSM", f"{{{CSR}.csrsr.WriteSSTATUSM}}", f"(and {{dut.CSRWriteM}} {VALID} (not (= {{dut.PrivilegeModeW}} #b00)) (= {{{CSR}.CSRAdrM}} #x100))"),
    ("commit_equiv.sv mretM and sretM need PrivilegedM", f"(and (or {{{CSR}.csrsr.mretM}} {{{CSR}.csrsr.sretM}}) (not {{dut.PrivilegedM}}))", "false"),
    ("commit_equiv.sv RetM of hazard.sv", "{dut.hzu.RetM}", f"(or {{{CSR}.csrsr.mretM}} {{{CSR}.csrsr.sretM}})"),
    ("commit_equiv.sv TrapM of csrsr.sv and hazard.sv", f"(= {{{CSR}.csrsr.TrapM}} {{dut.TrapM}} {{dut.hzu.TrapM}})", "true"),
    ("commit_equiv.sv IllegalIEUFPUInstrD", "{dut.ieu.IllegalIEUFPUInstrD}", "(and (or {dut.IllegalBaseInstrD} {dut.ifu.decomp.decomp.IllegalCompInstrD}) {dut.IllegalFPUInstrD})"),
    ("commit_equiv.sv DivBusyE of hazard.sv", "{dut.hzu.DivBusyE}", "false"),
]
HOLD = [
    ("core", "core_ctl.sv SquashSCW", "dut.StallW", "dut.SquashSCW"),
    ("core", "core_ctl.sv MDUResultW", "dut.StallW", "dut.MDUResultW"),
    ("core", "core_ctl.sv and commit_equiv.sv ReadDataW", "dut.StallW", "dut.ReadDataW"),
    ("fpu", "core_ctl.sv FIntResM", "dut.StallM", "dut.FIntResM"),
    ("fpu", "core_ctl.sv FIntDivResultW", "dut.StallW", "dut.FIntDivResultW"),
    ("fpu", "core_ctl.sv FCvtIntResW", "dut.StallW", "dut.FCvtIntResW"),
]
D = "dut.lsu.bus.dcache.dcache"
MISS = "{dut.lsu.DTLBMissOrUpdateDAM}"
FAULT = "(or {dut.lsu.LSULoadPageFaultM} {dut.lsu.LSUStoreAmoPageFaultM} {dut.lsu.LSULoadAccessFaultM} {dut.lsu.LSUStoreAmoAccessFaultM} {dut.lsu.LoadMisalignedFaultM} {dut.lsu.StoreAmoMisalignedFaultM})"
OWN = "(not {reset}) (not {dut.lsu.SelHPTW})"
CACHE = f"(and (not {{{D}.FlushStage}}) (not (and (= {{{D}.CacheRW}} #b00) (= {{{D}.CMOpM}} #x0))))"
BUS = "(not (= {dut.lsu.LSUHTRANS} #b00))"
CHECKER = "dut.lsu.dmmu.dmmu.pmp.pmpchecker"


def entry(i):
    """asm_read of pmp_on.sv for entry i"""
    cfg, adr = f"{{{CHECKER}.PMPCFG_ARRAY_REGW}}", f"{{{CHECKER}.PMPADDR_ARRAY_REGW}}"
    napot = f"(= ((_ extract {8 * i + 4} {8 * i + 4}) {cfg}) #b1)"
    return f"(ite {napot} (and (= ((_ extract {8 * i + 3} {8 * i + 3}) {cfg}) #b1) (= ((_ extract {54 * i + 2} {54 * i}) {adr}) #b111)) (= ((_ extract {54 * i + 3} {54 * i}) {adr}) #x0))"


W = "dut.dmmu.dmmu"
# an access in M ends, and its translation gives an address
OWNS = "{Commit} {DataOn} {MemM} (not {EarlyM}) (not {dut.priv.priv.InterruptM}) (= ((_ extract 57 56) {D1M}) #b00)"
RULES = [  # design, step, what may not happen, each part of it that has to be possible alone
    ("core", "no data access goes to the cache on a TLB miss or an update of A or D", f"(and {OWN} {MISS} {CACHE})", [f"(and {OWN} {MISS})", f"(and {OWN} {CACHE})"]),
    ("core", "no data access goes to the cache on a page, access or misaligned fault", f"(and {OWN} {FAULT} {CACHE})", [f"(and {OWN} {FAULT})", f"(and {OWN} {CACHE})"]),
    ("core", "the data bus is idle on a TLB miss or an update of A or D", f"(and {OWN} {MISS} {BUS})", [f"(and {OWN} {MISS})", f"(and {OWN} {BUS})"]),
    ("core", "the data bus is idle on a page, access or misaligned fault", f"(and {OWN} {FAULT} {BUS})", [f"(and {OWN} {FAULT})", f"(and {OWN} {BUS})"]),
    ("core", "asm_read of pmp_on.sv holds for csrm.sv", f"(and (not {{reset}}) (not (and {' '.join(entry(i) for i in range(16))})))", ["(not {reset})"]),
    (
        "core",
        "the translation of an access keeps bits 11 to 0 of the address, also if the access faults",
        f"(and (not {{reset}}) {OWNS} (not (= ((_ extract 11 0) {{D1M}}) ((_ extract 11 0) {{MemAdrM}}))))",
        [f"(and (not {{reset}}) {OWNS} {{DataFaultM}})", f"(and (not {{reset}}) {OWNS} (not {{DataFaultM}}))"],
    ),
    (
        "lsu",
        "asm_kind of pmp_on.sv holds in lsu_walk.sv",
        f"(and (not {{reset}}) (or {{{W}.ExecuteAccessF}} (and {{{W}.ReadAccessM}} (not {{{W}.WriteAccessM}}) (= ((_ extract 3 3) {{{W}.CMOpM}}) #b1))))",
        [f"(and (not {{reset}}) {{{W}.ReadAccessM}})"],
    ),
]
# A run with satp.MODE = Bare since reset has only the exclusions Withdrawn and SpillLost.  This is an induction over the cycles: in the first cycle after reset
# nothing walks, and if nothing walks in one cycle, then nothing walks in the next one.  In both, none of the five other exclusions stops the run
BARE = "(= ((_ extract 63 60) {dut.SATP_REGW}) #x0)"
LASTBARE = "(= ((_ extract 63 60) (last {dut.SATP_REGW})) #x0)"
NEEDS = ["LostFault", "WalkMoves", "WfiLimit", "TypeLost", "ModeMix"]
WALKS = "{Walking} {WalkPend} {WalkWroteA}"
STOPS = [
    (
        "no walk and no stop that needs translation in the first cycle after reset",
        f"(and (not {{reset}}) (last {{reset}}) (last {{ResetQ}}) (or {' '.join(f'{{{x}}}' for x in NEEDS)} {WALKS}))",
        ["(and (not {reset}) (last {reset}) (last {ResetQ}))"],
        "after",
    ),
    (
        "without translation the run stops only at Withdrawn and SpillLost, and nothing walks",
        f"(and (not {{reset}}) {BARE} {LASTBARE} (not (last {{Walking}})) (not (last {{WalkPend}})) (or {' '.join(f'{{{x}}}' for x in NEEDS)} {WALKS}))",
        [f"(and (not {{reset}}) {BARE})", *(f"(and (not {{reset}}) {{{x}}})" for x in NEEDS)],
        "after",
    ),
]
# The proofs of ../sail are about one step from a state that is legal: OkIn and inv_in of step_equiv.sv, res_in of atomic_equiv.sv.  Here: the state of the
# specification in the core is legal after reset, and each cycle keeps it so.  Bits 63:56 of mhpmevent are missing here: the specification holds what software
# writes there, and Sail 0.  spec_on.sv shows that no other result depends on them
CSRS = [(x, 1) for x in "MIE SIE MPIE SPIE SPP MPRV SUM MXR TVM TW TSR".split()]
CSRS = [("Priv", 2), *CSRS, ("MPP", 2), ("FS", 2), ("Medeleg", 16), ("Mideleg", 12), ("IE", 12), ("IPsw", 12), ("Mcounteren", 32), ("Scounteren", 32), ("Inhibit", 32)]
CSRS += [(x, 64) for x in "Mtvec Stvec Mscratch Sscratch Mepc Sepc Mcause Scause Mtval Stval Menvcfg Senvcfg Stimecmp Satp".split()]
CSRS += [("PmpCfg", 128), ("PmpAddr", 864), ("Frm", 3), ("Fflags", 5), ("Instret", 64), ("Event", 1856)]  # csrs_t of rv64gc_spec.sv, the highest bits first


def csr(name, high, low):
    """bits of a field of SpecCSR"""
    names = [n for n, _ in CSRS]
    start = sum(w for _, w in CSRS[names.index(name) + 1 :])
    return f"((_ extract {start + high} {start + low}) {{SpecCSR}})"


def is_zero(name, *ranges):
    return " ".join(f"(= {csr(name, high, low)} #b{'0' * (high - low + 1)})" for high, low in ranges)


def legal_state():
    mode = csr("Satp", 63, 60)
    yield f"(not (= {csr('Priv', 1, 0)} #b10)) (not (= {csr('MPP', 1, 0)} #b10))"
    for x in ("Mtvec", "Stvec"):
        yield f"{is_zero(x, (1, 1))} (or {is_zero(x, (0, 0))} {is_zero(x, (5, 2))})"
    yield f"{is_zero('Mcause', (62, 5))} {is_zero('Scause', (62, 5))} {is_zero('Mepc', (0, 0))} {is_zero('Sepc', (0, 0))} {is_zero('Inhibit', (1, 1))}"
    for i in range(0, 128, 8):
        yield f"{is_zero('PmpCfg', (i + 6, i + 5))} (not (= {csr('PmpCfg', i + 4, i + 3)} #b10)) (not (= {csr('PmpCfg', i + 1, i)} #b10))"
    yield f"{is_zero('Menvcfg', (60, 8), (3, 1))} (not (= {csr('Menvcfg', 5, 4)} #b10)) {is_zero('Senvcfg', (63, 8), (3, 1))} (not (= {csr('Senvcfg', 5, 4)} #b10))"
    yield f"(or {' '.join(f'(= {mode} #x{m})' for m in '089a')})"
    yield is_zero("Medeleg", (14, 14), (11, 10), (0, 0))
    yield " ".join(is_zero(x, (11, 10), (8, 6), (4, 2), (0, 0)) for x in ("Mideleg", "IPsw"))
    yield is_zero("IE", *((i, i) for i in range(0, 12, 2)))
    yield "(= ((_ extract 0 0) {SpecPC}) #b0)"
    yield f"(or (not {{SpecResv}}) (= ((_ extract 52 24) {{SpecResvAdr}}) #b{16:029b}))"  # a doubleword from 0x80000000 to 0x87FFFFFF


LEGAL = f"(and {' '.join(legal_state())})"
LASTLEGAL = LEGAL.replace("{SpecCSR}", "(last {SpecCSR})").replace("{SpecPC}", "(last {SpecPC})").replace("{SpecResvAdr}", "(last {SpecResvAdr})").replace("{SpecResv}", "(last {SpecResv})")
STOPS += [
    ("after reset the specification is in a state that ../sail allows before a step", f"(and (last {{reset}}) (not {LEGAL}))", ["(and (last {reset}) (not {reset}))"], "after"),
    (
        "every cycle of the core keeps the specification in such a state",
        f"(and {LASTLEGAL} (not {LEGAL}))",
        [f"(and {LASTLEGAL} (last {{Commit}}) (last {{SpecResv}}) (= {csr('Satp', 63, 60)} #xa) (= {csr('PmpCfg', 7, 0)} #x9f))"],
        "after",
    ),
]
EMPTY = [("pma", "req_never of pma_equiv.sv leaves out nothing", "req_never")]
# (step, design, what may not happen, what has to be possible, form of certificate.py: "" all assumptions and all assertions of the design hold, "after" they
# hold in the cycle before, "free" nothing is assumed)
ASK = []
for step, left, right in SAME:
    # the second query: the line is not a constant (where it is one, the RTL's side can be it at all)
    ASK.append((step, "core", f"(not (= {left} {right}))", [f"(= {left} {right})"], "free"))
for which, step, stall, result in HOLD:
    change = f"(not (last {{reset}})) (not (= (last {{{result}}}) {{{result}}}))"
    ASK.append((step + " stays while its stage stalls", which, f"(and {change} (last {{{stall}}}))", [f"(and {change} (not (last {{{stall}}})))"], "free"))
for which, step, never, parts in RULES:
    ASK.append((step, which, never, parts, ""))
for step, never, parts, form in STOPS:
    ASK.append((step, "core", never, parts, form))
if sys.argv[1] == "--steps":
    for line in (*(a[0] for a in ASK), *(e[1] for e in EMPTY)):
        print(f"glue: {line}\ncertificate glue: {line}")
    sys.exit()
paths = dict(zip(("core", "fpu", "lsu", "pma"), map(Path, sys.argv[1:5])))
design = {k: p.read_text(errors="replace") for k, p in paths.items()}
top = {k: re.search(r"^; yosys-smt2-topmod (\S+)", t, re.M)[1] for k, t in design.items()}
work = Path(sys.argv[5])
(work / "cert").mkdir(parents=True, exist_ok=True)
bad = 0


def ask(step, which, queries, number):
    """queries: (text, answer that is wanted)"""
    global bad
    answers = []
    for i, (text, _) in enumerate(queries):
        path = work / f"{number}.{i}.smt2"
        path.write_text(f"{design[which]}\n{text}\n(check-sat)\n")
        run = subprocess.run(["timeout", "900", "z3", path], capture_output=True, text=True, check=False)
        answers.append(run.stdout.strip()[:200] or "timeout")
    good = answers == [a for _, a in queries]
    bad |= not good
    print(("PASS" if good else "FAIL"), "glue:", step if good else f"{step}: {' '.join(answers)}: see {path}", flush=True)


def wire(which, text):
    """{x} is the wire x in the cycle s, and (last {x}) the one in the cycle before, which is r"""
    text = re.sub(r"\(last \{([^}]*)\}\)", lambda m: f"(|{top[which]}_n {m[1]}| r)", text)
    return re.sub(r"\{([^}]*)\}", lambda m: f"(|{top[which]}_n {m[1]}| s)", text)


# one AIGER file for all questions about a design
aags = {}
for which in ("core", "fpu", "lsu"):
    try:
        aags[which] = aiger(paths[which].with_suffix(".il"), work / f"cert/{which}", wires_of(t for a in ASK if a[1] == which for t in (a[2], *a[3])))
    except Problem as e:
        print(f"no AIGER file of {which}: {e}")
for n, (step, which, never, parts, form) in enumerate(ASK):
    t = top[which]
    head = f"(declare-const s |{t}_s|)\n(assert (|{t}_h| s))\n"
    if form == "after" or "(last " in never:
        head += f"(declare-const r |{t}_s|)\n(assert (and (|{t}_h| r) (|{t}_t| r s)))\n"
    if form != "free":
        s = "r" if form == "after" else "s"
        head += f"(assert (and (|{t}_a| {s}) (|{t}_u| {s})))\n"
    ask(step, which, [(f"{head}(assert {wire(which, text)})", answer) for text, answer in [(never, "unsat"), *((p, "sat") for p in parts)]], f"ask{n}")
    kind = form and f"{form}-"
    bad |= not certify(f"glue: {step}", work / f"cert/ask{n}", paths[which].with_suffix(".il"), [f"{kind}no:{never}", *(f"{kind}some:{p}" for p in parts)], aag=aags.get(which))
for n, (which, step, name) in enumerate(EMPTY):
    t = top[which]
    number = re.search(rf"^; yosys-smt2-assume (\d+) {name}$", design[which], re.M)[1]
    head = f"(declare-const s |{t}_s|)\n(assert (|{t}_h| s))\n"
    ask(step, which, [(f"{head}(assert (not (|{t}_u {number}| s)))", "unsat"), (f"{head}(assert (|{t}_u {number}| s))", "sat")], f"empty{n}")
    bad |= not certify(f"glue: {step}", work / f"cert/empty{n}", paths[which].with_suffix(".il"), [f"empty:{name}"])
sys.exit(bad)
