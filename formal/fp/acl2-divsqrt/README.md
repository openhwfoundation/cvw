# Divide and square root proofs in ACL2

These books prove that the FPU of CORE-V Wally, in `config/rv64gc`, returns the IEEE 754 and RISC-V result and flags for `fdiv` and `fsqrt` in half, single and double, for every operand and every rounding mode.
They cover one instruction, alone in the pipeline, from reset.
The RTL is not changed, and nothing is assumed about any part of the divider.

## What is proved

The final theorems are in `divsqrt.lisp`:

| Theorem | Instruction | Busy cycles, ordinary operands |
|---|---|---|
| `fdiv-h-correct`, `fsqrt-h-correct` | `fdiv.h`, `fsqrt.h` | 3 |
| `fdiv-s-correct`, `fsqrt-s-correct` | `fdiv.s`, `fsqrt.s` | 3 to 5 |
| `fdiv-d-correct`, `fsqrt-d-correct` | `fdiv.d`, `fsqrt.d` | 3 to 8 |

Each says, for all operands (NaN-boxed or not) and all five rounding modes, given in the instruction or in `frm`:

- The instruction is legal and does not stall in Decode.
- `FDivBusyE` is high for the number of cycles above, counted from the first cycle in Execute, and then low. Special operands (zero, infinity, NaN, a negative radicand) take 1 busy cycle.
- The five flags appear in the next cycle, Memory, and no flag is raised in any earlier cycle.
- The NaN-boxed result is written in the cycle after that, Writeback, and nothing is written earlier.
- Result and flags are those of `rv-div` and `rv-sqrt` in `rvdiv.lisp`, which round the exact quotient or root.

The range of cycles is a proved bound. The books do not say which operands stop early, only that stopping early gives the same answer.

## The divider of this configuration

Read from `src/fpu/fdivsqrt`. `RADIX` = 4, `DIVCOPIES` = 4 and `IDIV_ON_FPU` = 1, so four radix-4 stages in a row retire 8 bits a cycle.

**Scaling.**
Both operands are normalized, so subnormals are no special case after the first cycle.
Divide starts with x and d in [1, 2). The quotient is in (1/2, 2).
Square root starts with x = X/2 if the exponent is odd and X/4 if it is even, so x is in [1/4, 1) and the root is in [1/2, 1).

**Digits.**
Each digit q_j is −2, −1, 0, 1 or 2, with weight 4^−j; the first, j = 0, has weight 1.
Half, single and double use 2, 4 and 7 cycles, which is 8, 16 and 28 digits: Cycles = ⌈(Nf + 4) / 8⌉.

**Recurrence.**
Let Q be the sum of the digits so far and k = 4^−j the weight of the next one. The residual W is 4^j times what is left, x − Q·d or x − Q².

    divide        W' = 4 (W − q d)              Q' = Q + q k
    square root   W' = 4 (W − (2 Q q + q² k))   Q' = Q + q k

**Residual.**
W is kept in carry-save form as WS + WC, each 74 bits with 4 integer bits and 70 fraction bits.
Subtracting d or 2d adds the ones complement and a carry-in; the root's term is made whole in `fdivsqrtfgen4` and needs none.

**Result.**
On-the-fly conversion keeps U = Q and UM = Q − k_last as ordinary binary, where k_last is the weight of the last digit, so a negative digit needs no borrow.
Both have 71 bits. The quotient can touch 2, and U then wraps to 0; the proof carries Q modulo 2 for that reason.

**Choosing a digit.**
`fdivsqrtuslc4cmp` adds the top 8 bits of WS and WC and drops the last sum bit.
That gives an estimate in units of 1/8 that is never too high and is too low by less than 3/16.
It is compared with four limits from a table indexed by the three bits after the leading one of d, or of the root so far. The first two digits of a root have limits of their own.

**Stopping.**
The divider stops after the last cycle, or as soon as WS + WC = 0 is seen at the start of a cycle.
In the second case one more cycle of digits enters the registers. They are all 0, so the result stays exact (`exact-stays`).

**The end.**
If W is negative the result is UM, otherwise U. The sticky bit is W ≠ 0. For special operands it is 0.

## The invariant

Before digit j, with N = 2^70 and k_j = 2^(70−2j), as `div-inv` and `root-inv` in `srt.lisp`:

| | Divide | Square root |
|---|---|---|
| The equation | W·k_j = x·N − Q·d | W·k_j = x·N − Q² |
| Bounds on W | −8d ≤ 3W ≤ 8d | −48Q + 64k_j ≤ 9W ≤ 48Q + 64k_j |
| Bounds on Q, after one digit | 0 < Q ≤ 2 | 1/2 ≤ Q ≤ 1 |
| Digits so far | Q is a multiple of 4k_j | Q is a multiple of 4k_j |

In words: W stays within 8/3 of the divisor, or close to 16/3 of the root.
That is what digits up to 2 can still make good, so the digits not yet chosen can always reach the exact answer.
At the end, |W| so bounded means that the exact answer lies between Q − k and Q + k. The sign of W says on which side.

The table keeps these bounds for every estimate that can occur (`div-contain`, `root-contain`, `root-contain-1`).
For a root the truncated values alone are not enough: in column 0 the limits 12 and −13 would be too low.
The proof also needs that the root so far is a multiple of 4k, hence at least 4k below the next column, and that W is not negative while the root is exactly 1/2.

### Table entries that are never used

| Entry | Why | Theorem |
|---|---|---|
| Quotient, digit 0: 0, −1, −2 | x ≥ 1, so the estimate is at least 8 | `first-quotient-digit` |
| Root, digit 0: every digit but 1 | x is in [1/4, 1), so the estimate is 0 to 7 | `first-root-digit` |
| Root, digit 1: +1, +2 | The root so far is 1, so W < 0 | `second-root-digit` |
| Root equal to 1, any later digit: +1, +2 | The same | `root-column-7` |
| Root equal to 1/2: −1, −2 | x ≥ 1/4, so W ≥ 0 | `root-column-0-at-half` |

These are the unreachable entries that are proved. The books do not claim that every other entry is reached.

## How it fits together

| Step | Books | Method |
|---|---|---|
| The specification on exact numbers | `rvdiv` | Definitions |
| The digit table keeps the invariant; unreachable entries | `srt` | ACL2 proof |
| The same for one bit-level stage with carry-save and on-the-fly registers | `stage`, `keeps`, `stage-is` | ACL2 and FGL |
| Four stages in a row | `chain` | ACL2 proof |
| From the last W and Q to the rounded quotient or root | `final`, `result` | ACL2 proof |
| The RTL as a function, with places to cut it | `rtl-div` | Translation, and a proof that the cuts are sound |
| Each of the 7 cycles of the RTL is four stages of the model | `cycle` | FGL with CaDiCaL |
| Normalizing, scaling, exponent and cycle count | `start` | FGL with CaDiCaL |
| Choosing U or UM, and the sticky bit | `done` | FGL with CaDiCaL |
| Exponent, subnormal results, rounding, flags, special operands | `post-*` | FGL with CaDiCaL |
| Joining the parts | `finish`, `run-base`, `steps`, `divsqrt` | ACL2 proof |
| Worked cases with known answers | `examples` | Evaluation of the RTL model |

The run of the RTL is cut at the registers between cycles, so the solver never sees more than one cycle of digits.
A cut is not an assumption: ACL2 proves that a theorem about the cut run holds for the run itself, and the final theorems are about the run with nothing cut.

CaDiCaL writes a proof for each problem and ACL2 checks it, so the solver is not trusted.
Before each proof FGL also asks the solver to satisfy the hypotheses, so no lemma holds only because its hypotheses contradict each other.

The books of `../acl2` are used without change: the specification of rounding, the integer model of rounding `kround`, and the solver setup.
The plan was to use `srt.lisp` of the RTL library for the induction. These books prove their own instead: the limits for the first two root digits, and the reachability facts above, are particular to this divider.

## Assumptions

The hypotheses are in `inputs-ok` in `run-base.lisp`, and in the inputs that `div-run` holds constant.

- One instruction enters from reset with the divider idle. Nothing but the divider stalls the pipeline and nothing flushes it. The hazard unit is the real one, with its other inputs at 0.
- No integer divide uses the unit: `IntDivE` = 0 and `W64E` = 0.
- `FS` is not Off, and the rounding mode is one of the five legal ones.
- The register file's read ports may return any 64-bit values. All other inputs may be anything.

## What you have to trust

1. **The definitions**: `rvdiv.lisp`, `../acl2/rvfp.lisp` and the library functions they use, and `inputs-ok`, `done-at` and `done-by` in `run-base.lisp`.
2. **The reading of the SystemVerilog.** ACL2's VL library parses and elaborates the source. It is a program, not a proved translator.
3. **ACL2 and SBCL.** The hardware libraries use trust tags. `srt`, `rvdiv`, `final` and `result` use none.

## Not covered

- Integer divide and remainder, which share this unit in rv64gc. Not tried.
- An instruction that follows another, or that is stalled or flushed. That the divider returns to idle after an operation is not proved.
- The register file, forwarding, and the accumulation of flags in `fcsr`.
- Other configurations: other radix or number of copies, and quad.

## Can the proof fail?

Each fault was made in a copy of the RTL. The lemmas about the RTL were then run again: cycles 1, 2, 3 and 7, start, done, post, and special operands.
A sample of 9079 TestFloat vectors was also run through the ACL2 model of the faulty RTL.
With no fault, every lemma proves and every vector agrees.

| Fault | Lemmas that fail, each with a counterexample | Vectors wrong: half, single, double (divide/root) |
|---|---|---|
| Digit table: the limit for +2 in column 0 is 15, not 12 | cycle 1, 2, 3, 7 (divide, root) | 59/5, 116/13, 144/20 |
| Digit table: a root of exactly 1 uses column 0, not 7 | cycle 1, 2, 3, 7 (root) | 0/73, 0/83, 0/96 |
| One carry bit of the residual is dropped (bit 40) | cycle 1, 2, 3, 7 (divide, root) | 59/0, 60/0, 992/0 |
| One carry bit of the residual is dropped (bit 19) | cycle 1, 2, 3, 7 (divide, root) | 59/0, 37/0, 477/0 |
| No carry-in for −2d | cycle 1, 2, 3, 7 (divide) | 59/0, 61/0, 81/0 |
| A wrong bit in the root's term for a digit of −1 | cycle 1, 2, 3, 7 (root) | 0/407, 0/483, 0/520 |
| A +1 at digit 25 is lost, *double only* | cycle 7 (divide, root) | 0/0, 0/0, 186/141 |
| The last bit of a double divisor is ignored for a digit of 1, *double only* | cycle 1, 2, 3, 7 (divide) | 0/0, 0/0, 423/0 |
| One cycle of digits too few | start (divide, root) | 1022/696, 794/610, 1124/723 |
| One cycle of digits too few when the format is double, *double only* | start (divide, root) | 0/0, 0/0, 1124/723 |
| The exponent parity of a normal radicand is inverted | start (root) | 0/683, 0/709, 0/723 |
| The quotient's exponent ignores a subnormal divisor | start (divide) | 37/0, 28/0, 17/0 |
| x / infinity runs the digits; only the timing changes | start (divide) | 0/0, 0/0, 0/0 |
| The sticky bit is 0 when the residual is negative | done (divide, root) | 45/34, 15/4, 152/227 |
| A negative residual does not select UM | done (divide, root) | 63/113, 45/60, 239/224 |
| The zero test ignores the residual's sign bits | cycle 1, 2, 3, 7 (divide, root); done (divide, root) | 109/0, 100/0, 46/0 |
| A quotient just below the smallest normal is not shifted | post (divide) | 13/0, 3/0, 3/0 |
| 0 / 0 raises DZ as well as NV | special (divide) | 0/0, 0/0, 0/0 |

Half uses cycles 1 and 2, single 1 to 4, double 1 to 7. The faults marked *double only* leave the results of half and single right.
A cycle lemma holds for any registers that satisfy the invariant, whatever the format, so it can fail for a fault that half never shows.
The vectors miss two of the 18 faults: one changes only the timing, and the sample has no 0 / 0.
For three others the root lemmas fail although no root vector does. The failing state may be rare there, or one that no operand reaches.
These runs are not part of `check.sh`.

## Tests

- `examples.lisp`: 16 cases with answers found by hand, among them a tie to zero from a subnormal, an overflow, a divide by zero and a badly boxed operand.
- `div-test.sh`: the specification against TestFloat vectors, which come from Berkeley SoftFloat.
- `rtl-test.sh`: the ACL2 model of the RTL against the same files.

These test the definitions and the translation. They are not proofs.

## Running it

```bash
VECTORS=$WALLY/tests/fp/vectors formal/fp/acl2-divsqrt/check.sh
```

It needs what `../acl2/check.sh` needs: ACL2 8.7 on SBCL 2.5.11 with the hardware and RTL books certified, gcc, and CaDiCaL 2.1.3.
Set `ACL2`, `BUILD`, `SRC` and `JOBS` as the script describes. Up to three books run at a time, each limited to 12 GB.
A complete run took 16 minutes on a busy shared machine; the longest book, `cycle`, took 4.

Versions and licences are those listed in `../acl2/README.md`.
