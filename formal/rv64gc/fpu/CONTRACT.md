# What src/fpu/fpu.sv promises to the rest of the rv64gc core

<!-- SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1 -->

There are two models.  Each has the ports of the RTL module and takes its place in the core proof.  model.sh proves for both that every run of the RTL in
the pipeline is a run of the model: all outputs are equal in every cycle with reset = 0.  While reset is 1, only the control outputs are compared
(thm_ctl, from the second cycle on), not the values.  A proof that uses a model must therefore hold with any outputs in such a cycle; ../coreall/check.sh has steps for this.

- **Version 1, fpu_model.sv**: FP instructions with FS != 0 may do anything.  For a core proof without FP.
- **Version 2, fpu_model2.sv**: everything but the arithmetic.  For a core proof with FP.  It contains the RTL modules fctrl, fhazard, mux2, mux3 and the flops, and
  fregfile_model.sv with its shim.

## Promises of both versions

1. **Not floating point.**  If FS = 0, or the opcode is not LOAD-FP, STORE-FP, OP-FP, MADD, MSUB, NMSUB or NMADD, then IllegalFPUInstrD = 1.  An instruction
   decoded that way has FWriteIntE, FCvtIntE, FRegWriteM, FpLoadStoreM, SetFflagsM and FCvtIntW all 0 while it is in E, M and W.  It does not raise FPUStallD for
   the instruction behind it, and it raises FDivBusyE only if it is an integer divide.
2. **Division, integer or FP.**  Both use one divider and one state machine, in both versions.  A division starts in a cycle with StallM = 0 and the state IDLE, if IntDivE = 1 or an
   FP division is in E.  In version 1 any FP instruction with FS != 0 may be one; in version 2 it is fdiv or fsqrt.  FDivBusyE is 1 in that cycle and for 0 to P.FPDUR = 9 more cycles,
   and at no other time.  Then the state is DONE until StallM = 0.  FlushE = 1 with StallM = 0, or reset, abandons it, and the next one is not affected.
   So `state` != IDLE does not say that the division is an integer one: add IntDivE.
3. **Its result.**  From the cycle after DONE is reached until the next division of any kind starts, FIntDivResultM is one value, as long as Funct3M[1] is that of the
   divide.  Only the start of a division takes it away, and none starts while StallM = 1.  So it stays for as long as the divide is in M, whatever is in E (`thm_keep`).
   Its value is the subject of ../units (`thm_result`).  FIntDivResultW is FIntDivResultM registered with StallW and FlushW.

Funct3M[1] chooses between quotient and
remainder in every cycle, so an ADD behind a REM sees the quotient.  The core has to show Funct3M[1] = Op[1] while the divide is in M or enters W.

## Promises of version 2 for FP instructions

4. **Decoding, stalls, write enables.**  Those of the RTL's fctrl and fhazard, which are in the model.
5. **Operands.**  `TagM` = {On, Instr, Frm, X, Y, Z, A} belongs to the instruction in Memory, and `TagW` to the one in Writeback.  Instr and Frm are InstrD and FRM_REGW
   of its last cycle in Decode.  X, Y, Z (after forwarding) and A = ForwardedSrcAE are those of the first cycle of a division or square root, and those of the last cycle in
   Execute of any other instruction (`thm_tag`).
6. **Timing.**  Only fdiv, fsqrt and integer divides start the divider of promise 2.
7. **Results.**  In Memory, `ResM` holds the FP result, the integer result, the conversion to integer and the flags.  Those that the instruction delivers are arbitrary, and constant
   for as long as it is in Memory.  SetFflagsM is 0 for loads and stores, and FWriteDataM of a store is Y.  The other values may change in every cycle.
8. **Writeback.**  The register gets `FpResW`, or ReadDataW for a load.  FCvtIntResW is the conversion result.
9. **ResM is a function of TagM.**  This is not in the model.  It is the theorem of pipe.sh, below.  A core proof that needs it adds: for the instruction in Memory with
   `TagM.On` = 1, the delivered parts of `AnyRes` are F(TagM), for a function F.  F is the ISA's function by the finished proofs.

**The core has to show** that X, Y, Z and A of the tag are the register operands of the instruction, for each operand that it reads.  regs.sh shows it for the FP registers in the pipeline of fpu_env.sv
(`thm_x`, `thm_y`, `thm_z`), and the core gets it in its own refinement because the model contains the register file and the forwarding.
It also has to show that the hazard unit flushes the right instructions.  Here, FlushE, FlushM and FlushW define which instructions are discarded: if a trap did not flush Memory, no proof of this directory would fail.

## The link to the finished arithmetic proofs

**Theorem of pipe.sh** (pipe_equiv.sv, five runs that split the instructions into kinds).  Let T be any legal FP instruction that enters Execute in any run from reset: with any
instructions before, beside and after it, integer divides too, any stalls and flushes, and any writes to frm.  Let b be the run of the same RTL with T alone, below.  Then in every cycle in which T is in
Memory, SetFflagsM, the write enables and every result that T delivers are equal to those of b in Memory, and the same in Writeback (`thm_we`, `thm_flags`, `thm_f`, `thm_i`, `thm_c`, `thm_s`, `thm_weW`, `thm_fW`, `thm_cW`).
T leaves Execute only when its division is finished (`thm_done`, `thm_early`).

**The run b** is the run of the finished ACL2 proofs, input by input:

| Input | b | acl2/rtl.lisp `fpu-run` | acl2-divsqrt/rtl-div.lisp `div-run` |
|---|---|---|---|
| reset | 1 in the first cycle, then 0 | same | same |
| InstrD | 0, then T in the second cycle, then 0 | same | same |
| STATUS_FS, FRM_REGW | constant: the values that T had in Decode | constant `fs`, `frm` | same |
| RdE, RdM, RdW, ReadDataW, ForwardedSrcBE | arbitrary constants | arbitrary | arbitrary |
| Funct3E, Funct3M | one arbitrary constant | one variable `f3` | one variable `f3` |
| ForwardedSrcAE | constant: A of the tag | arbitrary `srca` | arbitrary |
| IntDivE, W64E | 0 | 0 | 0 |
| register file read ports | arbitrary values that make XE, PreYE, PreZE those of the tag | arbitrary `rd1`, `rd2`, `rd3` | arbitrary `rd1`, `rd2` |
| stalls and flushes | 0; for division and square root those of the RTL of hazard.sv, other inputs 0 | 0 | the RTL of hazard.sv, other inputs 0 |

So an ACL2 theorem with rd1, rd2, rd3, srca, instr and frm set to X, Y, Z, A, Instr and Frm of the tag gives the result of T in any pipeline.
The Flocq, HardFloat and SMT-LIB proofs start from any state, with the instruction not stalled or flushed as it enters Execute and Memory, IntDivE = 0 and an idle divider.  b meets this too:
`inv_state`, `inv_idle` and `thm_alone`.  They are never applied to a itself, so their conditions are not needed of the pipeline.

What joins the two is an argument on paper, as the tools are different: the RTL is read once by yosys-slang (here) and once by ACL2's VL.

## Every FP instruction word

coverage.sh proves that the FPU accepts an instruction word exactly when FS != 0 and it is in one of these classes, and that no word is in two of them.
fmvh and fmvp do not exist in rv64gc (they need Q or RV32) and are illegal, as is every Q format.
The theorem names of acl2 end in -h, -s and -d.  "own rules" means that the reference states the rule itself, so that a person has to review it.

| Class | Main theorem | Second reference | What the result rests on |
|---|---|---|---|
| fmadd fmsub fnmsub fnmadd | acl2 `fma-h`, `fma-s`, `fma-d` | flocq `fma_spec`; hardfloat | ACL2: Russinoff's library, Flocq: its own; own rules for NaN, boxing, flags |
| fadd fsub | acl2 `fadd-*` | flocq `fma_spec`; hardfloat; smtlib | same |
| fmul | acl2 `fmul-*` | flocq `fma_spec`; hardfloat; smtlib | same |
| fdiv, fsqrt | acl2-divsqrt `fdiv-h-correct` `fdiv-s-correct` `fdiv-d-correct`, `fsqrt-h-correct` `fsqrt-s-correct` `fsqrt-d-correct` | none | exact quotient or root, rounded; own rules in rvdiv.lisp |
| feq flt fle | acl2 `feq-*` `flt-*` `fle-*` | flocq `cmp_correct`; sailfloat; hardfloat; smtlib | also Sail's execute clause, with Sail's lib/float |
| fleq fltq | acl2 `fleq-*` `fltq-*` | sailfloat; hardfloat; smtlib | same |
| fmin fmax | acl2 `fmin-*` `fmax-*` | flocq `cmp_correct`; sailfloat; smtlib | same |
| fminm fmaxm | acl2 `fminm-*` `fmaxm-*` | sailfloat; smtlib | same |
| fclass | acl2 `fclass-*` | flocq `cls_correct`; sailfloat; smtlib | same |
| fsgnj fsgnjn fsgnjx | acl2 `fsgnj-*` `fsgnjn-*` `fsgnjx-*` | flocq `sgn_correct`; sailfloat; smtlib | same |
| fcvt between formats | acl2 `fcvt-s-h` `fcvt-d-h` `fcvt-d-s` `fcvt-h-s` `fcvt-h-d` `fcvt-s-d` | flocq `ff_correct`, `ff_er`; hardfloat; smtlib | as fadd |
| fcvt from integer | acl2 `fcvt-{h,s,d}-{w,wu,l,lu}` | flocq `if_correct`, `if_er`; hardfloat; smtlib | as fadd |
| fcvt to integer | acl2 `fcvt-{w,wu,l,lu}-{h,s,d}` | flocq `fi_correct`; hardfloat; smtlib | as fadd |
| fround froundnx | single.sh `FROUND`, fround_spec.sv | smtlib | **own transcription** of the definition, in exact integers.  Sail calls SoftFloat here, so its text says nothing.  smtlib has the theory's roundToIntegral, without a certificate |
| fli | single.sh `FLI_H` `FLI_S` `FLI_D` | none | text of the Sail model |
| fcvtmod.w.d | single.sh `FCVTMOD_W_D` | none | text of the Sail model |
| fmv.x.h fmv.x.w fmv.x.d | single.sh `FMV_X_*` | none | text of the Sail model |
| fmv.h.x fmv.w.x fmv.d.x | single.sh `FMV_*_X` | none | text of the Sail model |
| flh flw fld | single.sh `LOAD_FP` | none | text of the Sail model; subwordread.sv is included.  The address, the bus and a misaligned access are the core's |
| fsh fsw fsd | single.sh `STORE_FP` | none | same, without subwordread.sv |
| c.fld c.fsd c.fldsp c.fsdsp | ../units decompress.sh, then as fld, fsd | none | text of the Sail model |

The decoder against Sail's decoder for every FP word, FS and frm is `fdecode_equiv.sv` in ../sail.

## What FP instructions do to the rest of the core

commit.sh proves it with the RTL of the ieu, hazard, csru and csrsr around the FPU.  The glue between them is copied from ifu.sv and csr.sv.

- fflags is the OR of the flags of the instructions that have retired since the last write (`thm_flags`), and frm is the last value written (`thm_frm`).
- An instruction decodes with the frm and FS of its place in the program (`thm_rm`, `thm_on`).
- FS becomes Dirty when an instruction writes an FP register or raises a flag, or when a CSR instruction writes fflags, frm or fcsr (`thm_fs`).  Sail's setting is `Fflags_Dirty_Flag`, the same rule.
- Integer registers get FIntResM or FCvtIntResW and nothing else (`thm_xwe`, `thm_xval`), and forwarding never takes a conversion result before it exists (`thm_fwd`, `thm_fwdm`).
- MemRWM and Funct3M are those of the load or store (`thm_mem`).

## What the FPU needs from the pipeline

Nothing is assumed about it.  The harnesses contain the RTL of controller.sv and hazard.sv, connected as in wallypipelinedcore.sv, and every other input is arbitrary in every cycle.

## Assumptions

`check.sh` lists every assume.  There are three kinds.

| Kind | Where | Why it is no restriction |
|---|---|---|
| `start_in_reset` | all | The run starts with reset = 1.  The testbench or the board must do it |
| `choose_*` | model_equiv, model2_equiv, pipe_equiv | It sets a value that the model or b leaves arbitrary.  The theorem says "there is a run of the model", and this is that run |
| `same_function` | pipe_equiv, FMA kind | fma.sv has no state, so equal inputs give equal outputs.  pipe.sh stops if a file in src/fpu/fma has a flop or an always_ff |
| `assume_fs` | single_equiv | FS != 0 in Decode.  With FS = 0 the instruction is illegal (coverage.sh), and promise 1 holds |
