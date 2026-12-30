# The arithmetic units and the decompressor of rv64gc against Sail

<!-- SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1 -->

The scripts here compare units of the RTL in config/rv64gc with the execute and decode text of sail-riscv 0.17.1, for all operand values.
[CONTRACT.md](CONTRACT.md) has the exact claims and the assumptions.

| Script | What it proves |
|---|---|
| enabled.sh | sail/table.sail, which replaces Sail's recursive currentlyEnabled in the other exports, is equal to it for the extensions that it lists |
| mul.sh | src/mdu/mul.sv, src/mdu/mdu.sv: MUL, MULH, MULHSU, MULHU, MULW, and when the operands are taken |
| int.sh | Instruction word to register write for the integer instructions, through controller.sv, bmuctrl.sv and the execute stage; 40 classes |
| decompress.sh | src/ifu/decompress.sv: legal words, expansions, hints; 27 classes |
| idiv.sh | src/fpu/fdivsqrt for integers: DIV, REM, unsigned and W forms, special cases, timing |
| mutants.sh | Changes to the RTL are caught |
| check.sh | All of them |

    export PATH=<tools>/bin:$PATH
    ./check.sh <sail-riscv 0.17.1 checkout> <output directory> <jobs>

## How the divider proof works

A direct comparison is far too hard for a solver.  The proof uses the recurrence.  After c cycles, with W the partial remainder, U the digits so far, and X and D the
aligned operands:

    W * 2^(72-8c) + 4 * U * D = X * 2^72        and        |3W| <= 8D

1. srt_step.sv: one digit keeps the bound and changes W by the digit times D.
2. idiv_start.sv: the alignment before the first cycle.
3. idiv_equiv.sv: four digits in a cycle (eq steps), the equation by induction (eqn_sum), and the end with the correction of a negative remainder (end steps).
4. idiv_final.sv: quotient and remainder are unique, so these are the ones that / and % give.
5. idiv_sail.sv: Sail's 128-bit signed division gives the same (sdiv_lemma.sv).
6. idiv_fpu.sv: the real decoder, FPU and hazard unit keep the promises that step 3 assumes.

In a step whose solver is called uf_ or ufr_, products and divisions are uninterpreted functions, and the facts about them come from the ring_, scale_, power_, u0_ to u3_ and
def_div steps, which are proved with the real operators.  ufs_ is the same, after signed / and % are written with the unsigned ones (sdiv_def.v).
cvc5int and z3int calculate with whole numbers instead of bits, each with a translation of its own.

## Checks against an empty proof

- The function `enabled` in lib.sh fails a `comb` or `split` step if none of its assertions can ever be enabled under its assumptions.  It prints a NOTE if only some can.
- Covers show that the interesting cases can happen, from reset where the design has a state.
- Names of steps select assertions strictly: `digit` is not `digits1.ring_`.
- If a flip-flop is deleted to make its state arbitrary, its init attribute must go too.  Otherwise write_smt2 still fixes the initial value, and the step proves nothing.

## What you have to trust

- Sail's compiler to SystemVerilog, with the repairs in formal/common/sail_sv.py, and yosys-slang and Yosys.
- sail/extract.py takes the clauses from the model by their text.  begin.sail, arith.sail, compressed.sail and same.sail are written by hand: they give the instruction word to
  the official decoder and execute function and collect the register writes.
- sail/wrap.py: names for Sail's assertions, and sdiv.svh in place of its 128-bit signed / and %, which sdiv_lemma.sv justifies.
- For a step without CHECKED, the solvers that it names.  `check.sh` prints ONE SOLVER for these.

## Not covered

- Pipeline, forwarding, traps and the PC: ../core.  Floating-point results.
- Other clauses of Sail for the same words, which are not in the exports: the prefetch hints of Zicbop.
- Select codes that the decoder never makes.
