# Contract between the rv64gc pipeline and its caches

<!-- SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1 -->

The core proof replaces the module `cache` by the model in `cache_model.sv`.
This file says what the model promises, what it requires of the pipeline, and how to use it.

**Version 4, 2026-12-26.**

## What is replaced

| Module | In the core proof |
|---|---|
| `src/cache/cache.sv` with `cacheway`, `cacheLRU`, `subcachelineread` | `cache_model.sv`: a module of the same name, ports and parameters, for both caches |
| `src/cache/cachefsm.sv` | Kept. The model contains it, so stalls and state names are the RTL's |
| `src/ebu/ahbcacheinterface.sv`, `src/ebu/buscachefsm.sv` | Kept. They are small, and uncached accesses pass through them |

The parameters are those of config/rv64gc: 56-bit physical addresses, 4 ways, 64 sets and 512-bit lines in both caches, and an AHB bus of 64 bits with bursts of 8 beats.
The data cache reads and writes 128 bits at a doubleword address, so that a misaligned access in one line takes one access.
The instruction cache reads 32 bits at a halfword address.
Bits beyond the end of the line read as 0 and are not written.

## Words used here

- **Access**: `CacheRW` is not 0 (10 load, 01 store, 11 AMO) or `CMOpM` is not 0. **Request**: an access or `FlushCache`.
- **Line**: `PAdr[55:6]`. **Set**: `PAdr[11:6]`.
- A request is **finished** when `CacheStall` is 0. It **leaves** in the cycle in which `CacheStall`, `Stall` and `FlushStage` are all 0.
- **Tracked doubleword**: one doubleword at an arbitrary physical address that never changes, `Track`. What holds for it holds for every doubleword.

## What the data cache promises

The model keeps three things about the tracked doubleword: `Val`, the value that the program sees; `Mem`, the value in the memory on the bus; and `Dirty`, which says that `Mem` may be older.

1. **Loads.** In every cycle with `CacheRW[1]` = 1 and `CacheStall` = 0, `ReadDataWord` holds the current value, before the store part of an AMO. It also holds it in the last stalled cycle of a miss (`CacheMiss` = 1), because an AMO computes its store data then. The exception is a flushed load whose set the cache has not read (R5): its data, hit and bus address are arbitrary, and it still changes nothing.
2. **Stores.** A store writes the bytes in `ByteMask` once. A hit writes in the cycle in which it leaves. A miss writes in the cycle with `CacheMiss` = 1, which is one or more cycles before it leaves, with the `WriteData` and `ByteMask` of that cycle. `ByteMask[7:0]` is for the doubleword at `PAdr` and `ByteMask[15:8]` for the next one, but the data comes in lanes: `WriteData[63:0]` goes to a doubleword with `PAdr[3]` = 0 and `WriteData[127:64]` to one with `PAdr[3]` = 1. (`align.sv` puts the same rotated data in both halves.) Nothing else changes `Val`, except the operations in items 4 and 5.
3. **Flushed requests.** A request in a cycle with `FlushStage` = 1 changes nothing. `CacheStall` does not depend on `FlushStage`, and may be 1 in that cycle.
4. **cbo.zero** sets the whole line to 0, and marks it dirty.
5. **cbo.inval** drops the line without writing it back, so `Val` becomes `Mem`. **cbo.clean** and **cbo.flush** make `Mem` equal to `Val` before they finish. This now follows from the model: when `Dirty` is 1, a request for the tracked line hits, and cbo.clean and cbo.flush write it back (`thm_clean` in `fencei_refine.sv`).
6. **FlushCache** (FENCE.I) makes `Mem` equal to `Val` for every address before it finishes.
7. **Write-back at any time.** The cache may write a dirty line back at any time, so `Mem` may become `Val` in any cycle. It never writes back a line that no store or cbo.zero has changed. A line burst therefore never writes to an address that was not stored to as cacheable memory.
8. **Bus.** A line is read or written with one burst of 8 beats of 8 bytes, with `HBURST` = 101. Uncached loads and stores have `HBURST` = 000. Each is done once, unchanged, also when it waits for `Stall` afterwards. The model leaves the data of a written line arbitrary; that the real cache writes the right data is proved here.
9. **A walk without a request.** While the walker has the LSU, and the cache has no request and is in state ACCESS, `ReadDataWord` is 0 if no request since reset was for that line (a flushed one does not count). This needs `SelHPTW` = 1 and the same set in the cycle before too, no FlushCache in that cycle, and no reset. It matters only for the exceptions in U1.
10. **Time.** Counted in stalled cycles with `HREADY` = 1, a request that is not flushed waits less than: 19 for an access (two bursts and three more cycles), 2561 for FlushCache (256 lines of 10 cycles, and one), 2 for an uncached load or store, 4 for an uncached AMO, and 9 for an uncached cbo.zero. A run from reset reaches the first limit, so it is exact.

## What the instruction cache promises

The model keeps `Present`, which says that the cache may hold a copy, and `Val`, the copy.

1. In every cycle with `CacheRW[1]` = 1, `CacheStall` = 0 and `FlushStage` = 0, unless the cache is being invalidated in this cycle, `ReadDataWord` holds the copy. With `FlushStage` = 1 the model allows any hit and any data.
2. The copy is what the bus memory held at some time after the last invalidation or reset. The cache may drop or refetch it at any time.
3. `InvalidateCache` with `InvalidateFlushStage` = 0 drops every copy. There is no hit in the first cycle after reset.
4. It never writes to the bus. A fetch waits less than 10 stalled cycles with `HREADY` = 1 (one burst and two more cycles), and a run from reset reaches that limit.

## What FENCE.I does with both caches

`fencei_refine.sv` puts the two models together. FENCE.I is done in the cycle in which it leaves M: `FlushCache` = 1 with `CacheStall`, `Stall` and `FlushStage` = 0 in the data cache, and an invalidation that takes effect in the instruction cache.
Every fetch after that returns, for each halfword, a value that the data cache's `Val` had then or later. So a store before FENCE.I is seen, and no older value is.

## What the caches require

`cache_env.sv` holds this list as code.
The proof of the cache assumes it, and the model contains the same file as assertions (`req_*`), which the core proof must prove.
The last column says why the real pipeline should satisfy each one. That was read from the RTL and is not a proof.

| | Requirement | Why the pipeline should satisfy it |
|---|---|---|
| R1 | The run starts with a reset. **A reset lasts at least three cycles**: the instruction cache's proof uses three, and the data cache's needs only two. After the first reset cycle there is no store, CBO or FlushCache until reset ends. The data cache has no request in the first two cycles after reset either. | The M-stage registers are cleared. The first half is about the chip's reset input, and the core proof has to assume it. |
| R2 | At most one of these at a time: a load, store or AMO; one of the four CBOs; FlushCache. | They are different instructions, and the page table walker masks the last two. |
| R3 | While a request is stalled (`CacheStall` = 1) and not flushed, it stays: same operation, and same line for an access. The data, byte mask and offset in the line may change. | The instruction or the walker state is held. `MemAccessInFlightM` keeps the walker away once an access has started, and an access that has not started is flushed by `HPTWFlushW`. |
| R4 | After a cycle with `Stall` = 1 and `CacheStall` = 0, an access either stays (same operation and line) or goes away, also if it was flushed. No other request takes its place, except that a flushed fetch in the instruction cache may be replaced. | It goes away when `MemAccessDoneM` sets `HoldAccessM`. |
| R5 | Data cache: the set of an access **that is not flushed** is known one cycle ahead: if the cache was neither stalled nor stalling, `NextSet` had it. With `SelHPTW` = 1 in the cycle before, `PAdr` had it. If `Stall` or `CacheStall` was 1, there was already an access to the same set, for which the rule held too. So a flushed access may come with another set, as long as no access that is not flushed relies on it (`SetBad` in `cache_env.sv`). No access, flushed or not, comes directly after a cycle with FlushCache. `Stall` is 0 while `SelHPTW` is 1. Instruction cache: a fetch that is not flushed is from the set that the cache read last, or, while `SelFetchBuffer` = 1, from the line that it fetched last. It reads `NextSet` in a cycle with `FlushStage` = 1, `PAdr` while it stalls, and `NextSet` otherwise; it reads nothing in a hit that waits for `Stall`. | `IEUAdrE` becomes `IEUAdrM`; the set index is in the page offset. The walker presents the address one state early. With `ExternalStall`, a flushed access can come back with the set of the walker (section 5 of the MMU contract). FENCE.I flushes the instructions behind it. |
| R6 | Data cache: in the cycle after a store or AMO, a load or AMO uses the same set. In practice it is then the same AMO, still waiting. | `StoreStallD` in the integer controller. |
| R7 | `FlushStage` is 0 while `CacheCommitted` is 1. | `CommittedM` and `CommittedF` hold off interrupts and exceptions, and an access that faults never starts. |
| R8 | `WriteData` is 0 with cbo.zero. | `WriteDataZM` in `lsu.sv`. |
| R9 | Instruction cache only: it is never asked to write, and `FlushStage` is 1 in every cycle that invalidates. Data cache only: `InvalidateCache` is 0. | `CSRWriteFenceM` raises `FlushD` for FENCE.I. |
| R10 | Instruction cache only: an invalidation that takes effect lasts two cycles or more. In the first one the cache still reads the old valid bits, so after a single cycle a stalled fetch could hit a line that is gone. | FENCE.I also flushes the data cache, which takes two cycles or more, and it stays in M all that time. **This would not hold in a configuration with an instruction cache and no data cache.** |

`Stall` here is the cache's input, `GatedStallW & ~SelSpillE` in the data cache and `GatedStallD` in the instruction cache.
The cache requires nothing of `Stall`, `HREADY` or the interrupts beyond this table.

`bus_env.sv` holds what `ahbcacheinterface.sv` requires. You keep that module, so these are for the proof of the bus rules and of uncached accesses here, and the core proof has to prove them too.

| | Requirement | Why the pipeline should satisfy it |
|---|---|---|
| U1 | An access is cached or uncached, not both, and `Cacheable` says which. **Two exceptions are allowed**, both for the page-table walker while FENCE.I is in M: an uncached read may have `Cacheable` = 1, see below, and so may an uncached write with `Flush` = 1. That is a write that faults. Then nothing starts on the bus or in the cache (`thm_unc_flushed`). `bus_env.sv` does not see FENCE.I, so it allows both in every walk, which asks less of you. An uncached AMO has `BusRW` = 11 with `BusAtomic`. An uncached access that is not flushed is aligned and at most 8 bytes wide. | `BusRW` and `CacheRWM` are gated by `CacheableM`. |
| U2 | An uncached access that the bus stalls, and that is not flushed, stays as it is, and so does `Cacheable` (also in U3). | The instruction is held. |
| U3 | A finished uncached access that waits for `Stall` stays or goes away, and nothing else comes before `Stall` falls. On the instruction side the same address may be asked for again. | `HoldAccessM`. |
| U4 | `Flush` is 0 while `BusCommitted` is 1. | As R7. |
| U5 | Instruction side: no uncached fetch while a cached one is in the fetch buffer (`SelFetchBuffer` = 1). | The PC is held. |

### A page-table walk to uncached memory while FENCE.I is in M

`CacheableOrFlushCacheM` in `lsu.sv` is 1 for all of FENCE.I, also for the walker. An ITLB walk in that time that reads an uncached entry puts the start of the 64-byte line on the bus and not the address of the entry.
Unmodified RTL does this (../RTL_PROBLEMS.md).

- **Which addresses.** A walk reads 8 bytes. In config/rv64gc the only uncached region that accepts that is the CLINT, 0x02000000 to 0x0200FFFF. GPIO, PLIC and SPI accept only words and the UART only bytes, so a walk there is an access fault. The boot ROM and the RAM are cacheable. Svpbmt does not matter, because `PBMemoryType` is 0 during a walk. PMP must let S mode read the CLINT.
- **What a program sees: nothing wrong was found.** The walker does not use the bus data here, but the output of the data cache, and that is 0 because the CLINT is never in the cache. So the entry is not valid, nothing is written to the TLB or to the entry, and FENCE.I flushes the fetch that faulted, which is then tried again. The extra read has no side effect in the CLINT.
- **What is proved here:** `thm_never`: during such a walk, in state ACCESS, `ReadDataWord` is 0 if the line was never requested as cached. The model promises it too (promise 9). The other theorems hold with this exception too, except the bus address of the read itself.
- **What is left for the MMU proof**, in place of the old U1: while `SelHPTW` and `FlushDCacheM` are 1 and `CacheableM` is 0, (1) the walker only reads, and the cache is in state ACCESS when the read ends; (2) that address was never requested as cached, which follows from the PMA checker, because the CLINT is not cacheable; (3) a fetch fault from this walk is flushed by FENCE.I. For (2) the model watches a set of lines, see "How to use the model".
- While translation is off there is no walk, so the core proof needs none of this.

The caches also depend on the memory on the bus, which no proof here can show:

- **B1** A read burst returns, for a cacheable address, the last value written to it on the same bus. Nothing else writes cacheable memory: no DMA and no second hart.

## Not covered yet

- **The same address used cached and uncached** (Svpbmt NC or IO pages that alias cacheable memory). `Mem` in the model does not see uncached stores. The core theorem must exclude an uncached store to the tracked doubleword for now.
- **After an uncached store to a cached line**, the comparison of `cache_model.sv` with the RTL stops. It holds in every run up to there.

## What ebu promises

`ebu/ebu_refine.sv` proves this for `src/ebu/ebu.sv` with `controllerinput.sv` and `ebufsmarb.sv`, in any run and with any `HREADY`. A **transfer** is one address phase and its data phase. A manager (the `ahbcacheinterface` of the IFU or the LSU) sees it as accepted in a cycle with `HTRANS[1]` = 1 and its own `HREADY` = 1, and as finished in the next cycle in which its own `HREADY` is 1.

1. **Each transfer once and unchanged.** While the LSU has a transfer under way, the bus does that transfer in every cycle, with the same `HADDR`, `HWRITE`, `HSIZE`, `HBURST` and `HTRANS`. The same holds for the IFU, except while its transfer waits (item 3). The bus does nothing else, and each transfer ends on the bus and for its manager in the same cycle. A manager has one transfer under way at a time, so their order stays the same.
2. **Data.** In every cycle of the data phase of a write, `HWDATA` and `HWSTRB` are the LSU's. `HRDATA` does not go through `ebu`: `wallypipelinedcore.sv` connects it to both managers. The bus is in the last cycle of a transfer exactly when its manager sees it end, so `HRDATA` is the answer to that transfer then.
3. **Both at once.** The LSU goes first. The IFU's transfer is accepted, waits with `IFUHREADY` = 0, and goes to the bus when the LSU first leaves it idle. It waits at most 16 cycles with `HREADY` = 1, and the LSU at most 8 for a burst of the IFU. Runs from reset reach both limits.
4. **AHB.** The bus follows the rules for a manager: address and write data stay while `HREADY` is 0, and no burst is broken or mixed with another transfer. `HTRANS` is 0 in reset. `HPROT[0]` is 1 for the LSU, and `HMASTLOCK` is 0.

It requires a reset of one cycle, and of each manager what `bus_props.svh` proves for both caches and for uncached accesses, whatever `HREADY` does:

`build.sh` turns the whole block of assumptions in `ebu_refine.sv` into assertions `thm_man_*` for each manager, and the proofs of both caches prove them (`manager_check` in `bus_props.svh`). So the table is only for the reader.

| In `ebu_refine.sv` | Meaning | Theorem in `bus_props.svh` |
|---|---|---|
| `req_nobusy` | `HTRANS` is never 01 | `thm_ahb_nobusy` |
| `req_seq`, `req_noseq` | A burst goes on without a gap to its last beat, and there is no SEQ outside a burst | `thm_ahb_seq`, `thm_ahb_noseq` |
| `req_start` | A transfer is a single one, or the start of an aligned burst of 8 doublewords | `thm_ahb_start`, `thm_ahb_aligned` |
| `req_ready` | NONSEQ comes only in a cycle in which this manager's `HREADY` is 1. **AHB does not ask for this, and `ebu` is wrong without it** | `thm_ahb_ready` |
| `req_run` | At most 16 (LSU) or 8 (IFU) transfers without an idle cycle between them. Only the time limits need it | `thm_ahb_run` |
| `req_data` | Write data stays while `HREADY` is 0 | `thm_ahb_datahold` |

Nothing else is assumed about when a manager asks. So the gaps that `ExternalStall` makes are included. That a stalled instruction does not ask again is promise 8 (`thm_unc_norepeat`). The IFU's `HWRITE` has no input at `ebu`, and `thm_readonly` in `icache_refine.sv` shows that it is 0.
`HRESP` is not used by `ebu`.

## How to use the model

1. Leave out `src/cache/cache.sv`, `cacheway.sv`, `cacheLRU.sv` and `subcachelineread.sv`. Add `formal/rv32imc/core/any.sv` (or your own module `any`), `cache_env.sv` and `cache_model.sv`. Keep `cachefsm.sv`.
2. Turn undriven nets into `anyseq`, as the existing `build.sh` files do.
3. Both caches must track the same address. Pass `-DCACHE_TRACK=<signal>`, for example a register of your top module by its full name, which gets an arbitrary value in the first cycle and never changes. Pass `-DICACHE_MEM=<full name of the data cache>.Mem`, so that the instruction cache is filled from the memory that the data cache writes.
4. The current value is `<data cache>.Val`. Compare it with the specification's memory.
5. Promise 9 is for the tracked line, unless you name a larger set: pass `-DCACHE_NEVER=<signal>`, a bit that says that `PAdr` of the data cache is in the set, for example in the CLINT. The model then keeps `Asked`, whether an unflushed request since reset was for a line of the set, and gives 0 for all of them while `Asked` is 0. The proof here is for one arbitrary line, and a set in which no line was requested is that for each of its lines. You prove that `Asked` stays 0.
6. The `req_*` assertions become part of your theorem. They need the pipeline invariants of the last column above.
