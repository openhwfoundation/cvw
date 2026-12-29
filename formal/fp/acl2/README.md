# FPU proofs in ACL2

These books prove that the FPU of CORE-V Wally, in `config/rv64gc`, returns the IEEE 754 and RISC-V result and flags for the operations below, for every operand and rounding mode.
The specification rounds exact rational numbers.
It is built on David Russinoff's floating-point library, which comes with ACL2 and is used in industry.
The RTL is not changed.

## What is proved

| Operation | Half | Single | Double | Time |
|---|---|---|---|---|
| `fclass`, `fsgnj`, `fsgnjn`, `fsgnjx` | Proved | Proved | Proved | 43 s |
| `feq`, `flt`, `fle`, `fltq`, `fleq`, `fmin`, `fmax`, `fminm`, `fmaxm` | Proved | Proved | Proved | 49 s |
| `fcvt` to and from the other two formats, and `w`, `wu`, `l`, `lu` in both directions | Proved | Proved | Proved | 61 s |
| `fadd`, `fsub` | Proved | Proved | Proved | 262 s |
| `fmul` | Proved | Proved | Proved | 91 s |
| `fmadd`, `fmsub`, `fnmsub`, `fnmadd` | Proved, 85 s | Proved, 368 s | Proved, 4164 s in ten books | |
| `fdiv`, `fsqrt` | In `../acl2-divsqrt` | | | |
| `fround`, `fli`, `fcvtmod`, moves | Not here; `../../rv64gc/fpu` compares them | | | |

Add, multiply and fused operations are proved given that `fmamult` multiplies.

*Proved* means all operands, NaN-boxed or not, all five rounding modes given in the instruction or in `frm`, the result register value with its NaN boxing, and all five flags.
Times are for the whole book, on a busy shared machine.
No proof timed out in the final version.

Each theorem runs the whole `fpu` module: decode, unpacking, the three pipeline stages, postprocessing and the write-back value.
It covers one instruction, alone in the pipeline, from reset, without stalls or flushes.

## How it fits together

| Step | Books | Method |
|---|---|---|
| The specification on exact rationals | `rvfp` | Definitions |
| Integer models of rounding and of each operation equal the specification, for every format up to 53 bits | `iround-base`, `iround`, `isum`, `order`, `arith`, `karith` | ACL2 proof |
| ACL2's Verilog reader turns the SystemVerilog into a function | `rtl` | Translation |
| That function equals the integer models | `easy`, `compare`, `convert`, `add`, `mul`, `fma-*` | FGL with CaDiCaL |
| Facts about products, the case splits, and joining the parts | `product`, `cases`, `join` | ACL2 proof |

The significand multiplier is not given to the solver.
One theorem shows what its two inputs are, whatever it returns.
Another shows that the result is right for any product that satisfies a few facts true of all products of those inputs.
A last theorem joins them, with the single hypothesis that the multiplier's output is the product of its inputs.
Add and subtract use the same path, as x × 1 + y.
Single and double add and FMA are split by the exponent difference and by whether the magnitudes add or subtract. Double FMA is also split by whether both multiplicands are normal, into 45 cases. A theorem shows that the cases leave nothing out.

CaDiCaL writes a proof for each problem and ACL2 checks it, so the solver is not trusted.
Before each proof FGL also asks the solver to satisfy the hypotheses, so no theorem holds only because its hypotheses contradict each other.
`examples` also runs eight worked cases with answers found by hand, among them an overflow, an underflow and an invalid operation.

## The specification

- **Rounding.** `rnd` and `drnd` of the library round a rational to a format, with an unbounded exponent and as a subnormal. The library has no RISC-V mode numbers; `rv-mode` maps RMM to the library's round-to-nearest-away.
- **Tininess after rounding.** Underflow is raised when the value rounded with an unbounded exponent is below the smallest normal number and the result is inexact.
- **NaNs.** The library's own instruction specifications are for x86 and Arm and pass NaN payloads on. RISC-V returns the canonical NaN, so `rvfp` says that directly. A signalling NaN raises NV, and so does infinity × 0 with a quiet NaN addend.
- **NaN boxing.** `unbox` turns a badly boxed operand into the canonical NaN and `box` fills the upper bits with ones.
- **fmin and fmax.** −0 is below +0, a single NaN operand is ignored, and two give the canonical NaN. The Zfa forms return the canonical NaN if either operand is a NaN.

`spec-test.sh` compares the specification with TestFloat vectors, which come from Berkeley SoftFloat: 99600 vectors sampled from 255 files, for half, single and double and all five modes, with no disagreement. This is a test of the definitions, not a proof.

## Running it

```bash
formal/fp/acl2/check.sh            # everything
formal/fp/acl2/check.sh rtl mul    # some books and what they need
```

It needs ACL2 8.7 built on SBCL 2.5.11, with the books under `rtl/rel11/lib`, `centaur/sv`, `centaur/vl` and `centaur/fgl` certified, and gcc and CaDiCaL 2.1.3.
Set `ACL2`, `BUILD` and `SRC` as the script describes.
Keep 24 GB of memory free: two books run at a time, and each holds a whole solver proof. `JOBS=1` halves that.
`lrat-trim.c` shortens those proofs; without it the double cases do not fit.

## What you have to trust

1. **The definitions** in `rvfp.lisp` and `run.lisp`, and those of the library functions they use.
2. **The reading of the SystemVerilog.** ACL2's VL library parses and elaborates the source files as they are, including the `cvw_t` parameter. VL is a program, not a proved translator. The evaluation of its output is proved.
3. **ACL2 and SBCL.** The hardware libraries use trust tags, for running the solver and for fast code. The pure mathematics books use none.
4. **The cuts.** `fmamult` multiplies, which its one line `Pm = Xm * Ym` says, and the register file returns some 64-bit value on each port.

## Assumptions

Each theorem's hypotheses are in `inputs-ok` and the theorem itself.

- The instruction enters from reset, no stall or flush occurs, and no integer divide uses the FPU. Another setting has not been proved.
- `FS` is not Off.
- The rounding mode is legal. `bad-rm` proves that otherwise the instruction is illegal.
- All other inputs may be anything.

## Not covered

- `fround`, `fli`, `fcvtmod` and the moves, which `../../rv64gc/fpu` compares, and divide and square root, which `../acl2-divsqrt` proves.
- The register file, forwarding, hazards, stalls, flushes, loads and stores, the accumulation of flags in `fcsr`, and the integer write-back outside the FPU.
- Quad precision. The models are proved only up to 53 bits, and rv64gc has no quad.
- The FMA cases were chosen by trial. A change to its datapath may need others.

## Can the proof fail?

Each fault below was made in a copy of the RTL, and the proof was run again.

| Fault | Book | Outcome |
|---|---|---|
| The addend is dropped too early in alignment | FMA half | Counterexample |
| Tininess is detected before rounding | FMA half | Counterexample |
| Infinity × 0 + a quiet NaN raises no NV | FMA half | Counterexample |
| `fmsub` does not negate z | FMA half | Counterexample |
| RMM rounds a tie to even | Add and multiply, half | Counterexamples |
| −0 and +0 are not equal | Compare half | 5 of 9 theorems fail |
| A negative value converted to unsigned raises no NV | Conversions | 6 of 30 theorems fail |
| The borrow from the addend's lost bits is ignored | FMA half, then one double case | Half still proves; double gives a counterexample |

The last one matters: in half the addend never leaves the double-width aligner, so that fault does no harm there. Half does not stand in for double.

## Versions and licences

| Tool | Version | Licence |
|---|---|---|
| ACL2 | 8.7 | BSD 3-clause |
| RTL library (`books/rtl/rel11`) | with ACL2 8.7 | see `books/rtl/rel11/license.txt` |
| Centaur libraries (SV, VL, FGL, satlink) | with ACL2 8.7 | MIT style |
| SBCL | 2.5.11 | public domain and BSD parts |
| CaDiCaL | 2.1.3 | MIT |
