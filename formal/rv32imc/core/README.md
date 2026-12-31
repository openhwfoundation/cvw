# Proof that the rv32imc core implements its specification

This directory proves that `wallypipelinedcore`, in the `config/rv32imc` configuration, runs every program the way a one-step specification machine says.
The specification is written from the ISA manual and the Sail RISC-V model 0.17.1.
The proof covers programs of any length, any bus and stall timing, and interrupts at any time.
It does not change the RTL.

`../sail` and `../units` prove that this specification agrees with Sail, and `../README.md` says what the three directories prove together.

## What is proved

This is about the core that `config/rv32imc/config.vh` describes, unchanged. It has `EXTERNAL_STALL_SUPPORTED` = 0 and ignores `ExternalStall`.
For any program, from a reset that lasts at least two cycles:

- Instructions retire in program order, each from the right address, and each is what the instruction memory holds there.
- After every instruction, x1–x31, data memory, the privilege mode, the program counter and the CSRs match the specification.
- Every exception is taken with the right cause, `mtval`, `mepc` and handler address. A trapping instruction has no other effect.
- Each load or store to a peripheral makes exactly one bus transfer, with the right address, size, direction, strobes and data. Nothing else makes one. A read returns arbitrary data in the byte lanes that its size and address do not name, as AHB allows.
- Instructions come from the IROM port and never from the bus. So the size of a fetch, which `../../rv32e` checks, does not occur here.
- An interrupt is taken only if it is pending and enabled. An enabled one is taken in place of the next instruction, except after a completed bus access or a WFI that has waited. Those retire first. If the next instruction raises an exception in the same cycle, the core may take the exception first.
- WFI retires only when an interrupt is pending in `mip & mie`, and does not wait longer than that. It gives up with an illegal-instruction trap only in user mode with `mstatus.TW` = 1, after exactly 2^16 waiting cycles.
- An instruction other than WFI retires or traps within 29 cycles in which the bus is ready. Nothing is claimed if it never is.
- Every transfer is a single one: `HBURST` and `HMASTLOCK` are 0, `HTRANS` is IDLE or NONSEQ, and `HPROT` is 0011 (privileged data access, in user mode too). `HRESETn` is the inverse of `reset`.
- `mcycle` counts clock cycles and `minstret` counts retired instructions. `mhpmcounter3`–`6` change only by a write to them, or by one when enabled. A write to either half of any of them replaces the increment of the 64-bit counter.

`HREADY`, `HRDATA`, `HRESP`, `ExternalStall`, the interrupt inputs and `MTIME_CLINT` are arbitrary in every cycle.
Reset may return at any time, and the claims start again after it, with the memories as they then are. They keep the data of a store that had written but not yet retired.
The core ignores `HRESP`: a bus error is not reported to the program.

### With `EXTERNAL_STALL_SUPPORTED` = 1

The `extstall_` derivatives set this parameter for an external tracer. `core_extstall` is a second proof, for this core. It sets the parameter in one place, `stallable` in `rv32imc_refine.sv`, and proves a weaker statement:

- All of the above holds only until an interrupt goes away during `ExternalStall` (the known problem below). `thm_withdrawn` proves that the proof stops only after `ExternalStall` and a falling interrupt input.
- The 29 cycles count only while `ExternalStall` is low, too.
- `ExternalStall` keeps every instruction from retiring and raises the stall signals. Bus transfers and flushes go on.

The other proofs here, in `../units` and in `../sail` do not depend on the parameter: only `wallypipelinedcore.sv` reads it, and none of them contains that file. `div_equiv.sv`, `mem_equiv.sv` and `spec_equiv.sv` are built with `config.vh`, where it is 0, and `regfile_equiv.sv` with no configuration.

The work was done in stages, and the final files prove all of them at once:

| Stage | Adds |
|---|---|
| 1 | RV32I and Zca in machine mode, IROM, DTIM and bus, static branch prediction, instructions that cross a word |
| 2 | M, with models of the multiplier and divider |
| 3 | Exceptions, Zicsr, the machine CSRs, user mode, MRET, counters |
| 4 | Interrupts and WFI |

## How it fits together

SymbiYosys runs the solvers: `core.sby` has a task for each design and each group of covers, and `check.sh` reports their results.

| Step | Files | Method |
|---|---|---|
| The core refines `rv32imc_spec` and `rv32imc_priv` | `rv32imc_refine.sv` | One-step induction |
| The same with `EXTERNAL_STALL_SUPPORTED` = 1, up to the known problem | `rv32imc_refine.sv` with `EXTSTALL` | One-step induction |
| `rv32imc_spec` agrees with `rv32e_spec` where that is defined | `spec_equiv.sv` | One combinational check |
| The 32-entry register file, latch and flop versions, matches its model | `regfile_equiv.sv` | Two-step induction |
| The full-size IROM banks and DTIM do what their one-word models allow | `mem_equiv.sv` | Two-step induction |
| The divider's control and timing are among those its model allows | `div_equiv.sv` | One-step induction |

### Contracts of the multiplier and divider

The core proof replaces `mul.sv` and `div.sv` by models with arbitrary results.
It proves that the operands and operation the unit captured are those of the retiring instruction (`thm_muldiv`), and that the instruction writes the half of the product, the quotient or the remainder that it names.
The values come from the proofs in `../units`, whose theorems are `step4_thm` and `step3_thm` for the multiplier and `thm_result` and `thm_busy` for the divider. They must show:

- **Multiplier.** `ProdM` is a function only of `ForwardedSrcAE`, `ForwardedSrcBE` and `Funct3E` in the last cycle with `reset | ~StallM`, unless `FlushM` was high in that cycle. `thm_mulflush` proves that it was low for every instruction that uses the product. It is the 64-bit product with the signs that `Funct3E` names, for all four multiply instructions. It holds while `StallM` is high.
- **Divider.** The operands and `DivSignedE` are captured in the cycle that starts a division. When the division finishes, `QuotM` and `RemM` are the RISC-V quotient and remainder of those operands, including division by zero and overflow, and they hold until the next division starts.
- **Divider control**, proved here by the task `div`. `DivBusyE` rises in the cycle the division starts and stays high for 0 to 16 more cycles. `FlushE & ~StallM` or reset abandons the division. The result waits while `StallM` is high.

### Link to Sail

`rv32imc_spec.sv` and `rv32imc_priv.sv` were transcribed by hand from Sail's text. These proofs check the transcription:

- `../sail` proves both files equal to Sail: the set of legal instructions, the integer instructions with all of x1–x31, jumps also to targets at 2 mod 4, loads, stores, instruction fetch, traps, CSRs, MRET, WFI and the choice of interrupt. They differ only in the choices listed below.
- `../units` proves the values of the M instructions, and that `decompress.sv` agrees with Sail. The specification uses `decompress.sv` too, so the proof here cannot see a wrong expansion. `../units` assumes that the PC is even and `misa.C` is 1. The first is `inv_pcalign` (`SpecPC[0]` is 0) with `thm_pc` (each instruction retires from `SpecPC`). `misa` is read-only in the RTL, and `../sail` proves that it is constant in Sail.
- `spec_equiv.sv` is a second, older link for RV32I: `rv32imc_spec` equals `rv32e_spec`, which `../../rv32e` proves equal to Sail. That reaches Sail only for x1–x15 and word-aligned jump targets.

## Where Wally and Sail make different legal choices

| Case | Wally, and this specification | Sail with `config/rv32imc/act/sail.json` |
|---|---|---|
| `mtvec` written with mode 2 or 3 | Mode becomes 0 or 1 | Keeps the old mode |
| `mcause` written with an unsupported cause | Bits 30:5 become 0 | Keeps the old value |
| `mhpmcounter3`–`6` | Count branches, jumps, returns and mispredictions when `mhpmevent` is not 0 | No events are configured |
| WFI | Waits until an interrupt is pending | May also resume after a time limit |
| `mstatus.TW` time limit | 2^16 cycles | 200 steps |
| Peripheral accesses | UART takes bytes only; GPIO, PLIC, SPI and PWM take words only; addresses between devices fault | One region from 0x02000000 to 0x11FFFFFF takes every size, with two exceptions. Its CLINT (0x02000000–0x020BFFFF) takes only words, at 0x02000000, 0x02004000, 0x02004004, 0x0200BFF8 and 0x0200BFFC. Its interrupt generator (0x0C000000–0x0C00001F) takes only words, at 0x0C000000 and 0x0C000004, and no store that sets a reserved bit of the second |
| Address 0x1000–0x1FFF | Access fault | Readable boot ROM |

Bits 12:11 of `mstatus` keep their old value when an unsupported mode is written, in both.

## Known problem

It needs `EXTERNAL_STALL_SUPPORTED` = 1, so the core of `config.vh` does not have it.

**Interrupt withdrawn during `ExternalStall` (`STRICT_INT`).** If an enabled interrupt appears while `ExternalStall` holds the pipeline and goes away before the stall ends, an instruction can turn into a NOP. An open pull request changes this. `core_extstall` stops if it happens. `STRICT_INT` is the same build without that exception, and `check.sh` requires it to fail from reset. When the RTL is fixed, that step reports FAIL. Then remove the exception.

## Assumptions

- The run starts with reset high. This is the only assumption in the elaborated design, also counting `src/`, and `../check.sh` checks that against `../assumptions.txt`; `div_equiv.sv` has the same one. Those under `GUIDE` only narrow the searches from reset for covers, mutants and the known problem, to short directed programs. No proof is built with them.
- Nothing is claimed until reset has been high for two cycles in a row. After a one-cycle reset the core can run a wrong first instruction if a fetch was in its second half.
- On paper: the proof tracks one arbitrary halfword of the IROM and one arbitrary word of the DTIM, so it holds for every one; and replacing the memories, register file, multiplier and divider by their models is sound.
- On paper: `mem_equiv.sv` and `div_equiv.sv` prove the properties that `rom_model.sv`, `ram_model.sv` and `div_model.sv` promise, but do not instantiate those models. That the two lists are the same must be read. `regfile_equiv.sv` does instantiate its model.
- Trusted tools: yosys-slang and Yosys translate the RTL. `../../common/certify.sh` repeats the proofs of the core, the register file, the divider control and `spec_equiv.sv` with CaDiCaL and checks its certificates with the verified checker `cake_lpr`, so no solver has to be trusted there. The memories are too large for that, so Bitwuzla, Yices and z3 each prove them. The covers rest on Bitwuzla.

## Not covered

- Code that a program changes. The IROM and DTIM are separate memories at the same addresses, so a store never reaches the instructions. The result matches a machine with one memory only if both start with the same contents and the program does not fetch what it has stored.
- Which events `mhpmcounter3`–`6` count, and the value of `time` beyond its being `MTIME_CLINT`.
- Which of an exception and an enabled interrupt in the same cycle is taken first. The proof accepts either.
- What peripherals do, and everything else outside the core.
- Synthesis, physical timing, and other configurations, except as said above for `EXTERNAL_STALL_SUPPORTED`.

## Running it

`../check.sh` runs this part with the others. To run it alone, with the tools of `../../install-tools.sh` on `PATH`:

```bash
./check.sh <output directory>             # PASS or FAIL for each step; exit code 0 only if all pass
MUTANTS=1 ./check.sh <output directory>   # also check that changes to the RTL are caught
```

The core induction takes about one minute of solver time on an idle machine; the covers and the known problem take most of the rest.

`mutants.sh` makes one change at a time to a scratch copy of the RTL, 41 in all, and gives each one of four results:

| Result | Meaning | Changes |
|---|---|---|
| RESET | A program from reset breaks a theorem | 37 |
| INDUCTION | Only the induction fails | 2: `tw_never` and `wfi_timeout`. Both break the theorem on the 2^16-cycle limit, which no search from reset can reach |
| ASSUMED | The change adds an `assume` to `hazard.sv`, which no program can show. `../../common/assumptions.py` sees it | 1: `assume_nostall` |
| MISSED | Everything passes | 1: `decomp_shared`, because the specification uses the same `decompress.sv`. `../units` catches it |

All of them change the core of `config.vh`. Four put back a problem that this core no longer has:

- `minstret_inc` and `minstreth_inc`: a write to one half of `minstret` no longer replaces the increment. `mcycleh_inc` is the same for `mcycleh`.
- `stall_obeyed`: the core obeys `ExternalStall` although `EXTERNAL_STALL_SUPPORTED` is 0. A program then loses an instruction when an interrupt goes away during the stall.

For `minstret_inc` and `stall_obeyed`, which need a directed program, the unchanged RTL has to pass the same search.

Changes to the values that `mul.sv` and `div.sv` compute are not visible here either; `../units` covers them.
