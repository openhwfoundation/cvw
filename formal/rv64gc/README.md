# Proof that the rv64gc core does what the Sail RISC-V model says

<!-- SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1 -->

**All parts have passed together.** On 2026-12-28 one run of `check.sh` built and checked every part from source in one tree: all 1618 steps passed, in 9 hours 20 minutes with 4 jobs.
The statement below also rests on the arguments on paper and the other points under *What you have to trust*. One thing is open and not part of the statement: the peripherals.
Since that run six steps were added to `units`, a second solver for each step that rested on one, so there are 1624 now. They passed when the scripts that have them were run again (`idiv.sh`), not in a complete run. Otherwise only comments, documentation, messages, default paths and white space have changed.
The changes that must be caught (`MUTANTS=1`) were not part of that run; they ran before, part by part.

## The statement

Take `wallypipelinedcore` with `config/rv64gc`, unchanged. Hold `reset` high for at least three cycles. From then on, compare the core with the official Sail RISC-V model 0.17.1, configured by `config/rv64gc/act/sail.json`:

> The core retires or traps instructions one at a time, in the order in which Sail steps through them. After each one, x1–x31, f0–f31, the program counter, the privilege mode, the CSRs and every doubleword of memory are what Sail's `try_step` gives from the state before it, but for the legal choices below.
> Each load or store to a peripheral that does not trap makes exactly one bus transfer, with the right address, size and data.
> The next instruction retires or traps after a bounded number of cycles in which the bus is ready, `ExternalStall` is low and no WFI waits: 252 with translation off, 3108 with it on, and up to 6400 more while a FENCE.I is in the memory stage.

- **Which programs.** Any program of any length, in machine, supervisor and user mode, with any instruction word, until the first event under *Where the statement stops*. A program that keeps the five conditions listed there meets none of these events, and the statement holds for its whole run. Included are misaligned accesses, floating point, self-modifying code with FENCE.I, page tables that the program writes itself (Bare, Sv39, Sv48, Sv57, with A and D set by hardware), PMP, and interrupts at any time, all of them together.
- **Which machine.** RV64IMAFDC with Zfh, Zfa, Zcb, Zicond, the Zb and Zk extensions of the configuration, Zicbom, Zicboz, Zicbop, Sstc, Svadu, Svinval, Svnapot and Svpbmt (limited, see `TypeLost`), both caches, both TLBs, the page-table walker, the branch predictor and the bus unit. Any bus and stall timing.
- **From what start.** The registers, CSRs and PC (0x80000000) that reset gives. Caches, TLBs and branch predictor are empty or arbitrary, and memory is arbitrary.
- **Floating point.** Sail calls SoftFloat, which is not part of its text. Results and flags are compared with the IEEE rules written in ACL2 (`../fp`) instead. The table in `fpu/CONTRACT.md` names the theorem for each instruction.
- **Page tables.** A load, store or CBO that walks the page table uses the table that is in memory then. An access that hits in a TLB, and every fetch, uses the table of some moment since the last fence that covers the address. That holds for every program; the last step of its proof is on paper. It is what Sail's `try_step` gives, with the table that is in memory at that step, if software executes the fence that the ISA asks for (SFENCE.VMA, or its Svinval form) between a change of a page table and its use. Only this comparison needs that condition: the claims on registers, memory, order, faults and time in `coreall` and `mmu` hold without it, for the translations that the core used.
- **What Sail is told.** The values of `mcycle`, `time` and the event counters, the data that a peripheral returns, the cycle in which an interrupt is taken, and how long WFI waits.
- **Legal choices.** Where the ISA allows several results and the two differ, Sail continues from the core's result. These four deserve a look:
  - *A store that crosses a cache line and does not complete.* Its first part can be in memory although a trap is taken instead of the store. For a fault in the other part, the privileged specification says that a portion of a misaligned store that passes its check may become visible (PMP, *Priority and Matching Logic*, and the page-fault rules of the Supervisor chapter). The same happens if an interrupt comes between the parts; misaligned stores are not guaranteed to be atomic, and the store is executed again if the handler returns to it.
  - *The reservation after an SC that traps.* The core ends it, but keeps it if the fault comes from the page-table walk. Sail keeps it in both cases. An SC may always fail.
  - *A and D bits.* The core sets them when it walks, so they change between two instructions, and not in the step of the instruction. A can be set for a fetch on a wrong path. A and D can be set for an access that then does not retire, because an interrupt or a later fault comes. The ISA allows both. The specification takes these updates from the walker, and `mmu` proves that each is the right entry with only A or D added.
  - *An access that crosses a cache line inside one page.* The core translates each line for itself, so the two parts can go to different pages if the page table changed without a fence. Sail translates the page once.

  The full lists are the tables in `sail/README.md` and `coreall/README.md`.

## Where the statement stops

Nothing is claimed from the first of these events until the next reset. [RTL_PROBLEMS.md](RTL_PROBLEMS.md) describes the RTL bugs and names their issues. `check.sh` prints the assumption for each (class d of `join/ledger.txt`).
`why` proves that each comes only for the reason in the second column.

| Name | Comes only if | What it is |
|---|---|---|
| `SpillLost` | A trap comes in a cycle in which `ExternalStall` is high, and the memory stage has a load or store that crosses a cache line, or an instruction with a fetch fault whose bits look like one | **RTL bug**: a store can overwrite another line. No harm is known in the case of the fetch fault |
| `Withdrawn` | `ExternalStall` was high in the cycle before and held an instruction that was about to take an interrupt, and now no interrupt is pending and enabled | **RTL bug**, known: the instruction can be lost |
| `LostFault` | `ExternalStall` was high in the cycle before and held a load, store or CBO with satp.MODE other than Bare, whose walk has a fault | **RTL bug**: the trap is lost and the walk repeats. A program from reset can repeat it without end. See [RTL_PROBLEMS.md](RTL_PROBLEMS.md) |
| `WalkMoves` | A legal SINVAL.VMA with rs2 ≠ x0 is in the memory stage, in supervisor mode with translation on, while the walker works for a fetch | **RTL bug**: the fetch goes on during its own walk |
| `ModeMix` (T5) | Translation was on in two of the modes Sv39, Sv48 and Sv57 since the last SFENCE.VMA with rs2 = x0 that retired | **RTL bug**: the address can be wrong. The ISA does not ask for this fence |
| `WfiLimit` | A WFI has waited 65536 cycles with translation on, in user mode or in supervisor mode with mstatus.TW = 1 | Limit of the proof |
| `TypeLost` | A walk, also one for a fetch on a wrong path, has read a valid entry with bits 62:61 other than 0 in a leaf or at the last level, whatever menvcfg.PBMTE is, and satp.MODE is not Bare | Limit of the proof: the cache contract does not cover an address that is used cached and uncached |
| `Alias` | An uncached store to memory that can be cached | The same limit in `mmu`. `TypeLost` comes first |

**A run in which all of this holds meets none of them** (`thm_why_none`). Each line counts from reset; `why/README.md` has the exact words.

1. The input `ExternalStall` is low in every cycle after reset.
2. No legal SINVAL.VMA with rs2 ≠ x0 gets to the memory stage as the next instruction of the program, in supervisor mode with translation on. It counts even if an interrupt comes before it retires. One with rs2 = x0, one in machine mode, and one that traps because of mstatus.TVM are allowed.
3. No WFI waits until its time limit of 65536 cycles with translation on, in user mode or in supervisor mode with mstatus.TW = 1. In supervisor mode with TW = 0, as an operating system uses it, it may wait for any time.
4. No walk reads a valid entry with bits 62:61 (PBMT) other than 0 in a leaf, or in any entry of the last level, whatever menvcfg.PBMTE is. Walks for a fetch on a wrong path count, so this is a condition on every page table that satp points to.
5. Between two SFENCE.VMA with rs2 = x0 that retire, translation is on in at most one of the modes Sv39, Sv48 and Sv57. A mode in satp counts only while translation is on: in supervisor or user mode, or in machine mode with mstatus.MPRV = 1 and MPP below M. SINVAL.VMA is not such a fence. So software has to change the mode in machine mode with MPRV = 0 and execute SFENCE.VMA before translation is on again, or go through Bare. Supervisor mode that writes Sv48 over Sv39 breaks the condition whatever fence follows.

## Conditions

| Name | On | Condition | Reason |
|---|---|---|---|
| R1 | reset | Each reset lasts three cycles or more, and the run starts with one | The instruction cache needs them. Accepted for this proof |
| B1 | memory, bus | A burst returns what was last written. No DMA and no second hart | The caches do not watch the bus |
| FENCE.I | software | It is executed between a store and the fetch of what was stored | As in the ISA. Before it, a fetch may return any value that memory has had |
| SFENCE.VMA | software | It, or its Svinval form, is executed between a change of a page table and its use | As in the ISA. Needed only for the comparison with Sail's translation: see *Page tables*. In the ledger it is `one_page`, for a misaligned access that crosses a cache line inside a page, and a part of `walk_answers` |
| hart, HTIF | Sail | Hart 0, and the host interface of Sail's simulator is off | The core has neither |
| no SSIP input | platform | Nothing outside raises a supervisor software interrupt | The core has no such input |

The condition `vtype` (legal value, proved for the reset state, and no instruction writes it) is printed as well, and `asm_program` of `why`, which is the list of five conditions above.

## The parts

| Directory | What it proves | Passed in the complete run |
|---|---|---|
| `coreall` | The pipeline runs each instruction as a one-step specification says, with models of its large blocks, and the bound on progress | 84 steps |
| `why` | The reason for each event at which the statement stops, and that a program with the five conditions meets none | 43 steps |
| `sail` | One step of the specification is one step of Sail | 166 steps |
| `cache` | Both caches with their bus controllers, and the bus unit, are their models | 45 steps |
| `mmu` | TLBs, walker, PMA and PMP checks are Sail's translation and checks | 155 steps |
| `units` | Integer instructions, multiplier, divider and decompressor give Sail's results | 759 steps, 765 now |
| `fpu` | A floating-point instruction does the same in the pipeline as alone | 84 steps |
| `../fp/acl2`, `../fp/acl2-divsqrt` | An instruction alone gives the IEEE result | 2 steps, one for each set of books |
| `reading` | ACL2 and Yosys read the same FPU | 29 steps |
| `join` | What each part assumes, another one proves, under conditions that hold when it is used | 228 steps, on the outputs of the parts above |

The other steps check that each part is there and ends without an error, and that no source changed.
`join/ledger.txt` has every assumption and what proves it, in five classes. Only c (conditions) and d (exclusions) are left, and no assumption is in class e (nobody proves it). `check.sh` prints them.

## What you have to trust

1. **Tools.** Yosys with yosys-slang, Sail's SystemVerilog backend with the repairs in `../common` and `sail/exceptions.py`, and Sail's interpreter for the reset state. Steps marked CHECKED have a certificate that `cake_lpr` accepted, and `check.sh` fails if a step that needs one has none. ACL2 and its reader VL for floating point; ACL2 checks the proofs of its solver.
2. **One solver, for the steps that have neither a certificate nor a second solver.** There is none now; `check.sh` would print each by name (ONE SOLVER). Covers are not counted: they only show that the proofs are not empty. The cover of `WfiLimit` in `why` is made with a time limit of 8 cycles in place of 65536, because a search cannot go that far, so it does not show a run with the real limit. The proofs of `why` have the real limit.

   The facts on whole-number division in `units` have two solvers that calculate with whole numbers, cvc5 and z3, because the others do not finish.

   In `join` one claim has two solvers and no certificate: the map `units/uf.v` for `*`, `/` and `%` agrees with the real operators. z3 and Bitwuzla find that by rewriting. A SAT solver cannot do it for multipliers of 304 bits and dividers of 128 bits.

3. **Exporters and stand-ins.** The scripts that take clauses out of the Sail text, and the hand-written Sail in `units/sail`, `mmu/sail` and `sail`. Their headers list every change.
4. **Rules that this proof states itself.** The IEEE rules in `../fp/acl2/rvfp.lisp` and `../fp/acl2-divsqrt`, and `fpu/fround_spec.sv` for FROUND and FROUNDNX. A person has to compare them with the standard.
5. **Arguments on paper.** `check.sh` prints those of the ledger as PAPER:
   - *Translation.* Each link has a theorem: the TLBs and the walker get the address, the CSRs and the fences of the instruction; the walker reads the entries that Sail's walk reads, from the memory of the program; a hit gives what the walk gave that filled the entry; and Sail's walk gives the same. That together they make the answer of Sail's walk for each access is said in words (`walk_answers`).
   - *The two readings of the FPU*: how the comparison of one cycle in `reading` and the ACL2 theorems are joined.
   - *Page types*: `sail` takes every page as PMA. The run stops at any other (`TypeLost`).
   - One arbitrary doubleword stands for all of memory; a block may be replaced by a model that allows all that the block does; equal states and equal steps give equal runs.
6. **This statement**, which says in words what the theorems `thm_*` of the parts say.

## What is not covered

- **`src/uncore` and everything else outside the core**: the values that peripherals return, the interrupts that they raise, RAM, and the AHB fabric. The core ignores `HRESP`.
- **What `config.vh` and `sail.json` do not share.** The CLINT has 0x10000 bytes in Wally and 0xC0000 in `sail.json`. Sail has an interrupt generator at 0x0C000000, inside Wally's PLIC. The boot ROM (0x1000–0x1FFF) can be executed in Wally and only read in Sail. Wally faults where no device is. `sail/README.md` lists the addresses exactly.
- That a pending interrupt is taken within some time, that a waiting WFI ends, and that a loop of LR and SC succeeds.
- What `mhpmcounter3`–`31` count, and how `time` advances.
- Debug, synthesis, physical timing, and any other configuration.
- Errors of the Sail model. If it and the ISA manual differ, this proof follows Sail.

## Running it

```bash
./check.sh --steps                        # the names of all steps
./check.sh <sail-riscv> <output> <jobs>   # everything from source; exit 0 only if every step of every part passed
```

The tools are those of `../install-tools.sh`. ACL2 8.7 is needed too: `ACL2_DIR` names a directory with `sbcl` and `bld/acl2-8.7`, by default `acl2` beside the sail-riscv checkout. `install-tools.sh` does not install it; `../fp/acl2/README.md` lists the books that must be certified.
`MUTANTS=1` also checks that changes to the RTL and to the specification are caught. `ONLY="fpu reading"` runs some parts and always ends with an error.
The disk for the certificates is 30 GiB for each job, and at most 120.

`RESUME=1`, with the same three arguments, goes on after a run that was interrupted. It keeps a part only if that part had passed as a whole, every part before it is kept too, and nothing has changed since: the sources, the programs, `MUTANTS`, and every file of its output, all compared by sha256. From the first part that does not fit, everything runs from nothing.
Each step that was kept says so, with the start of the run that it comes from, and the last line is then `ALL STEPS PASSED, but not in one run`, with the names of these parts. No run starts while a program of an old one still works in the same output directory. Do not use it through `formal-wally`, whose report has no place for this remark.
Plan for ten hours with 4 jobs on 16 processors: `coreall` and `sail` take over two hours each, `why` and `units` over one, and the books of `../fp` about 50 minutes. Each ACL2 book may use 12 GB of memory, and as many run at a time as there are jobs.

## Changes that are caught

Every part has a list of changes to the RTL or to the specification that must make it fail (`mutants.sh`, or `MUTANTS=1`). For `coreall` all 90 changes were run on the final text, and none was missed:

| Changes | Caught by |
|---|---|
| 86 | a program from reset that breaks a claim |
| 2 for PMP (`pmp_low`, `pmp_cbo`) | the separate proof of the PMP check, `pmp.sh` |
| 2 (`sret_spp`, `counteren`) | the induction only: the proof fails, but the search from reset, with a limit of three hours, found no program (nothing up to steps 45 and 38) |

`why` has 8 changes: 7 break its claims in a program from reset, and 1 breaks the proof about the TLB. One of them (`wfi_always`) also uses the time limit of 8 cycles.

Five more changes in `coreall` and eight in the specification for `sail`, chosen without regard to these lists, were tried on the final text. All were caught.

The scripts for the changes in `mmu`, `units`, `coreall`, `why` and a part of `fpu` do not run the same search on the unchanged RTL as a control. These controls are being run now.

These changes were a search for weak spots in the proof, not a measure of how many bugs it finds. A test with real bugs that were fixed in the past has not been finished.
