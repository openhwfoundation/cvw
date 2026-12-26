# Proof that the rv32e core implements the Sail RISC-V model

This directory proves that `wallypipelinedcore`, in the `config/rv32e` configuration, runs every RV32E program the way the official Sail RISC-V model says.
The proof covers programs of any length and any bus and stall timing.
It does not change the RTL.

It is a first version.
The limits below are part of the result.

## What is proved

For any program, starting from reset, until the program does something listed under *Not covered*:

- Instructions retire in program order, each from the right address, and each is the word memory holds there.
- After every instruction, registers x1–x15 and memory match the Sail model.
- Each load or store makes exactly one bus transfer, with the right address, size, direction, strobes and data. No other instruction makes a data transfer.
- An instruction retires within 20 cycles in which the bus is ready and `ExternalStall` is low, however many other cycles come between them.
- `ExternalStall` holds the pipeline.

`HREADY`, `ExternalStall`, `HRESP`, the interrupt inputs and undefined read data are arbitrary in every cycle, and reset may return at any time.

## How it fits together

| Step | Files | Method |
|---|---|---|
| The core refines `rv32e_spec` | `rv32e_refine.sv`, `rv32e_spec.sv` | One-step induction |
| The register file, latch and flop versions, matches its model | `regfile_equiv.sv`, `regfile_model.sv` | Two-step induction |
| `rv32e_spec` agrees with Sail on every instruction word | `sail/` | One combinational check for each of ten instruction classes |

Bitwuzla decides every step.
`../common/certify.sh` then turns each one into CNF, solves it again with CaDiCaL, and checks CaDiCaL's proof with `cake_lpr`, a proof checker that is itself formally verified.

## Running it

Run `formal-wally rv32e --tools <prefix>`, as described in `../README.md`.
It succeeds only if every step passes, and its report lists every `assume` in the proof files.

## What you have to trust

1. **Translation.** yosys-slang and Yosys read the SystemVerilog correctly, and `../common/induct.py` writes the right CNF.
2. **Checking.** `cake_lpr`, and the machine it runs on. The two solvers do not have to be trusted for the certified steps.
3. **The Sail export.** Sail 0.20.3's SystemVerilog backend, with the repairs in `../common/sail_sv.py`: its arithmetic right shift (used by `sra` and `srai`) is wrong, it does not truncate a sum whose width it computes, and a Boolean without a driver has to be arbitrary instead of 0. `sail/extract.py` also binds subtraction to the compiler's `sub_bits`, because sail-riscv's binding does not exist in this backend.
4. **The Sail stand-ins.** `sail/begin.sail` replaces Sail's memory path with one aligned access, because rv32e has no virtual memory, PMP or triggers. `sail/step.sail` is a short version of Sail's step function without traps or interrupts. The decode and execute text of each instruction is copied unchanged.
5. **The memory model.** `rv32e_refine.sv` models AHB memory that returns the last value written.
6. **Two arguments made on paper.** The proof tracks one memory word at an arbitrary address, so it holds for each word and therefore for all of them. Replacing the register file by its proved model is sound.
7. **The statement itself.** The `thm_*` assertions in `rv32e_refine.sv` say what is listed above.

There are two assumptions: the run starts in reset, and the PC given to the Sail comparison is aligned. The core proof establishes the second one (`inv_pcalign`).

## Not covered

This configuration has no traps, so the proof says nothing after a program first:

- executes an illegal or reserved encoding, or names x16–x31
- executes ECALL or EBREAK
- makes a misaligned access, or jumps to a misaligned address

It also makes no claim about:

- the instruction fetched from a word that the program has already stored to (there is no Zifencei)
- anything outside the core: the uncore, its RAM and the peripherals
- synthesis, timing, or any other configuration
