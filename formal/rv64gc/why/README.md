# Why the run of the core proof stops: only for the reasons that are written down

<!-- SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1 -->

coreall.sha256 names the version of ../coreall that this part is about.

## What a user of the core may rely on

**A program that uses no SINVAL.VMA with rs2 other than x0, no page with a memory type (PBMT), no WFI in user mode or under mstatus.TW = 1 that waits until its time limit, and no use of translation in two of the modes Sv39, Sv48 and Sv57 without a full SFENCE.VMA in between, on a core whose input `ExternalStall` stays low, runs without any exclusion.**
So every claim of ../coreall holds for all of its run, and the assumption `asm_scope` of that proof is not needed (`thm_why_none`, and the build `program`).

Each condition, exactly. All of them count from reset, and each is on the program, on its page tables or on an input:

| Condition | in why.svh |
|---|---|
| `ExternalStall` is low in every cycle after reset | `StallSeen` |
| no legal SINVAL.VMA with rs2 other than x0 is the next instruction of the program in M, in supervisor mode with translation on. One that traps as illegal (mstatus.TVM = 1), one in machine mode and one with rs2 = x0 are allowed | `SinvalSeen` |
| no WFI reaches its time limit, with translation on: in user mode, or in supervisor mode with mstatus.TW = 1, none waits 65536 cycles without an interrupt that ends it. WFI in supervisor mode with TW = 0, as an operating system uses it, may wait for any time | `WfiSeen` |
| no page-table entry that a walk reads has V = 1 and bits 62:61 other than 0, in a leaf, or in any entry of the last level. The value of menvcfg.PBMTE does not matter. Walks for fetches on a wrong path count too, so this is a condition on every page table that satp points to | `TypeSeen` |
| between two SFENCE.VMA with rs2 = x0 that retire (rs1 may be any), translation is on with at most one of the values Sv39, Sv48 and Sv57 of satp.MODE. "On" means supervisor or user mode, or machine mode with mstatus.MPRV = 1 and MPP below M. SINVAL.VMA is not counted as such a fence, also with rs2 = x0 | `TwoModes` |

What the last one means for software: change the mode in machine mode with MPRV = 0 and execute SFENCE.VMA before translation is on again, or go through Bare and execute it there. Supervisor mode that writes Sv48 over Sv39 breaks the condition whatever fence follows, because the SFENCE.VMA itself is fetched with the new mode through the old TLB.

"The next instruction of the program" is the one at the PC of the specification, with a fetch that did not fault. An interrupt may come before it retires, so it counts from the time it is in M.

## The reason for each exclusion

Each claim holds in the cycle of the exclusion itself. "Now" is that cycle.

| Exclusion | happens only if | claim |
|---|---|---|
| `Withdrawn` | `ExternalStall` was high in the cycle before. The instruction in M is still the same one, an interrupt was about to be taken in that cycle, and now the specification has no interrupt that is pending and enabled | `thm_why_withdrawn`, `thm_why_gone` |
| `LostFault` | `ExternalStall` was high in the cycle before, and M still has the same load, store or CBO, with satp.MODE other than Bare | `thm_why_lostfault` |
| `SpillLost` | `ExternalStall` is high now, a trap comes now, and M has a load or store that crosses a 64-byte line, or an instruction whose fetch faulted and whose bits look like one | `thm_why_spilllost` |
| these three | not at all while `ExternalStall` has been low in every cycle since reset | `thm_why_nostall` |
| `WalkMoves` | M has a legal SINVAL.VMA with rs2 other than x0, in supervisor mode with translation on, while the walker works for a fetch | `thm_why_walkmoves` |
| `ModeMix` | translation was on with two of the values Sv39, Sv48 and Sv57 of satp.MODE of the specification since the last SFENCE.VMA with rs2 = x0 that retired | `thm_why_modemix` |
| `WfiLimit` | M has a WFI, in user mode, or in supervisor mode with mstatus.TW = 1, that has waited 65536 cycles, and translation is on | `thm_why_wfilimit` |
| `TypeLost` | a walk has read, since reset, a valid entry with bits 62:61 other than 0: a leaf, or any entry of the last level; and translation is on | `thm_why_typelost` |

About `SpillLost`: the faulted fetch is a real case, not only one of the model (`cov_spillbits`; and in Verilator a store across a line, on a page that PMP locks without X). In that simulation the trap CSRs, a dirty line of the cache and the target of the store had the right values, for each position of a stall of 1 to 3 cycles.

About `TypeLost`:

- The values 1, 2 and 3 all do it, and with menvcfg.PBMTE = 0 as well as 1. `tlbcontrol.sv` puts out the PBMT bits at each hit and does not look at PBMTE. With PBMTE = 0, and for the value 3, the access has a page fault, so the exclusion is wider there than it would have to be.
- A valid entry at the last level that is no leaf goes into the TLB too. Its lookup has a page fault, because R, W and X are 0.
- A wrong path can cause it: `cov_typewrong` is the fetch behind a branch that is always taken, on a page that the program never uses.
- `thm_why_entry`: the entry that the walker gets from cacheable memory is the one in the memory of the program. A page table in a device gives what the bus returns.

## How it is proved

../coreall assumes `~Undefined`, so the cycle of an exclusion cannot be seen there. `patch.py` changes a copy of its text at build time, and stops if the text has another form:

1. Every claim gets the condition `~Undefined`, so it says the same as before.
2. Build `scope`: `asm_scope` assumes only that no exclusion happened in an earlier cycle. Build `program`: `asm_scope` is gone, and the conditions of the table above are assumed in its place (`asm_program`).
3. `why.svh` is included: the history of the inputs and the program, the claims, and their covers.
4. The model of the TLB gets one more rule: it gives no memory type unless an entry with one was written since reset. `tlb_pbmt.sv` proves the rule for both TLBs of the RTL, with any inputs.

In both builds all claims are proved again, those of ../coreall too.

| File | |
|---|---|
| why.svh, why_guides.svh | the claims; programs for the covers and mutants |
| patch.py, build.sh, coreall.sha256 | the changed copy of ../coreall |
| tlb_pbmt.sv, tlb_pbmt.sh | the rule of the TLB |
| cover.sh | each exclusion happens in a run from reset, and good programs exist |
| mutants.sh | for each exclusion one change to the RTL that raises it for another reason, and one for the rule of the TLB |
| check.sh | everything; mutants with MUTANTS=1 |

## Assumptions

- `asm_reset`, as in ../coreall: the run starts in reset, and each reset lasts at least three cycles. In `tlb_pbmt.sv` only that the run starts in reset.
- `asm_scope` in the build `scope`: no exclusion in an earlier cycle. It defines the run that is looked at: up to and with the first exclusion.
- `asm_program` in the build `program`: the conditions of the first table. The program, its page tables and the surroundings of the core must keep them.
- Everything that ../coreall trusts: its models, proved in the other directories, and the tools.

The covers and mutants assume more, to make the search shorter. Each such run is still one of the core with the models of ../coreall, except that the cover of `WfiLimit` and one mutant use a time limit of 8 cycles in place of 65536.
In simulation of the unmodified RTL, `WalkMoves`, `ModeMix`, `LostFault` and `SpillLost` have been seen too.
