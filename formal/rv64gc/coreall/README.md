# Refinement proof of the rv64gc core with floating point and translation

<!-- SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1 -->

models/ has copies of the cache models (contract version 4) and the MMU models (contract version 7). `models.sha256` names them.

## Claim

`wallypipelinedcore` with the unchanged config/rv64gc implements the one-step machine in `rv64gc_spec.sv`, `rv64gc_fpspec.sv` and `rv64gc_priv.sv`: RV64I, F, D, Zfh, Zfa, Zca, Zcd, Zcb, M, Zicond,
the integer bit-manipulation and crypto instructions, LR, SC, the AMOs, FENCE, FENCE.I, CBO.ZERO, CBO.CLEAN, CBO.FLUSH, CBO.INVAL, the prefetches, all CSRs, exceptions, interrupts at any time, ECALL, EBREAK, MRET, SRET, WFI, SFENCE.VMA and Svinval,
in machine, supervisor and user mode, with PMP, misaligned accesses included, and with satp.MODE = Bare, Sv39, Sv48 or Sv57.
Each instruction that leaves M has the PC, the instruction word, the operands, the register and CSR results, the trap, the next PC and the memory effect that the machine
gives it. Memory is followed at one arbitrary doubleword, so the claim holds for each.
When FENCE.I, CBO.CLEAN or CBO.FLUSH leaves M, the memory on the bus holds the current value: of every doubleword (`thm_clean`), or of the line of the instruction (`thm_cbo`).

The run stops, and nothing is claimed from then on, when

- a load, a store or any fetch, also one on a wrong path, gets a page with a memory type (PBMT) other than PMA (`TypeLost`). This is a limit of this proof, not a problem of the RTL: such a page can make the RAM uncached, and the cache contract does not cover one address used both ways;
- **WalkMoves, an RTL bug**: SINVAL.VMA with rs2 other than x0 makes the ITLB miss for one cycle but does not flush the fetch. If the fetch is on a global page, it goes on during its own page-table walk. Seen on the unmodified RTL: page faults at mapped addresses,
  and a wrong line in the data cache (../RTL_PROBLEMS.md). Every other SINVAL.VMA is inside the claim;
- **ModeMix, an RTL bug**: a TLB that was last written in one of the modes Sv39, Sv48 and Sv57 is used or written in another one, and SFENCE.VMA with rs2 = x0 has not emptied it since (T5 in ../mmu/CONTRACT.md, version 6). `req_samemode` is the condition in the text of ../mmu, and an assertion here.
  The RTL can translate to a wrong address then. The ISA does not ask software for this fence, so such a program is a correct one that this proof says nothing about. `cov_modes` shows that a change from Sv39 to Sv48 with the fence stays inside the claim;
- `WfiLimit`: the time limit of WFI ends in the middle of the walk of the next fetch, 65536 cycles after the WFI reached M;
- the fault of a page-table walk for a load or store comes while `ExternalStall` holds M, and its trap goes away (`LostFault`). The access walks and faults again;
- an interrupt that is pending while `ExternalStall` holds M goes away before it is taken (`Withdrawn`). This is a known problem of the RTL;
- **a trap comes in a load or store that crosses a cache line while `ExternalStall` holds M (`SpillLost`). This is an RTL bug: a store can overwrite another line.**
  ../RTL_PROBLEMS.md describes it. For an interrupt in that place no wrong result is known, because the flush stays on, but the access breaks requirement R5 of the
  cache contract. The case can come into the proof when `align.sv` is repaired.

`thm_dropped`, `thm_exmoves`, `thm_exspill` and `thm_exwfi` prove that every cycle that the proofs in ../mmu exclude is one in which this run has stopped, too.

### Floating point

For each instruction with a floating-point opcode that leaves M:

- it is legal exactly when rv64gc_fpspec.sv says so (`thm_trap`, `thm_mtrap`), and an illegal one traps with the same cause and mtval as any other;
- the FPU was given this instruction word, the frm, and the operands from the FP and integer registers of the specification (`thm_fpop`);
- the FP register or the integer register gets F of those, or the NaN-boxed value of a load (`thm_fregs`, `thm_regs`);
- fflags, frm and mstatus.FS (`thm_env`, `thm_csrs`), the memory (`thm_mem`), device transfers (`thm_once`, `thm_xfer`, `thm_strb`, `thm_wdata`), traps and the next PC are those of the specification.
  FLH, FLW, FLD, FSH, FSW and FSD go through the same claims as the integer accesses, misaligned ones and those that cross a cache line included;

F is an unknown function of the instruction word, frm and the operands: `thm_fpop` says what F was applied to, and ../fpu/CONTRACT.md names the theorem that says what F is.
The operands and the result of F are whole 64-bit registers. So the check that a narrow operand is NaN-boxed, and the boxing of an arithmetic result, belong to F: they are not claims of this directory,
and the comparison of rv64gc_fpspec.sv with Sail does not cover them. The theorems in ../fpu/CONTRACT.md do, because they too are about whole registers (`unbox` and `box` in acl2/rvfp.lisp, Sail's `nan_box` in ../fpu/sail, fround_spec.sv).

### Translation

The specification takes the translation of each address as an input: page fault, access fault of the walk, or the physical address. The proof gives it the answer of the TLB or of the walker that the pipeline used for exactly this address (`thm_offset`, `thm_offset2`, `thm_offsetf` and `thm_offsetf2`: with the same offset in the page, for both lines of an access or instruction that crosses a line).
The claims in translation.svh say that this is the address, satp, privilege and status of the instruction that retires (`thm_ask_*`, `thm_seen_*`), with no SFENCE.VMA in between, and that an SFENCE.VMA or SINVAL.VMA reaches both TLBs before it retires (`thm_fenced`).
The answer itself, a page fault included, is thus an input from the RTL here, also for FP loads and stores. What is proved here is that it was asked for the right address and state, and is used for the right instruction. That it is the right answer is the claim of ../mmu:
it proves that these answers are those of Sail's `translateAddr`, and that a walk reads what the data cache returns; `thm_mem` here proves that this is the memory of the program.
When the walker sets an A or D bit, the change comes between two instructions: before the one in M, or directly after it if that has already used the doubleword.

Not claimed:

- **Agreement with Sail** is not a claim of this directory. The specification files are transcribed, from the ISA manual and from the text of the Sail model. ../sail compares them with the Sail model: a complete run, all 166 steps,
  with rv64gc_spec.sv, rv64gc_priv.sv, rv64gc_fpspec.sv and pmp_model.sv byte-identical to the ones here. Its README lists the assumptions, and what it leaves out:
  - what a floating-point instruction computes, which flags it raises, and the NaN boxing of its operands and result (../fpu/CONTRACT.md names the theorems for these);
  - the walk of the page tables, and the A and D bits that it writes (../mmu compares them with Sail);
  - pages with a memory type (PBMT) other than PMA, where the run here stops (`TypeLost`);
  - the values that peripheral registers return, and what mhpmcounter3 to 31 count;
  - when the core takes an interrupt: Sail takes it at once, and the specification here states when the core may;
  - `one_page`: if the two 64-byte blocks of an access are in one page, both are assumed to get the same translation. If the page table changes without SFENCE.VMA, the two answers can differ, and that case is not compared.
- That an interrupt is taken within some time, or that a waiting WFI ends. `thm_intnow` says only where an enabled interrupt may wait: at a WFI that
  has waited, at a load or store, and while the instruction cache or its bus is busy.
- Values of the event counters mhpmcounter3 to 31 beyond `thm_hpm`, which only limits how each may change. mcycle (`thm_cycle`) and minstret (`thm_instret`) are
  specified exactly: a write to minstret replaces the increment of that instruction. The known problem that it does not do so fully was not seen with XLEN = 64.
- What a fetch from the tracked doubleword returns after a store or CBO.ZERO changed it and before the next FENCE.I.
- That LR and SC succeed at some time.

## Progress

`thm_progress`: at most `Limit` counted cycles pass before the next instruction retires or traps, for every value of satp, page-table walks included.

| Limit | when |
|---|---|
| 252 | satp.MODE = Bare (`thm_bare`) |
| 3452 | satp.MODE = Bare, while a FENCE.I is in M (`thm_bare`) |
| 252 + 408 | loads and stores are translated but fetches are not (machine mode with mstatus.MPRV) |
| 252 + 408 + 2448 = 3108 | fetches and data are translated |
| 6400 more, or 3200 more if fetches are not translated | while a FENCE.I is in M |

A walk takes at most 204 counted cycles (WALK): 33 for each of five levels, and 39 for the leaf and the write of its A and D bits. 408 is two walks, one for each half of an access that crosses a line.
2448 is twelve: three for each of four fetches. A walk for the fetch behind a FENCE.I makes the core flush the data cache once more, which is the second 3200.
The bounds are safe and not tight.

`thm_falls` gives the reason, and is the stronger claim: a rank falls in each counted cycle, and never rises, until an instruction retires. It is made of the open work of both caches, the arbiter, the divider, the place of the oldest
instruction, the state of the walker, and the number of walks that may still start.

Conditions, all of them:

- The first cycle after reset starts the count.
- A cycle counts when the bus is ready (`HREADY`), `ExternalStall` is low, and the specification has no WFI that waits. The first two are inputs of the core.
  So a program goes on when such cycles come again and again. Nothing is said about how long the bus or `ExternalStall` takes.
- A WFI waits when the specification has a WFI in M that was fetched without a fault, no enabled interrupt is pending, and the time limit of WFI, where the mode has one, is not over. No stall signal of the RTL
  is part of this, so any other wait of the RTL is counted, and `thm_falls` fails if it does not end. `thm_waits` proves that the RTL waits (`WaitM`) in exactly these cycles and never at a bubble.
  The one exception is counted: the bits of a fetch that faulted may look like WFI, and `WaitM` is 1 while its trap is taken.
- Floating-point instructions are not left out, in any stage. One in E waits only for the divider (`CostDiv`: at most P.FPDUR iterations for divide and square root). `FPUStallD` holds D only while an instruction in E writes the register, so it ends when E moves.
  In M and W a floating-point instruction waits only for its load or store and for the walks of that, like any other instruction.
- A retirement or trap (`Commit`) starts the count again. `thm_commit` proves that each is that of an instruction for which the IFU has finished a fetch, at the PC of the specification, and that no fetch is used twice.
  A bubble cannot clear the count. `thm_instr` says that the instruction is the one in memory at that PC.
- Nothing is claimed after the run has stopped (the list above). For progress these matter: **`LostFault`**: with `ExternalStall` high in each cycle in which a walk reports its fault, the access walks and faults for ever.
  The claim leaves this case out. `thm_trapwaits` proves that this is the only way: a trap in M waits only in a cycle with `ExternalStall`, and if it is low in one cycle in which the fault is reported, the trap is taken there. `Withdrawn`, `SpillLost`, `WalkMoves`, `WfiLimit`, `TypeLost` and `ModeMix` are left out as well.
- Not claimed: that a waiting WFI ends, that an interrupt is taken in some time, or that a loop of LR and SC ends.

Covers: `cov_both` and `cov_goeson`, a load in user mode that is fetched through a walk of five levels (Sv57) and reads through another one, and the instruction after it; `cov_fdivgo`, a floating-point divide that ran in a counted cycle during a page-table walk, and retires;
`cov_fwalkgo`, the instruction after a floating-point load that needed a walk; `cov_waited`.
Mutants (`# Progress` in mutants.sh): a stuck arbiter, a stuck bus controller, five changes to the walker, one of these five again with a floating-point load (`f_walk845`), a stall of D by a bubble in the FPU's hazard unit, a stall of E by a floating-point instruction that waits in D,
SFENCE.VMA that waits for an interrupt (with and without a change that hides it from `thm_intnow`), a WFI that waits although an interrupt is pending, and bubbles that retire. The search from reset looks at `thm_falls`, which fails in the first cycle in which the core stops, long before the bound itself is passed.

## Where Wally makes another choice than Sail

This list comes from reading the Sail text, before the comparison. The comparison in ../sail is done, and its README has the list of the differences that it allows for ("Where Wally and Sail make different choices"): for what is compared there, that list counts. The ISA manual allows the choices below, except where a question is noted.

| Place | Wally | Sail |
|---|---|---|
| mtvec, stvec | modes 2 and 3 become 0 and 1; a vectored base is aligned to 64 bytes | keeps the old value for a reserved mode; the alignment is configurable |
| mcause, scause | bits 62:5 of a written value are dropped | may keep the old value for an unknown cause |
| medeleg, mideleg | only bits B3FE and 222 can be written | masks are configurable |
| menvcfg, senvcfg | CBIE = 10 keeps the old field | configurable, one of the settings is the same |
| mip with menvcfg.STCE = 1 | a write clears the stored software bit of STIP | keeps it |
| WFI | also times out in user mode with mstatus.TW = 0 | configurable |
| misa | read only | writable bits are configurable |
| reservation | one doubleword; every SC ends it, and an SC that traps too; other traps, MRET and SRET keep it | configurable size and ends |
| misaligned atomic | access fault, in every region | configurable |
| atomic outside the RAM | access fault | from the memory attributes of the configuration |
| CBO outside the RAM, also in the boot ROM | store access fault | from the memory attributes of the configuration |
| access that must set A or D, but whose own address fails the PMP or PMA check | access fault without the update; if the trap has to wait for the instruction cache, the update can come first | update, then the access fault |
| SC with a page fault or access fault of the page-table walk | keeps the reservation; an SC with a fault of its own ends it | configurable |
| load or store that crosses a 64-byte line inside one page | each line is translated for itself; if the page table changed without SFENCE.VMA, the two answers can differ | translates the page once |
| CBO.INVAL in machine mode, or with CBIE = 11 | drops the line, so the doubleword may go back to the value in memory | changes nothing |
| store that crosses a cache line | the first part may be in memory although the instruction traps, for a fault of the second part **or an interrupt** | the whole store happens or none of it. The privileged specification allows this for PMP faults. **Whether it is acceptable for an interrupt is a question for the reader** |

## Files

| File | Content |
|---|---|
| rv64gc_spec.sv | the specification of one instruction, without its privileged part |
| rv64gc_priv.sv | the specification of CSRs, traps, interrupts, MRET, SRET, WFI and the fences of privileged code |
| rv64gc_refine.sv | the core beside the specification: theorems `thm_*`, invariants `inv_*` |
| `*_model.sv`, bpred_models.sv, any.sv | what replaces a block of the RTL; ../join/ledger.txt says who proves each |
| models.sha256 | the model files that other directories prove: ../cache, ../mmu (tlb_on_model.sv, tlb_page.sv, tlb_leaf.sv) and ../fpu (fpu_model2.sv, fregfile_model.sv, fregfile_shim.sv, fp_class.sv). build.sh stops if a file is not the one named here. mul_model.sv and unit_models.sv have no second copy: ../units proves its claims about the RTL, not about these files |
| build.sh, induct.py, check.sh | build, one-step induction with one query for each assertion, everything together |
| rv64gc_fpspec.sv | which FP instructions exist, and what each reads and writes |
| free_in_reset.py | makes the copies of the models for the steps with reset = 1 |
| translation.svh | the claims that each translation was asked for the instruction that uses it; from ../join |
| covers.svh, covers_fp.svh, cover.sh, mutants.sh | runs from reset that must exist, and RTL changes that must be caught |
| regfile.sh, regfile_equiv.sv | the register file equals its model |
| pmp.sh, pmp_equiv.sv | pmpchecker.sv equals pmp_model.sv |

The specification instance reads the operands of the pipeline instead of its own registers, and `thm_ops` proves in every cycle that both are the same. `thm_csrs` and the theorems after it do this for the CSRs.
pmp_model.sv makes the permissions one uninterpreted function: induct.py tells the solver that equal inputs give equal results, at all 11 places and in both cycles.
`thm_*`, `inv_*` and the requirements `req_*` of the cache contract are proved together, each one assuming all of them in the cycle before.

## How the FP part of the invariant works

- E: `inv_fluE`, no instruction in M writes an operand of the FP instruction in E; `inv_fopsE`, so its operands after forwarding are those of the specification. Once a division has started, the operands are the registered ones, and M is empty (`inv_div`).
- M: `inv_fponM`, `inv_fpM`, the tag in M belongs to the instruction there. `inv_fcE`, `inv_fcM` give the controls of the FPU and those that it gives to the IEU.
- W: `thm_fregs` and `thm_regs` look at the register files after the write of this cycle, so an instruction in W needs no invariant.

## Assumptions

| Assumption in rv64gc_refine.sv | Reason | Who must prove it |
|---|---|---|
| `asm_reset`: the run starts in reset, and **every reset lasts at least three cycles** | R1 of the cache contract. The theorem starts after such a reset | Nobody: it is a condition on the reset input of the chip, accepted for this proof |
| `asm_scope`: the run stops in the cases listed above | The theorem claims nothing from then on | Nobody: it limits the claim, and later stages reduce it |

The `assume` lines in covers.svh only guide a search from reset (macro GUIDE) and are not in the proof; check.sh checks that the netlist has only the two above.

What the FP part trusts, and where it is proved:

| Used here | Condition here | Proved in | Condition there |
|---|---|---|---|
| fpu_model2.sv in place of fpu.sv | every cycle with reset = 0, any input. In a cycle with reset = 1 no output is relied on: see below | ../fpu/model.sh (model2_equiv.sv) | any input; the run starts with reset = 1 (`asm_reset` gives this). The values are compared in cycles with reset = 0, the control outputs in every cycle after the first |
| the results in M and W are F of the tag | the instruction in M is a legal FP one (`TagM.On`), and only results that it delivers | ../fpu/pipe.sh | any legal FP instruction, among any others, with any stalls and flushes, reset = 1 in the first cycle; only delivered results |
| fregfile_model.sv in place of fregfile.sv | any inputs | ../fpu/regs.sh (fregfile_equiv.sv) | any inputs from reset |
| what F is, for each class | operands, word and frm of the tag | theorems named in ../fpu/CONTRACT.md | see there. The step from those proofs to pipe.sh is an argument on paper |

pipe.sh also relies on a division leaving E only when it is finished. It proves that with the RTL of hazard.sv, and `thm_fdone` proves it again here for the whole core.

**Cycles with reset = 1.** Not every output of the cache, TLB, multiplier and FPU models is compared with the RTL there. free_in_reset.py makes a copy of each model that gives any value on
every output while reset is 1. With these copies check.sh proves the first cycle again, and every step that has reset = 1 in the cycle before or after it (`induct.py -r`).
The steps with reset = 0 in both cycles do not see a difference. The models of the register files are compared during reset too, and the PMP function has no clock.

Trusted as well:

- Each model; ../join/ledger.txt says who proves it. The caches with their bus interfaces and the passage of all transfers through `ebu` are proved in ../cache:
  this proof uses cache_model.sv and cache_env.sv of version 4 of its contract unchanged, and proves the requirements `req_*` in them. ../mmu proves the TLB and the PMA and PMP checks.
- `rv64gc_spec.sv` uses the RTL module `decompress`. The units directory compares it with Sail.
- Yosys and yosys-slang, which make the netlist for both solvers. The solver bitwuzla does not have to be trusted for the inductions: check.sh solves the core, the steps into and out of reset,
  the PMP checker and both register files again with CaDiCaL, and `cake_lpr` checks the proofs (`certify.sh`, the steps "certificate ... base" and "step"). Trusted there are
  Yosys' translation to an AIGER file, `../../common/induct.py` and uf_cnf.py, which write the CNF files, and `cake_lpr`. The covers rest on bitwuzla alone.

check.sh proves the core step in four shares, each for a quarter of the claims, and prints CHECKED only when all four are. With two at a time this takes 46 minutes at the lowest priority on a busy machine;
the proofs have 3 to 17 GB each. In one piece, with an earlier section Progress, it took 1 h 50 min for CaDiCaL and 27 min for `cake_lpr`, with a proof of 51 GB, and `cake_lpr` needed a heap of more than 4096 MiB.
certify.sh asks for the free disk space first, writes the proofs next to its results, deletes them at the end, and stops a proof that gets larger than its limit.

**Two readings of the RTL.** The proofs here read the RTL with yosys-slang, and the ACL2 proofs of the FPU read it with VL and SV. ../reading compares the two readings for one clock cycle, for the whole FPU and the hazard unit: all 29 steps pass.
Its README says: "if ACL2 proves that a net has a value of 0 or 1 in some cycle of its run, the netlist of yosys has that value there". Still on paper, in the words of that README:

- the induction over the cycles: "This induction is an argument here, and not a formal proof.";
- the product of the FMA: "`fmamult` is not compared by a solver", but as text;
- under "Not covered": "That the run of the ACL2 theorems (reset, one instruction, inputs) is the run of the copy `b` in `fpu/pipe_equiv.sv`: the table in `fpu/CONTRACT.md` says it input by input.";
- also there: "RTL outside of the FPU and the hazard unit. No other unit has an ACL2 proof."

Its section "Trusted" names the tools that this comparison relies on.
