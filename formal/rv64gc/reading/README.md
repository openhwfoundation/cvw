# Two readings of the FPU's RTL are the same machine

<!-- SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1 -->

The FPU's arithmetic, division and square root included, is proved in ACL2, which reads the SystemVerilog with VL and SV. The proofs about the pipeline read it with yosys-slang.
`check.sh` compares the two, one clock cycle at a time. It is a proof with SAT solvers and checked certificates, not a test with vectors.

## Claim

Take one of the two tops of the ACL2 proofs: `fpu_div_top` (the FPU and the hazard unit, divide and square root) or `fpu_top` (the FPU, everything else).
A bit of ACL2 *covers* a bit of yosys if it is equal or X. If the inputs, the registers and the cut nets of ACL2 cover those of yosys, then after one cycle the outputs, the watched nets and the registers of ACL2 cover those of yosys too, and none is Z.

ACL2 starts its runs with X in every register, and X covers anything. So by induction over the cycles: **if ACL2 proves that a net has a value of 0 or 1 in some cycle of its run, the netlist of yosys has that value there**, for the same inputs, and whatever yosys starts from.
All bits of all 41 registers and all outputs of both tops are compared, and also `we4` and `wd4` (what the FPU writes to its register file) and both factors of the FMA's product. This induction is an argument here, and not a formal proof.

## How it is done

1. `netlist.sh`: yosys-slang reads the top as the pipeline proofs do, and `signals.py` lists its ports and registers. So a register cannot be left out: one that ACL2 has in addition would be X, and `known.py` or `acl2.sh` would find it.
2. `acl2.sh`: ACL2 takes the design out of the certified book that its theorems use (`rtl-div.lisp`, `rtl.lisp`), checks that VL still reads the same design from the source, and writes one cycle of it as AIGER, two functions for each 4-valued bit (`step.lsp`).
   It fails if a result depends on anything but the registers and the inputs while the clock is low.
3. `pair.py` puts both beside each other, by name and bit. `solve.py` shows with cadical, signal by signal, that ACL2's bit always covers the one of yosys; cake_lpr checks each certificate.
4. `known.py`: covering would be empty if ACL2 had X everywhere. No bit is always X. In 16384 random patterns X came with format 3 (quad, not in this configuration), result select 3, a rounding mode above 4, or a digit that is not one-hot, where the RTL has `default: 'x`.

Cuts:

- Between the four radix-4 stages of a cycle, in the FMA's adder and in the postprocessor (kind `stage` in `signals.py`). These nets are free, but covered, and are also shown to be covered. `pair.py` checks that this has no circle, on both sides together.
- The register file is cut at its read ports. It is compared alone (`fregfile`), because it is written when the clock falls.
- The product of the FMA is cut. `fmamult` is not compared by a solver: ACL2 has one `*` of the two unsigned 53-bit nets, zero-extended to 106 bits, and yosys has one unsigned `$mul` with the same nets and width. This is a comparison of the text.

Controls: 12 changed lines of RTL, each on the side of yosys, and two of them also on the side of ACL2. Each has to be found in the signal where it shows first.

## Trusted

- SV's translation of a design to its bit-level functions, and its AIGER writer. The translation is proved in ACL2's books; here they are run, and not part of a theorem.
- yosys after reading: the gates are made with `prep`, `memory_map`, `techmap` and `aigmap`. The pipeline proofs use the same first steps.
- `pair.py` and the CNF of `solve.py`, for which the controls are the check.

## Not covered

- That the run of the ACL2 theorems (reset, one instruction, inputs) is the run of the copy `b` in `fpu/pipe_equiv.sv`: the table in `fpu/CONTRACT.md` says it input by input.
- RTL outside of the FPU and the hazard unit. No other unit has an ACL2 proof.

## Use

`./check.sh --steps` lists the steps. `./check.sh <sail-riscv checkout> <output directory> <jobs>` runs them in about 25 minutes with 2 jobs and 8 GB.
It needs the certified books that `formal/fp/acl2/check.sh` and `formal/fp/acl2-divsqrt/check.sh` leave behind: `BOOKS` and `BOOKS_DIVSQRT` are their build directories, and `ACL2_DIR` has ACL2 itself. `../check.sh` sets all three.
