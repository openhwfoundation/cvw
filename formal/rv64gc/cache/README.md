# The rv64gc caches behave as plain memory

<!-- SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1 -->

This proof is about the data cache and the instruction cache of config/rv64gc, with `ahbcacheinterface.sv`, at full size: 4 ways, 64 sets, 512-bit lines.
It holds for runs of any length, any bus timing and any contents of the arrays at the start, and for every request that satisfies the requirements in [CONTRACT.md](CONTRACT.md).

```bash
./check.sh --steps                                  # the names of the steps
./check.sh <sail-riscv checkout> <output> <jobs>    # as formal/README.md says; the first argument is not used
MUTANTS=1 ./check.sh ...                            # with the mutants, which take hours
```

## What is proved

One doubleword at an arbitrary address is tracked, so what holds for it holds for all of them.

- **`dcache_refine.sv`**: loads return the last value written to each byte; stores, cbo.zero, cbo.clean, cbo.flush, cbo.inval and FlushCache do what CONTRACT.md says; a flushed request changes nothing; no dirty line is lost; the bus gets the right data at the right address and follows the AHB rules; an uncached access passes through once; every request ends within a fixed number of cycles in which the bus is ready.
- **`icache_refine.sv`**: a fetch returns, for each halfword, a value that memory held after the last invalidation or reset; the same bus rules and time limits; no writes.
- **`fencei_refine.sv`**: after FENCE.I a fetch returns what the data cache held then or later. On the model alone, cbo.clean and cbo.flush have written the line back when they finish.
- **`ebu/ebu_refine.sv`**: `ebu.sv` passes every transfer of the two bus interfaces to the bus once and unchanged, and the answers back, also when both ask at once.
  What it assumes of the two managers is proved in the proofs of both caches: `build.sh` makes the assertions `thm_man_*` from the text of `ebu_refine.sv`, and `check.sh` compares the built designs.
- **`mem_equiv.sv`**: the arrays of the RTL do what `ram_model.sv` allows. The other proofs use that model, which keeps one row, for the tag and data arrays.
- `cache_model.sv` runs beside the RTL in the first two proofs, and does not differ from it up to the first uncached store to a cached line. So the core proof may use it in place of the cache.

Names: `thm_*` is a theorem, `inv_*` a helper invariant, `cov_*` a case that a run from reset reaches, and `req_*` a requirement on the pipeline.

## What you have to trust

- The requirements R1 to R10, U1 to U5 and B1 in CONTRACT.md. **They are assumed here.** The core and MMU proofs have to show them, except the length of the reset (R1) and the memory on the bus (B1). `check.sh` prints each one.
- That a page-table walk to the CLINT while FENCE.I is in M has no effect that a program can see. The bus address of that read is wrong in the RTL. CONTRACT.md says what is proved about it and what is left for the MMU proof.
- The step from one tracked doubleword to all of memory, and from the array model to the arrays, is an argument and not a machine-checked proof.
- yosys with slang, and Bitwuzla. CaDiCaL solves the four inductions again and `cake_lpr` checks its proofs; the array proofs have Yices as second solver instead.
- `dcache_refine.sv` and `icache_refine.sv` connect the cache to the bus interface as `lsu.sv` and `ifu.sv` do. That was compared by reading.

## Mutants

`mutants.sh` makes 42 changes to a copy of the RTL, 32 for the data cache and 10 for the instruction cache, and each one has to break a proof.
**The label RESET that it prints is not valid at present:** its small cache breaks `thm_man_start` with the unchanged RTL too, so every change looks as if a run from reset had caught it. The proof is not affected, and each change still has to fail the induction at full size. The script is being repaired.
`ebu/mutants.sh` makes 23 changes to `ebu`. It takes less than a minute, so `check.sh` always runs it.
Two results of an earlier version are worth knowing:

- An uncached access that is done a second time while the pipeline stalls broke no theorem, only a helper invariant. The theorem counted the second transfer as a new access. `thm_unc_norepeat` was added for this.
- Writing the tag and valid bit of every way in a fill passed. It is harmless: the other ways become invalid, which only loses lines, and R7 keeps `FlushStage` at 0 in that state. The mutant that took its place, `i_all_ways`, makes the other ways valid.

## What is not covered

- An address that is used both cached and uncached (Svpbmt).
- Any other configuration. An instruction cache without a data cache would need R10 to be proved in another way.
- The covers and negative checks of `fencei_refine.sv`, and the failing runs of the mutants, use a small cache. The proofs do not.
