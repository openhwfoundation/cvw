# The FPU of rv64gc in the pipeline

<!-- SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1 -->

The proofs in `formal/fp` run one FP instruction alone, from reset.  The proofs here show that an instruction does the same in the pipeline, among any other
instructions, and that its operands, result and flags go where they belong.  Together they let the core proof replace `src/fpu/fpu.sv` by a model.
The RTL and the configuration are unchanged.

[CONTRACT.md](CONTRACT.md) has the exact statement, the table of every FP instruction with the theorem that covers it, and all assumptions.

| Script | What it proves | Time |
|---|---|---|
| `pipe.sh` | **Non-interference.**  Results, flags and write enables of any FP instruction in any pipeline are those of its run alone | 22 min |
| `regs.sh` | The FP registers are read and written in program order: register file, forwarding, stalls | 2 min |
| `commit.sh` | Integer registers, fflags, frm, mstatus.FS, and the memory accesses of FP instructions | 1.5 min |
| `model.sh` | The RTL does what `fpu_model.sv` and `fpu_model2.sv` allow, and `fregfile_model.sv` is the register file | 8 min |
| `coverage.sh` | The FPU accepts exactly the instructions in the table of CONTRACT.md | 6 s |
| `single.sh` | fmv, fli, fcvtmod.w.d, loads and stores do what the text of the Sail model says; fround and froundnx what `fround_spec.sv` says | 9 min |
| `mutants.sh` | Each of a list of changes to the RTL breaks a theorem, in a run from reset | hours |

## Running

    ./check.sh <sail-riscv 0.17.1 checkout> <output directory> <jobs>

The tools are those of `formal/install-tools.sh`.  A job needs up to 5 GB, for `cake_lpr`.  Set `LIMIT` to change the time limit of each solver run (7200 s).

## How the non-interference proof works

`pipe_equiv.sv` has two copies of the RTL.  Copy a is in a pipeline whose other inputs are arbitrary in every cycle.  Copy b runs one of a's instructions alone.
b's clock only ticks when the instruction moves in a (`tick.v`), so the two can be compared in every cycle, however long a stalls.
The invariants say that the registers which the instruction uses are equal in a and b, stage by stage, and for the divider also in every iteration.
Everything else in b is arbitrary, so the theorem also says that nothing else matters.
The proof is split by kind of instruction.  For the FMA kind the arithmetic block is replaced by an arbitrary function, the same one in a and b.

## What has to be trusted

- Yosys, yosys-slang, and the encoding into SMT and CNF.  Each induction is solved by Bitwuzla and again by CaDiCaL with a proof that `cake_lpr` checks.
- That the finished proofs of `formal/fp` and these read the same RTL in the same way, although ACL2 has its own Verilog reader.
- The step from "b is the run of the ACL2 theorem" to "the theorem holds for a", which is an argument in CONTRACT.md and not a formal proof.
- `fround_spec.sv`, a transcription, and the rules that the finished proofs write out themselves.  The table in CONTRACT.md marks them.

## Not covered

- Quad precision, and any configuration but rv64gc.
- What the LSU does with an FP access: the address, the bus, a misaligned access.  Only the NaN boxing in `subwordread.sv` is included.
- That the operands in the integer registers are right.  It is the subject of the core proof.
