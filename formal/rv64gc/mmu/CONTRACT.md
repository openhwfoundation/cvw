# Contract between the rv64gc core and address translation and protection

<!-- SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1 -->

This file says what the blocks of `src/mmu` promise the core proof, what they require of it, and how to use the models.
**Version 7, 2026-12-27.**

| Block | Model or specification | Proof |
|---|---|---|
| `tlb.sv` with everything below it, while translation is off | `tlb_model.sv`: same name and ports | `off_equiv.sv` |
| `pmpchecker.sv`, in M mode without locked entries | `pmp_model.sv`: same name and ports | `off_equiv.sv` |
| `pmpchecker.sv`, always | Sail's `pmpCheck` | `pmp_equiv.sv` |
| PMP registers in `csrm.sv` | Sail's PMP register functions | `pmpcsr_equiv.sv` |
| `pmachecker.sv`, `adrdecs.sv` | Sail's `pmaCheck` and memory map, with a list of differences | `pma_equiv.sv` |
| `tlb.sv`, always | `tlb_page.sv` and `tlb_leaf.sv`; as a module with the same name and ports: `tlb_on_model.sv` | `tlb_refine.sv` |
| `hptw.sv` | `walk_spec.sv`, which is Sail's `translateAddr` (`walk_equiv.sv`) | `hptw_refine.sv` |
| `lsu.sv` around the walker and the data cache | the cache contract | `lsu_walk.sv` |
| `ifu.sv` around the walker and the ITLB | the cache contract | `ifu_walk.sv` |
| The core around both: decoder, pipeline control, CSRs, traps | `core_rules.sv`, the rules that both walk proofs assume | `core_ctl.sv` |
| Between these blocks | `walk_rules.sv`: one text for each promise, assumed on one side and proved on the other | the proofs above |
| `ebu.sv`: when a ready bus is kept from the LSU or the IFU | `bus_rules` in `walk_rules.sv` | `bus_time.sv` |
| How long a walk takes | `walk_rank.sv` | `lsu_walk.sv` |
| All together: a translation from a TLB | `walk_spec.sv` over the page tables of one moment | `hit_equiv.sv`, `join_equiv.sv` |

### Files that stand for RTL in another proof

Each is run beside the RTL in a step of `check.sh`, under the conditions under which it is used. Free means: the output has an arbitrary value of its own in every cycle.

| File | Stands for | In | Step of `check.sh` that compares them |
|---|---|---|---|
| `tlb_on_model.sv` | `tlb.sv` | `lsu_walk.sv`, `ifu_walk.sv`, the core proof | `dtlb_on`, `itlb_on` (`thm_on`, `thm_on_translate` in `tlb_on.svh`): with the RTL's answer as its free value, the model gives the RTL's outputs, all of them and in every cycle after reset. Needs T1 to T5 |
| `tlb_model.sv`, `pmp_model.sv` | `tlb.sv` with translation off, `pmpchecker.sv` in M mode | the core proof | `off`: all outputs, for any state |
| `pmp_any.sv` | `pmpchecker.sv` | `lsu_walk.sv`, `ifu_walk.sv` | `pmp_any` (`thm_same` in `pmp_any_refine.sv`): the same as for the TLB, while the registers change in any way. Needs the registers as `csrm.sv` presents them (`inv_cfg` in `pmpcsr_equiv.sv`) and one kind of access at a time (`thm_kind` of `pmp_rules` in both walk proofs) |
| `bpred_any.sv` | `bpred.sv` | `ifu_walk.sv` | `bpred`: it has all ports of the RTL, all 138 output bits but one are free, and that one, `BPRedirectD`, is 0 in the RTL |
| `tlb_page.sv`, `tlb_leaf.sv` | the answer of `tlb.sv` | `join_equiv.sv`, `hit_equiv.sv` | `dtlb`, `itlb` (`thm_has`, `thm_fault`, `thm_update`, `thm_type`, `thm_padr`): for a lookup that does not miss, of a canonical address, without a flush. Both files use it only then (`HitNow`; `Fill & Covers & Canonical2`). Memory type and address only without a page fault |
| `walk_spec.sv` | `hptw.sv` | `join_equiv.sv`, `hit_equiv.sv` | `hptw` (all `thm_` of `hptw_refine.sv`), at the end of a walk, under W1 to W5; and `walk_equiv` against Sail |
| `pma_stubs.sv` | `tlb.sv` and `pmpchecker.sv` | `pma_equiv.sv` only | No step of its own. The TLB part gives any address, memory type, miss, page fault and update; `req_tlb` keeps only what `tlb_refine.sv` proves: at most one of the last three, and none with translation off. The PMP part has the three equations of `pmp_any.sv`, with a fault that is free in every cycle, and `pmp_any` compares those |
| `csrm_probe.sv` | nothing: it has the RTL `csrm.sv` in it | `pmpcsr_equiv.sv` | |
| `cache_model.sv` | `cache.sv` | `lsu_walk.sv`, `ifu_walk.sv` | the check of the cache proof |

## 1. Translation off

`Translate` = (`SATP_MODE` != 0) & (`EffectivePrivilegeModeW` != M) & ~`DisableTranslation`.
While it is 0, for every content of the TLB: `TLBMiss` = `TLBPageFault` = `UpdateDA` = 0 and `PBMemoryType` = 0. `TLBPAdr` is arbitrary. Nothing is required.

## 2. PMP

1. In effective M mode with no locked entry there is no fault, for any register contents.
2. With the registers as `csrm.sv` presents them, all accesses of one kind in the same 64-byte block get the same answer, for any size.
3. The answer is Sail's `pmpCheck`: same fault and same cause, for fetches, loads, stores, LR, SC, all AMOs, the cache-block operations and page-table reads and writes, in U, S and M mode, for every access inside a 64-byte block, also a misaligned one.
4. An access that crosses a 64-byte boundary is checked in Wally once for each half and in Sail once for each byte, in order. By 2, both look at the same two blocks. Sail reports the address of the first byte that faults; for the second half that is the block boundary.

The contents of the registers are those of Sail after any sequence of writes, except for two choices that the ISA leaves open (WARL):

| Written | Wally stores | Sail stores |
|---|---|---|
| W = 1, R = 0 | R = W = 0 and the X that was written | R = W = X = 0 |
| A = NA4, which does not exist with this grain | the old A | A = OFF |

A specification of the core has to make the same choice as Wally there.

### PMA

`pmachecker.sv` gives Sail's `pmaCheck` with the memory map of `config/rv64gc/act/sail.json`, for all 56-bit addresses, sizes, access types and memory types, except:

| Address | Access | Wally | Sail |
|---|---|---|---|
| 0x0200_0000 to 0x11FF_FFFF | load or store where there is no device, or of a size that the device does not have | access fault | allowed: one region |
| the same, and the boot ROM | cbo.clean, cbo.flush, cbo.inval | access fault | allowed |
| boot ROM, 0x1000 to 0x1FFF | fetch; read of a page-table entry | allowed | access fault |
| CLINT, 0x0200_0000 to 0x0200_FFFF | read or write of a page-table entry | allowed | access fault |
| RAM or boot ROM on an NC page | misaligned load; in RAM also store | misaligned exception | allowed, in parts |
| RAM or boot ROM on an IO page | the same | access fault | allowed, in parts |
| a device on an NC page | misaligned load or store of a size that the device has | misaligned exception | access fault |
| the end of RAM or of the boot ROM, on an NC page | misaligned access that goes beyond it | misaligned or access fault | access fault |

The first two rows are the memory map, which an implementation chooses. The third and fourth are differences between `sail.json` and the RTL. In the last four rows PBMT makes the memory not cacheable, and Wally splits only cacheable accesses.
On every other misaligned access both agree: LR, SC and AMO fault, RAM and boot ROM with PBMT = 0 are allowed where the access itself is, and everything else faults. "Misaligned access" means that Wally's half (2.4) is still misaligned.
There is no difference in cacheability and idempotence where both allow the access.

**Which fault is reported.** All of this is for an access whose translation is there. `pma_equiv.sv` also covers every other answer of the TLB, with the real `mmu.sv` and the real `trap.sv`, for every access, aligned or not, and any fault of the PMP checker:

1. A miss: no fault at all, the walk comes first (`thm_miss`).
2. A page fault: `mmu.sv` can report an access fault or a misaligned fault in the same cycle, but the cause that `trap.sv` takes is Sail's page fault for that access, from `translationException` (`thm_page`). That is the order of Sail: it translates first, and checks only a translated address.
   This was read in `vmem_utils.sail`, `zaamo_insts.sail`, `zicbom_insts.sail`, `zicboz_insts.sail` and `fetch.sail`; `sail.json` turns off its misaligned checks before translation.
3. Otherwise an access fault comes before a misaligned fault (`thm_access`).
4. If A or D has to be set, the faults are the same as without that, and the request for the update is passed on (`thm_tlb`).

When the TLB gives a page fault is compared with Sail in section 6. No access starts in any of these cases: `thm_ownfault` in `lsu_walk.sv` for a load, store, AMO or CBO, and `thm_request` in `ifu_walk.sv` for a fetch.
Not covered here: the pipeline registers between `ifu.sv` and `trap.sv`, which carry the two faults of a fetch together, and exceptions of other units in the same cycle. Both belong to the core proof.

For the core, `sail.json` and `config/rv64gc` also differ outside of the PMA check: Sail's CLINT is 0xC0000 bytes long, Wally's 0x10000, and Sail has its simple interrupt generator at 0x0C00_0000, where Wally has the PLIC.
They agree on the physical address (56 bits), ASID (16 bits), PMP (16 entries, grain 4, no NA4), Sv39, Sv48, Sv57, Svadu, Svinval, Svnapot, Svpbmt, Zicbom, Zicboz (64-byte blocks), RAM, boot ROM and the range of the devices.

## 3. TLB

`tlb_page.sv` keeps, for one arbitrary page and ASID that never change, the last entry written for that page since the last flush that covers it.
`tlb_leaf.sv` says what an entry means for an access.

1. A lookup of that page and ASID that does not miss gives exactly what `tlb_leaf` says about that entry: page fault, update of A or D, memory type and physical address. If there is no such entry, it misses. So it never matters how many entries match.
2. An address that is not canonical gives a page fault and no miss. A miss gives no fault, no update and memory type 0. Every lookup misses in a cycle with `TLBFlush`.
3. The entry that was written last is there until the next write or flush. An older entry may go away at any time, but only in a cycle with a write or a flush: until then, the same lookup gives the same answer, also after other lookups.
   Without an access there is no miss and no update. `TLBPageFault` can be 1 then; `mmu.sv` does not use it.
4. `TLBFlush` with `TLBFlushAll` removes every entry, so every lookup misses until the next write (`thm_emptied`); without it, every entry except the global ones, of all ASIDs. That is more than any form of SFENCE.VMA and SINVAL.VMA needs.

| | Required | By whom |
|---|---|---|
| T1 | A write comes with a valid entry (V = 1), translation on, a canonical address and a page size of the mode | proved: `thm_entry` in `hptw_refine.sv`; `thm_write` of `tlb_rules` in `lsu_walk.sv` for the DTLB and `ifu_walk.sv` for the ITLB |
| T2 | No write in a cycle with `TLBFlush` | proved: the same `thm_write` |
| T3 | `SATP_MODE` is 0, 8, 9 or 10, and the privilege mode is not 2 | proved: `thm_mode` of `tlb_rules` in both walk proofs, from `thm_mode` in `core_ctl.sv` |
| T4 | An access is one of: load, store or AMO; one CBO. The ITLB only reads. `TLBFlushAll` comes only with `TLBFlush` | proved: `thm_cmo`, `thm_fetch` and `thm_all` of `tlb_rules` in both walk proofs |
| **T5** | **In every cycle in which `satp.MODE` is not 0 and the effective privilege mode is not M, `satp.MODE` is the mode in which this TLB was last written, or the TLB was emptied since that write by SFENCE.VMA with rs2 = x0** | **software. The ISA does not ask for this: it is an assumption that hides an RTL bug, see below** |

### T5: what software must do, because of the RTL bug

T5 is `req_samemode` in `mode_rule` of `walk_rules.sv`, one text for `tlb_refine.sv`, `join_equiv.sv`, `lsu_walk.sv` (the DTLB) and `ifu_walk.sv` (the ITLB). The last two need it because `tlb_on_model.sv` stands for `tlb.sv` only under T5. Every statement about translation in this file depends on it. Without it the RTL can translate to a wrong address (../RTL_PROBLEMS.md),
and the step "dtlb fails when the paging mode changes" of `check.sh` shows that. A core proof has to list T5 as an assumption about the program.

Software keeps T5 if, whenever it changes `satp.MODE` from one of Sv39, Sv48 and Sv57 to another, directly or through Bare, it executes SFENCE.VMA with rs2 = x0 after the last translated access in the old mode and before the first one in the new mode. A fetch is an access too. Two ways:

- In M mode with MPRV = 0: `sfence.vma x0, x0` and the write of `satp`, in any order, before the return to S or U mode or any use of MPRV.
- In S mode: write `satp` with mode Bare, then `sfence.vma x0, x0`, then write `satp` with the new mode. This code must be mapped to its own physical address.

Not enough: in S mode, a write of `satp` that changes directly from one of the three modes to another, with a fence before or after it. The fetches around the fence are translated.
A change of the root or the ASID in the same mode, and a change to Bare and back to the same mode, need nothing beyond the ISA.

## 4. Page-table walker

For the entries and faults that the LSU returns, a walk reads the levels of `walk_spec.sv`, in its order, at its addresses, and nothing else. It writes at most once, only if that specification updates A or D, to the address of the leaf and with the specified data.

1. If the walk succeeds, the entry with its new A and D bits goes into the TLB of the request. The access is tried again and gets the specified address and memory type, with no further update.
2. If the leaf does not allow the access, the entry goes into the TLB as it is, and the access gets its page fault from there.
3. All other faults (V = 0, reserved bits of a pointer, faults of the walker's own accesses) come from the walker in state FAULT, with the cause for the original access. One comes one cycle after the walk: a pointer at level 0 with D, A or U set.
4. The data walk goes first, then the fetch walk. `HPTWStall` is 1 from the cycle in which a request is taken to the end.

| | Required | By whom |
|---|---|---|
| W1 | While `HPTWStall` is 1, SATP, status, envcfg, privilege mode, the address of M and the kind of access stay. **`PCSpillF` stays only in a walk for the fetch**, also while that walk waits for one for M that goes first. There it may change once, in the first cycle, before the walker reads anything for the fetch. **In a walk that is only for M, `PCSpillF` may change in any cycle**: the fetch goes on to the second half of an instruction while F stalls | proved **except in the case WalkMoves** (section 5): `thm_hold` of `hptw_rules` and `thm_held` in `lsu_walk.sv`, `thm_pc` of `fetch_rules` in `ifu_walk.sv`. `thm_walking` in `lsu_walk.sv` shows that both sides mean the same walks |
| W2 | A request comes only with translation on, for a canonical address | proved: `thm_data` of `hptw_rules` in `lsu_walk.sv`, `thm_miss` of `fetch_rules` in `ifu_walk.sv` |
| W3 | `FlushW` is 0 during a walk, except in state FAULT and in the one cycle of item 3 | proved **except in the case WfiLimit**, see below: `thm_flush` of `hptw_rules` in `lsu_walk.sv`. `CommittedM` holds interrupts off, and every other exception from outside of the LSU traps before a walk can start (`thm_exception` in `core_ctl.sv`, `inv_traps`) |
| W4 | The LSU reports a fault only for an access | proved: `thm_nofault` of `hptw_rules` in `lsu_walk.sv` |
| W5 | The IFU has no fetch on the bus during a walk for it, so a fault of that walk is reported for one cycle | proved: `thm_quiet` of `fetch_rules` in `ifu_walk.sv`; `thm_start`, `thm_stall` and `thm_end` of `walker_rules` in `lsu_walk.sv` are what the IFU gets in return |

W3 is needed. After a flush in the middle of a walk, the entry register is not cleared, and a walk that starts in the next cycle can report the page fault of the old one (`-DANYFLUSH` shows it).
**WfiLimit** is the only trap that can come then: `SelHPTW & TWTimeoutM`, the time limit of `wfi` (mstatus.TW, or U mode) ends while a walk goes on (`req_wfilimit` in `lsu_walk.sv`). Nothing is claimed for a run after such a cycle.
The limit is 65536 waiting cycles after the `wfi` reached M. The walk is that of the next fetch, so this needs a memory that answers a walk so late; no proof excludes it.

## 5. The walker, the LSU and the data cache

`lsu_walk.sv` keeps the RTL of `lsu.sv`, `hptw.sv`, `mmu.sv`, `pmachecker.sv`, `hazard.sv`, the state machine of the cache and the bus interface, with any instruction in E, any trap and any `ExternalStall`.

1. A read of the walker that ends without a fault returns what memory holds there: the value of the cache contract (`Val`), or the word from the bus. A write makes `Val` the new entry.
2. Memory does not change during a walk except by that write, so all entries of a walk are those of one moment.
3. The accesses are not translated, and reach the PMA and PMP check as reads and writes of 8 bytes, in S or U mode.
4. The rules R1 to R9 and U1 to U4 of the cache contract hold for the data cache, for the walker and for all other accesses, **with a weaker R5**: an access that is flushed may come with another set than the one the cache has read,
   and no later access that is not flushed relies on it. `ExternalStall` makes this happen (`cov_setbad`): a page fault that comes one cycle after the walk (section 4, item 3) ends the fetch walk that follows, and the access comes back with the
   set of the walker. The entry in the TLB gives the page fault again, and that flushes the access (`inv_setbad`).
   Version 4 of the cache contract has this rule, and `cache_model.sv` and `cache_env.sv` of that version are used here.
5. The three conditions that the cache contract leaves about a walk during FENCE.I: only the CLINT can be read uncached then, the walker does not write it, and the cache is in ACCESS when the read ends (`thm_clint`, `thm_fencei`);
   the CLINT is never requested as cached (`thm_nevercached`); a fetch fault of that walk is flushed (`thm_fencefault`).
6. An access that has another fault (`thm_noaccess`), or its own fault, a miss or an update of A or D (`thm_ownfault`), never starts.
7. An uncached access goes on the bus once, however long `ExternalStall` holds M, also after a fetch walk (`thm_busonce`). FENCE.I may flush the data cache a second time after a fetch walk; that changes nothing.
   A data fault of a walk is a pulse. If `ExternalStall` is 1 then, the trap is dropped and the access walks again.
   Nothing bounds how often that happens, see section 7.
8. A trap that waits for `ExternalStall` goes away only for two reasons (`thm_dropped`): **Withdrawn**, an interrupt goes away, or **LostFault**, the pulse of item 7.

9. **The boundary.** `MemAccessDoneM` says that the access of the instruction in M has been performed. It is set only when an access that this instruction started (FENCE.I too) has finished, never by an access of the walker, and it is cleared when the instruction leaves M (`thm_doneset`, `thm_done`).
   **Not proved here; the core proof has to show it:** the result and the memory effect of the program's own load, store, AMO or CBO, also after a walk. That is the value in `ReadDataM` and `ReadDataHoldM`, the store data and byte mask, and that the access happens once in the order of the program.
   This file promises for that access only its address, memory type and faults (section 6), that a walk does not mark it as done, and items 6 and 7.

`ifu_walk.sv` does the same for `ifu.sv`, with any branch prediction. A fetch starts only with a hit and without a fault, at the address that the ITLB gives. The fault of a walk stays with the fetch that it was for and with no other.
R1 to R10 and U1 to U5 hold for the instruction cache with translation on.

What is excluded. Alias is a limit of the cache model; the others are there because the RTL has a problem (../RTL_PROBLEMS.md). WalkMoves, T5 and Alias need no `ExternalStall`; the other three happen only with `ExternalStall` = 1:

| Name | Condition | Where | What still holds then |
|---|---|---|---|
| SpillLost | A flush of M while `ExternalStall` holds M, in the second half of a split access or when its first half has just ended. The core proof has the same condition | `req_spilllost` in `lsu_walk.sv` | nothing is claimed |
| Withdrawn, LostFault | A trap waits for `ExternalStall` and goes away | `req_withdrawn` in `ifu_walk.sv` | With a load, store or CMO in M (all of LostFault): everything in `ifu_walk.sv` except what is fetched, that is rule R5 of the instruction cache, and to which half of a split fetch a held fault belongs (`-DDROPPED`). LostFault: the same instruction faults again, so that fetch is flushed. Withdrawn with FENCE.I, SFENCE.VMA, a CSR write or a return in M: nothing is claimed for the fetch |
| **WalkMoves** | A walk for the fetch goes on, the fetch is not flushed, and its ITLB lookup no longer misses: `Walking & ~FlushD & ~ITLBMissOrUpdateRawF` | `req_walkmoves` in `ifu_walk.sv`. `lsu_walk.sv` and `hptw_refine.sv` assume `req_pc`, which is proved only up to there | nothing is claimed for a run after such a cycle |
| **T5** | The condition T5 of section 3 is broken for the DTLB or the ITLB | `req_samemode` in `tlb_refine.sv`, `join_equiv.sv`, `lsu_walk.sv` and `ifu_walk.sv` | nothing is claimed for a run from such a cycle on |
| **Alias** | The program has stored uncached to the tracked doubleword: `LSUHTRANS[1] & LSUHWRITE & ~Cacheable`, with that address. For cacheable memory this needs a page with PBMT = NC or IO | `req_alias` in `lsu_walk.sv` | for this doubleword, nothing after the first such store, not even after a reset: `cache_model.sv` does not see the store. For every other doubleword everything |

`lsu_walk.sv` excludes neither Withdrawn nor LostFault.

Alias is about one doubleword, any one, and not about pages: loads and stores through NC and IO pages are inside the claim, and so is a walk that reads an entry after them (`cov_othernc`).
What does not mention the tracked doubleword (sections 5.3 to 5.8) holds for a run with such stores too, since it can track one that has none. If a program writes a page-table entry through an NC or IO page, nothing is claimed about what later walks read there, and section 6 does not hold for the translations that use it.
`ifu_walk.sv` has no such limit: its memory is arbitrary in every cycle. The core proof stops at every PBMT other than 0 at present.
An update of A or D by the walker is never an alias of cacheable memory: PBMT is 0 for its own accesses, and it stores uncached only in the CLINT (`thm_walkstore`), which is never cached.

WalkMoves comes from SINVAL.VMA with rs2 other than x0, and from nothing else: `thm_moves`, checked by the last step of `order.sh`, says that the first such cycle is the first cycle of a walk, directly after the first cycle of that instruction in M.
SINVAL.VMA with rs2 = x0, SINVAL.VMA with rs2 where the page of the fetch is not global, SFENCE.W.INVAL, SFENCE.INVAL.IR and SFENCE.VMA are all inside the claim (`cov_sinval`, `cov_sinvalall`, `cov_fence`).
Software avoids it if the code around SINVAL.VMA with rs2 is not on global pages (PTE.G = 0), or uses rs2 = x0 or SFENCE.VMA there.

### What the walk proofs take from the core

L1 to L6 are the text of `core_rules.sv`. `lsu_walk.sv` and `ifu_walk.sv` assume it (`req_*`), and `core_ctl.sv` proves the same text (`thm_*`) for the RTL: `controller.sv` and the rest of `ieu.sv`, `privileged.sv` with all CSRs, `hazard.sv`,
`fctrl.sv`, `fhazard.sv`, `fdivsqrtfsm.sv` and `decompress.sv`. The LSU, the IFU, interrupts, `ExternalStall` and the instructions are arbitrary there, so these rules rest on nothing in the MMU, and the core proof has nothing to show for them.

| | Rule | Proved from the RTL by |
|---|---|---|
| L1 | One kind of operation in E, with a legal size; no load directly after a store | `thm_one`, `thm_atomic`, `thm_size`, `thm_funct3`, `thm_storestall` |
| L2 | SATP, status, privilege mode, envcfg and the PMP registers change only when M advances, and only after a CSR write, a fence, a return or a trap | `thm_csrs` |
| L3 | MPRV is 1 only in M mode; the modes are legal | `thm_mprv`, `thm_mode` |
| L4 | A memory operation in M is not also a CSR write, a fence, a return or a wait. **`CSRWriteFenceM` is 1 for FENCE.I, SFENCE.VMA and SFENCE.INVAL.IR, and 0 for SINVAL.VMA and SFENCE.W.INVAL. All of them except FENCE.I raise `sfencevmaM`** | `thm_kind`, `thm_fence`, `thm_which` |
| L5 | An exception that does not come from the LSU is there in the first cycle of the instruction in M, and stays. The time limit of `wfi` is the exception to this. `TrapM` has the form that both proofs use | `thm_exception`, `thm_trap` |
| L6 | Signals of a stage stay while it stalls, and a flushed stage is empty. When a fence of the TLBs enters M, D has advanced too, so the fetch is a new one | `thm_held`, `thm_bubble`, `thm_wrong`, `thm_bubblee`, `thm_fetch` |
| L7 | After reset: M mode with Bare, empty stages, and no locked PMP entry | `thm_corereset`, `thm_empty`, `thm_unlocked` |

`thm_csrbits` gives the read-only bits that `walk_equiv.sv` uses (SXL, UXL, SSE, UKTE) and the wires of MXR, SUM, MPRV, MPP, PBMTE and ADUE.

**Only assumed**, that is, not derived from RTL here:

| Assumption | Where | Who has to show it |
|---|---|---|
| Reset lasts three cycles or more | `req_reset` | the system |
| T5 | `req_samemode` | software, because of an RTL bug |
| Alias does not happen | `req_alias` | software. A core proof that allows PBMT other than 0 has to list it |
| A burst returns what was last written to cacheable memory; no DMA, no second hart (B1 of the cache contract) | `cache_model.sv` | the bus and the memory: `../cache/CONTRACT.md` |
| WalkMoves, SpillLost, Withdrawn and LostFault, WfiLimit do not happen | `req_walkmoves`, `req_spilllost`, `req_withdrawn`, `req_dropped`, `req_wfilimit` | the core proof lists them too; each is a named condition above |
| The results of the FPU, the MDU and the LSU that E can forward stay while M or W stalls, and `DivBusyE` is 0 because the FPU divides | registers of `core_ctl.sv` | read in `fpu.sv`, `mdu.sv`, `lsu.sv` and `lrsc.sv`, not proved. Only `thm_wrong` needs it |
| The first and second registers of the instruction and the PC, 17 lines of `ifu.sv` and `bpred.sv` | lines marked "copy" in `core_ctl.sv` | `build_core.sh` compares the text with the RTL |

All other `req_*` say which code stands for which access, or are proved by another file of this directory: the comment beside each names the theorem.

`BigEndianM` and `LSUPrefetchM` are arbitrary in `lsu_walk.sv`, but they do nothing in config/rv64gc. `BIGENDIAN_SUPPORTED` is 0, so there is no byte swap to prove. `LSUPrefetchM` is not used in `lsu.sv`, and `IFUPrefetchE` does not reach the IFU:
`prefetch.i`, `prefetch.r` and `prefetch.w` run as ORI to x0.

The proofs of this directory use each other's results in the same cycle. `order.sh` checks that this is not a circle, and gives the order.
L1 to L7 hold for any behaviour of the MMU, so they come first.

## 6. What a program sees

For every load, store, AMO, CBO and fetch with translation on, the address, memory type or page fault is that of Sail's `translateAddr`, with the present privilege mode and status bits and the page tables of one moment.
If the TLB has no entry, or an entry whose A or D bit has to be set, that moment is now. If it has one, the moment is the walk that wrote the entry, and **no SFENCE.VMA or SINVAL.VMA that the ISA requires to remove that entry came since** (`thm_since`).

The results that differ from a walk that starts now, all of them allowed by the ISA until such a fence:

- Entries, the root in SATP and the memory behind them as they were at that moment. An ASID can have got another root without a fence.
- An entry with G = 1 also after a walk with another ASID, and after a fence with an ASID.
- For a NAPOT page, any of its 16 entries may be the one that was read.
- An entry can be there although the access that made the walk got a page fault, but never one with V = 0.

Not allowed, but done by the RTL: entries of another paging mode (T5). Without T5 this section holds only as long as software fences between Sv39, Sv48 and Sv57.
If an access has to set A or D, and the PMA or PMP check of its own address fails, Wally reports the access fault without the update.

## 7. Time

**Every walk ends.** The table counts from the cycle in which the request is accepted (`AcceptReq`) to the last cycle before the walker is in IDLE again, both included. It covers updates of A and D, faults at any place, and walks during FENCE.I. Only cycles with `HREADY` = 1 count.
Cycles with `ExternalStall` = 1 count too: `ExternalStall` does not hold the walker. So the same numbers bound a count that leaves out those cycles, or others, like that of `thm_progress` in the core proof.

| Walk, at most | Sv39 | Sv48 | Sv57 |
|---|---|---|---|
| for the fetch | 86 | 107 | 128 |
| for M | 102 | 123 | 144 |
| for M and then for the fetch, accepted together | 171 | 213 | 255 |

- `thm_walkcycles` in `lsu_walk.sv` is this table. `thm_walktime` is the same in cycles in which the bus is ready for the LSU (`LSUHREADY`, and `IFUHREADY` while state FAULT waits for `CommittedF`); then a walk for M needs no more than one for the fetch.
- `thm_walkfalls`: `Rank` of `walk_rank.sv` is not 0 during a walk, never rises, and falls in every such cycle. The core can use that module as a part of its own rank. Its inputs are registers of the walker, the cache and the bus interface.
- One level costs 21: one cycle and an access of 20. The rest is 22 (LEAF, the write of A and D, LEAF) and the cycle of the request. The 16 more for M are two bursts of a fetch: F can finish both halves of its instruction beside a walk for M.
- These are upper bounds. No run shows that they are reached.

| Needed | From | Who shows it |
|---|---|---|
| `HREADY` is 1 again and again | the bus and the memory | the system |
| An access of the walker takes at most 20 cycles: the cache contract, data cache, Time, says less than 19 stalled cycles; the last one is not stalled | the cache contract | `cache_model.sv` has the real `cachefsm.sv`, and `lsu_walk.sv` the real bus interface, so the number is proved here again. What is taken from the cache proof is that the model has the `CacheStall` and the `CacheBusRW` of the RTL |
| A fetch holds back a trap for at most 10 cycles, F uses the bus for at most 16 cycles while M stalls, and not during its own walk | `fetch_time` in `walk_rules.sv` | `ifu_walk.sv`. Runs from reset reach 10 and 16 |
| A ready bus is kept from the LSU only in a data phase of the IFU, and from the IFU only while the LSU uses it | `bus_rules` in `walk_rules.sv` | `bus_time.sv`, for `ebu.sv` with both `buscachefsm.sv` and the control of the instruction cache |

**Can a walk start again without end for one instruction?** Not while `ExternalStall` = 0. In general, under the exclusions of section 5:

1. The instruction in M starts at most one data walk for each half of its access: one, or two if the access is split (`thm_datawalks`), **unless a fault was lost**. After the walk its half does not miss again (`thm_onewalk` in `lsu_walk.sv`): only a write or a flush replaces an entry of the DTLB,
   and during that time only this walk writes it, also if a walk for the fetch follows. The update of A and D is part of the same walk.
2. The fetch in F starts at most three walks since F last moved, the last trap or the last flush of the ITLB (`thm_fetchwalks`): for each half, and for the first half again after a redirection. The same half never walks twice (`thm_onewalk` in `ifu_walk.sv`).
   A flush of the ITLB is one cycle for each SFENCE.VMA or SINVAL.VMA, the first one in M, so each needs a new instruction in M.
3. A walk for the fetch does not touch the DTLB, and a walk for M not the ITLB. So the two cannot take turns without end.
4. A data walk that ends in a fault traps in the same cycle, and M moves or `ExternalStall` is 1 (`thm_walktrap`).
5. **The exception is LostFault.** If `ExternalStall` is 1 in the cycle of item 4, the trap is dropped and the same walk starts again. That can go on without end: seen on the RTL with `ExternalStall` = 1 in one cycle of every 11.
   Each of these walks ends in the time of the table, but the instruction does not. A bound for the instruction needs this assumption: `ExternalStall` is 0 in some cycle in which a walk reports its fault.

By hand from these theorems, not checked by a tool: while one instruction stays in M and no fault is lost, all walks together take at most 5 x 128 + 16 = 656 cycles with `HREADY` = 1.
