# Address translation and protection of rv64gc

<!-- SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1 -->

Proofs about `src/mmu` with config/rv64gc unchanged. `CONTRACT.md` says what is proved and what is required.

    export CACHE=<formal/rv64gc/cache>                                 the cache proof, whose models two proofs use; not needed if it is ../cache
    check.sh <sail-riscv checkout> <output directory> <jobs>            all steps from source
    mutants.sh <sail-riscv checkout> <that output directory> <jobs>     changes to the RTL that the proofs must catch (mutants.txt)

| File | Purpose |
|---|---|
| `off_equiv.sv`, `tlb_model.sv`, `pmp_model.sv` | translation off, and PMP in M mode |
| `pmp_equiv.sv`, `pmpcsr_equiv.sv`, `csrm_probe.sv` | PMP check and registers against Sail |
| `pma_equiv.sv`, `pma_stubs.sv` | memory regions against Sail |
| `tlb_refine.sv`, `tlb_page.sv`, `tlb_leaf.sv` | what a TLB returns |
| `hptw_refine.sv`, `walk_spec.sv` | what a walk does |
| `walk_equiv.sv` | `walk_spec.sv` is Sail's `translateAddr`, for any page tables |
| `hit_equiv.sv`, `join_equiv.sv` | a hit in a TLB is the walk over the page tables of one moment since the last fence |
| `lsu_walk.sv`, `ifu_walk.sv`, `build_walk.sh` | the LSU and the IFU around the walker, with the models `tlb_on_model.sv`, `pmp_any.sv`, `bpred_any.sv` and those of the cache |
| `core_rules.sv`, `core_ctl.sv`, `build_core.sh` | what these two take from the core, and the proof that the RTL of the core does it |
| `walk_rules.sv` | what the IFU, the walker, the LSU and the TLBs promise each other: one text, assumed on one side (`req_*`) and proved on the other (`thm_*`) |
| `walk_rank.sv` | how many cycles a walk still needs at most. A core proof can use it in its own rank |
| `bus_time.sv`, `build_bus.sh` | when the arbiter keeps a ready bus from the LSU or the IFU |
| `tlb_on.svh`, `pmp_any_refine.sv`, `bpred_any.sh`, `bpred_free.sv` | the models of the walk proofs beside the RTL that they stand for |
| `order.sh` | the proofs do not lean on each other in a circle within one cycle; each step has a certificate of ../../common/certify.sh, too |
| `sail/` | how the official model is exported. `extract.py` lists every change to its text, and stops if the text is not the expected one |
| `enabled.sh` | `sail/table.sail`, the list of extensions, agrees with the official function for each of them |

## What is trusted

- Yosys with slang, and Sail's SystemVerilog backend. Results with a certificate do not trust the solver.
- `sail/extract.py`: loops, the recursive walk and the list of regions are written out, and the page tables are arbitrary values.
- `assume` in the proof files. `check.sh` prints each. Those named `req_*` are requirements of CONTRACT.md, or say which codes stand for which access. Section 5 of CONTRACT.md lists which are proved elsewhere and which are only assumed.
- 17 lines of `ifu.sv` and `bpred.sv` are copied into `core_ctl.sv`. `build_core.sh` compares their text with the RTL.
