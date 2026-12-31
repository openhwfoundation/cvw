# Proof that the rv32e core implements the Sail RISC-V model

This directory proves that `wallypipelinedcore`, in the `config/rv32e` configuration, runs RV32E instructions the way the official Sail RISC-V model says.
More exactly, the core refines the RV32E instructions extracted from that model, on memory that is accessible at every address and has no side effects, between one reset and the next.
The proof covers programs of any length and any bus and stall timing.
It does not change the RTL.

The configuration is the one in `config/rv32e/config.vh`, unchanged. It has `EXTERNAL_STALL_SUPPORTED` = 0, so the core ignores `ExternalStall`.

It is a first version.
The limits below are part of the result.

## What is proved

For any program, starting from reset, until the program does something listed under *Not covered*:

- Instructions retire in program order, each from the right address, and each is the word memory holds there.
- After every instruction, registers x1–x15 and memory match the Sail model.
- Each load or store makes exactly one data transfer on the bus, with the right address, size, direction, strobes and data. No other instruction makes one.
- Every instruction fetch on the bus is a read of one aligned word, at the address of the fetch PC. This holds for any program, also one listed under *Not covered*.
- Every transfer is a single one, and its address and control signals do not change while it waits for `HREADY`.
- An instruction retires within 20 cycles in which the bus is ready, however many other cycles come between them. If the bus holds the core forever, nothing has to retire.

`HREADY`, `ExternalStall`, `HRESP`, the interrupt inputs and undefined read data are arbitrary in every cycle.
A read returns memory only in the byte lanes that its size and address name, and arbitrary data in the others, as AHB allows.

**Reset** may come at any time, and the statement starts again after it, with memory as it then is. A store writes memory when its bus transfer completes, which is before it retires. If reset comes between the two, the new run finds the stored value although the store never retired.

### With `EXTERNAL_STALL_SUPPORTED` = 1

This parameter lets an external tracer stall the core through `ExternalStall`. The step `core_extstall` proves the same statement for `rv32e` with the parameter at 1, which `stallable` in `rv32e_refine.sv` sets, with two changes:

- The 20 cycles count only while `ExternalStall` is low, too. If it holds the core forever, nothing has to retire.
- `ExternalStall` keeps every instruction from retiring and raises the stall signals of the Fetch, Decode, Execute and Memory stages. It does not freeze the core: a bus transfer goes on, so a store can reach memory during the stall, and a taken branch or jump can still flush the younger instructions.

The other steps do not depend on the parameter, because only `wallypipelinedcore.sv` reads it and none of them contains that file. The comparisons with Sail are built with `config.vh` or with no configuration, and `regfile_equiv.sv` with none.

## How it fits together

| Step | Files | Method |
|---|---|---|
| The core refines `rv32e_spec` | `rv32e_refine.sv`, `rv32e_spec.sv` | One-step induction |
| The same with `EXTERNAL_STALL_SUPPORTED` = 1 | `rv32e_refine.sv` with `EXTSTALL` | One-step induction |
| The register file, latch and flop versions, matches its model | `regfile_equiv.sv`, `regfile_model.sv` | Two-step induction |
| `rv32e_spec` agrees with the extracted Sail instructions on every instruction word | `sail/sail_equiv.sv` | One combinational check for each of ten instruction classes |
| The extraction and `rv32e_spec` leave out no instruction of Sail's decoder but those listed below | `sail/rv32e_decode_equiv.sv` | One combinational check over all 2^32 words |
| The extraction agrees with the complete Sail model on samples | `sail/samples.py`, `samples_equiv.sv` | A comparison with runs of the stock simulator. This is a test and not a proof |

Bitwuzla decides every step of the proof.
SymbiYosys runs it: `rv32e.sby` has a task for each design, and `check.sh` reports their results.
`../common/certify.sh` then turns each one into CNF, solves it again with CaDiCaL, and checks CaDiCaL's proof with `cake_lpr`, a proof checker that is itself formally verified.

### Inventory of the encodings

An instruction that both `sail/extract.py` and `rv32e_spec.sv` forgot would not show up in the comparison of the ten classes.
So `sail/decode.sh` takes all clauses of Sail's decoder, in the configuration `sail/rv32e.json`, and proves for each 32-bit word that the first clause that matches is one of these:

| Clauses | Status |
|---|---|
| `UTYPE`, `JAL`, `JALR`, `BTYPE`, `ITYPE`, `SHIFTIOP`, `RTYPE`, `LOAD`, `STORE`, `FENCE`, `FENCE_TSO` | Compared with Sail. `rv32e_spec` defines the word, unless the address or jump target is misaligned |
| `ECALL`, `EBREAK`, `MRET`, `WFI`, `SRET` | Not covered. Each matches only its one encoding |

No other clause matches any word, and `rv32e_spec` defines no word that Sail's decoder refuses.
Sail's decoder still has `SRET` here and refuses it when it executes.

### Samples from the stock simulator

`sail/samples.py` runs 400 random programs on the unmodified `sail_riscv_sim` 0.17.1, with the memory map that the proof uses.
It keeps about 800 of the 21,000 instructions, among them illegal and misaligned ones, and `samples_equiv.sv` checks that the extraction and `rv32e_spec` give the same registers, PC, load, store or trap for each.

## Running it

Run `formal-wally rv32e --tools <prefix>`, as described in `../README.md`.
It succeeds only if every step passes, and its report lists every assumption in the elaborated designs.
`../common/assumptions.py` compares them with `assumptions.txt`, by design, file and source line, and a step fails if there is another one, also one inside `src/`.

`MUTANTS=1 formal-wally rv32e --tools <prefix>` also changes a copy of the RTL in 11 ways, one at a time.
Ten changes break a theorem in a program that starts from reset, among them a byte-sized fetch, a wrong fetch address, and loads and stores of the wrong size.
The other one adds an `assume` to `hazard.sv`, which only the comparison of the assumptions can see.
The unchanged RTL breaks nothing in the first 14 cycles, and the induction shows that it never does.

## What you have to trust

1. **Translation.** yosys-slang and Yosys read the SystemVerilog correctly, and `../common/induct.py` writes the right CNF.
2. **Checking.** `cake_lpr`, and the machine it runs on. The two solvers do not have to be trusted for the certified steps.
3. **The Sail export.** Sail 0.20.3's SystemVerilog backend, with the repairs in `../common/sail_sv.py`: its arithmetic right shift (used by `sra` and `srai`) is wrong, it does not truncate a sum whose width it computes, and a Boolean without a driver has to be arbitrary instead of 0. `sail/extract.py` also binds subtraction to the compiler's `sub_bits`, because sail-riscv's binding does not exist in this backend.
4. **The Sail stand-ins.** `sail/begin.sail` replaces Sail's memory path with one aligned access, because rv32e has no virtual memory, PMP or triggers. `sail/step.sail` is a short version of Sail's step function without traps or interrupts. The decode and execute text of each instruction is copied unchanged. The certificates do not show that the extraction and the repairs keep the meaning of the complete model. The inventory and the samples above check them in part.
5. **The memory model.** `rv32e_refine.sv` models AHB memory that returns the last value written, at every address. `sail/rv32e.json` gives Sail the same platform, one RAM from 0 to 0xFFFFFFFF. It is valid for the stock simulator, which `check.sh` checks. A platform with less memory traps where this one does not: with RAM only at 0x80000000, Sail takes an access fault on `lw x5,0(x0)`.
6. **Two arguments made on paper.** The proof tracks one memory word at an arbitrary address, so it holds for each word and therefore for all of them. Replacing the register file by its proved model is sound.
7. **The statement itself.** The `thm_*` assertions in `rv32e_refine.sv` say what is listed above.

`assumptions.txt` lists every assumption:

- The run starts in reset.
- The PC given to the Sail comparison and to the samples is aligned. The core proof establishes this (`inv_pcalign`).
- In the inventory, the extension is one of Sail's enumeration, whose encoding has unused values, and the top bit of `vtype.vsew` is 0. Sail's reset clears that bit, only vector instructions write it, and the inventory shows that none decodes.

## Not covered

This configuration has no traps, so the proof says nothing after a program first:

- executes an illegal or reserved encoding, or names x16–x31
- executes ECALL, EBREAK, MRET, SRET or WFI
- makes a misaligned access, or jumps to a misaligned address

It also makes no claim about:

- the instruction fetched from a word that the program has already stored to (there is no Zifencei)
- anything outside the core: the uncore, its RAM and the peripherals
- memory with side effects, addresses without memory, and bus errors: the core ignores `HRESP`, and the memory model completes every transfer once `HREADY` is high
- full compliance with the AHB protocol, beyond what is listed under *What is proved*
- synthesis, timing, or any other configuration
