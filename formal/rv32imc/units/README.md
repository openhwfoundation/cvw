# Proof of the rv32imc multiplier, divider and decompressor

This directory proves that three units of the `config/rv32imc` configuration compute what the official Sail RISC-V model says.
The proof of the core in `../core` can then treat them as known functions.
It does not change the RTL.

## What is proved

**Multiplier** (`src/mdu/mul.sv`, 32 bits).
`ProdM` is the 64-bit product of the operands in the last cycle with `StallM` low, for as long as `StallM` stays high after it.
`Funct3E` in that cycle selects the signs: 001 takes both operands as signed, 010 only the first, 000 and 011 neither.
This holds when `FlushM` and `reset` were low in that cycle. `ProdM` does not change while `StallM` is high, flushed or not.

**Divider** (`src/mdu/div.sv`, 32 bits, `IDIV_BITSPERCYCLE` = 2).
A and B are the operands in the cycle that starts the division.
From the end of the division until the next one starts:

- if B is not 0, |A| = |Q|·|B| + |R| and |R| < |B|. For signed division Q is negated when the signs of A and B differ, and R is negated when A is negative.
- if B is 0, Q is all ones and R is A.
- -2^31 / -1 gives Q = -2^31 and R = 0.

`DivBusyE` is high for at most 17 cycles in a row for one division, and a division that is not flushed or reset ends with the result ready.

**Decompressor** (`src/ifu/decompress.sv`).
For every 16-bit word, and every value of the registers:

- the RTL calls it illegal exactly when Sail's `encdec_compressed` finds no Zca instruction, and then keeps the word for `mtval`
- otherwise, the 32-bit instruction from the RTL has the same effect in Sail as the instruction that Sail runs for the word (`ExecuteAs`): the same registers, next PC, load or store, and outcome. A hint that the RTL turns into a nop is covered by the same check.

32-bit instructions pass through unchanged.

**Sail's MUL, DIV and REM.**
`mdu_result.sv` is the known function: the 32-bit result of each of the eight instructions.
`sail.sh` proves that Sail's text in `extensions/M/mext_insts.sail` writes this value to `rd` and changes no other register.
The multiplier and divider proofs use the same modules, `mul_product` and `div_result`.

Sail defines DIV by `quot_round_zero` and REM by `rem_round_zero`: division of unbounded integers, rounded towards zero.
For B not 0 there is exactly one pair with |A| = |Q|·|B| + |R| and |R| < |B|. `div_unique` proves this for 32-bit values and `div_unique.smt2` for integers.
Rounding towards zero is that pair with the signs given above, so the theorem fixes both functions.
Sail treats B = 0 and the overflow case separately, with the results given above.

## How it fits together

| Step | Files | Method |
|---|---|---|
| Lemmas on arithmetic, for all values | `mul_ring.sv`, `div_unique.sv`, `sdiv_lemma.sv`, `mdu_lemmas.sv` | One check each |
| The registers hold the partial products of the captured operands | `mul_equiv.sv` | One-step induction |
| The partial products add up to the product | `mul_case.sv` | One check for each of 16 cases: the two sign bits and `Funct3E[1:0]` |
| Long division keeps \|A\| = Q·\|B\| + R | `div_ghost.sv` | One-step induction |
| The RTL divider is that long division, two bits per cycle | `div_equiv.sv` | One-step induction |
| The decompressor agrees with Sail | `decompress_equiv.sv`, `sail/` | One check for each of 18 classes |
| `mdu_result` agrees with Sail | `mdu_sail.sv`, `sail/` | One check for MUL, one for DIV and REM |

Each proof is a ladder of small steps.
The assertions of a step are named `stepN_...`; when a step is proved, later steps may assume it.
A lemma is a module proved by itself for all inputs, and assumed where it is instantiated.
`mdu.sh` and `sail.sh` list the steps, and `lib.sh` stops with FAIL if a step has nothing to prove.

Solvers are weak at multiplication and division.
Names starting with `uf_` in the scripts are runs in which `*`, `/` and `%` are replaced by unknown functions (`uf.v`).
The solver knows only that equal operands give equal results, so what it proves also holds for the real operators.

`sail/extract.py` checks that each instruction of `zca_insts.sail` is in exactly one class.
In each class, `eq_only` proves that Sail accepts only words that a table in `decompress_equiv.sv` gives to that class, and `eq_none` that the RTL rejects every word that the table gives to no class.
So the classes do not overlap and cover all 16-bit words.

## Running it

`../check.sh` runs this part with the others. To run it alone, with the tools of `../../install-tools.sh` on `PATH`:

```bash
./check.sh <sail-riscv 0.17.1 checkout> <output directory>
```

It prints PASS or FAIL for each step, and CHECKED for a certificate that `cake_lpr` accepted, and exits 0 only if every step passes.

`mutants.sh <work directory> <sail output directory>` breaks a copy of the RTL in 20 ways and shows that a named assertion fails for each.

## What you have to trust

1. **The assumptions.**
   - `start_in_reset`: the divider starts in reset.
   - `misa_c`, `misa_m`: Sail's `misa` has C and M set. The RTL hardwires them.
   - `pc_even`: the PC is even.
2. **Translation.** yosys-slang and Yosys read the SystemVerilog correctly, and `uf.v` maps the operators as described.
3. **The solvers.** Most steps are decided by two solvers, or by one and a certificate that `cake_lpr` checked. These rest on one:
   - `unique_result` and `width_`, by cvc5 with integer reasoning. The integer form of the first is also proved by z3.
   - `step1_quot` and `step2_rem` of `sdiv_lemma`, by Bitwuzla.
4. **The Sail export**, as in `../../rv32e`, item 3, for the configuration `config/rv32imc/act/sail.json`. `../sail/table.sail` takes the place of the function that tells which extensions are enabled; the `enabled` part of `../sail` proves them equal. `sail/wrap.py` also replaces the 128-bit signed `/` and `%` in the generated SystemVerilog by `sail/sdiv.svh`. `sdiv_lemma.sv` proves that they are equal, and an assertion shows that the operands are in range.
5. **The Sail stand-ins.** `begin.sail` of rv32e, with `ExecuteAs` added, and `sail/step.sail`, a short step function that decodes a 16-bit or a 32-bit word.
6. **Reading the Sail text.** Only the clauses of `zca_insts.sail` can match when Zca is the only compressed extension; the clauses in other files need Zcb, Zcf, Zcd, Zcmop, Zihintntl or Zicfiss. The `decode` part of `../sail` proves this (`kept`).
7. **Three joins made on paper.**
   - A lemma that was proved by itself for all inputs may be assumed where it is instantiated.
   - The 16 values of `CASE` in `mul_case.sv` are all values of the two sign bits and `Funct3E[1:0]`, so together they cover all operands.
   - `mul_equiv.sv` ends with the sum of the partial products that a second copy of `mul.sv` makes from the captured operands. `mul_case.sv` proves that this sum, a combinational function of the operands in the same RTL file, is the product.

## Not covered

- That a finished division is not started again while the core stalls: the task `div` of `../core/core.sby` proves that (`thm_done`).
- RV64, other values of `IDIV_BITSPERCYCLE`, and other extensions.
- That the core gives the units the right operands and uses their results: `../core` proves that.
