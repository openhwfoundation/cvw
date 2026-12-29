# What the units of the rv64gc core compute

<!-- SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1 -->

These are the exact claims about the units that ../coreall replaces by models.
"Sail" is sail-riscv 0.17.1 with config/rv64gc/act/sail.json.  A cycle "counts" for a stage when its Stall signal is 0.

## 1. Multiplier, src/mdu/mul.sv and mdu.sv (mul.sh)

- Let A, B and F be ForwardedSrcAE, ForwardedSrcBE and Funct3E in the last cycle with StallM = 0, and let FlushM = 0 in it.  In every later cycle up to and
  including the first with StallM = 0, ProdM is the 128-bit product of A and B, signed × signed for F = 001, signed × unsigned for 010 and unsigned × unsigned
  for every other F below 100.  So for 000 ProdM[63:0] is the product modulo 2^64.  After reset or FlushM = 1 nothing is
  said about the value of ProdM, but it does not change over a cycle with StallM = 1 and reset = 0.
- mdu.sv makes the MUL, MULH, MULHSU, MULHU or MULW result from it, and these are the values that Sail writes to rd.

## 2. zbc, zbkx, zknde64, zknh64 (int.sh, step4_ and step5_)

For all operands, the output is what Sail writes to rd for the instruction with that select code.  Notes:

- zbc needs RevA = A with its bits reversed.
- zknde64 with 1000 (aes64im) does not depend on B or round, with 0010 (aes64ks1i) not on B, and with the other codes not on round (aes_free.sv).
- aes64ks1i is claimed for round 0 to 10.  Nothing is claimed for select codes that are not in the table, or for ZBKXSelect with undefined upper bits.
- The decoder gives these codes: step5_ proves it from the instruction word, for the RTL's controller and bmuctrl.

## 3. Integer execution (int.sh)

While a word that was legal in Decode is in the Execute stage, the integer unit writes to rd what Sail writes, and has no other effect, for LUI, AUIPC, OP, OP-IMM,
OP-32 and OP-IMM-32 with Zba, Zbb, Zbc, Zbs, Zbkb, Zbkx, Zkn and Zicond.  Among the words with these opcodes, the RTL's decoder accepts exactly those that Sail accepts.
MUL and DIV words are not in this claim: see 1 and 5.
ori x0 is a prefetch hint for the RTL, which may raise a prefetch and writes no register; Sail's Zicbop clauses are not compared.

## 4. Decompressor, src/ifu/decompress.sv (decompress.sh)

- A word with bits 1:0 = 11 passes unchanged and is legal.
- For every other 16-bit value, IllegalCompInstrD = 1 exactly when Sail does not decode it, and then InstrD is the 16-bit value.
- If it is legal, InstrD has the same meaning: for loads, stores, jumps, branches, c.mul, c.ebreak and floating-point loads and stores Sail decodes both words to the same
  instruction, except that the compressed one is 2 bytes long; for the others the same registers change in the same way.  Hints become addi x0, x0, 0.
- **Exception: floating point off.**  With mstatus.FS = 0, Sail does not decode c.fld, c.fsd, c.fldsp and c.fsdsp.  decompress.sv passes them on as fld and fsd, and does not
  look at FS.  The claim for these four is for FS != 0.  *Who must prove the rest:* fctrl.sv must reject the expanded word when FS = 0, and the core
  must report the 16-bit word in mtval.

## 5. Integer divide, src/fpu/fdivsqrt in src/fpu/fpu.sv (idiv.sh)

- **Start.**  With IntDivE = 1, StallM = 0 and the state IDLE, FDivBusyE = 1, and the unit takes ForwardedSrcAE, ForwardedSrcBE, Funct3E and W64E of this cycle.
- **Busy.**  FDivBusyE stays 1 for 0 to P.FPDUR = 9 more cycles, and then the state is DONE, unless reset = 1, or FlushE = 1 with StallM = 0, abandons the divide.  The state is
  then IDLE in the next cycle, so the next divide can start, and it is not affected.
- **Result.**  From DONE until the next divide or square root starts, FIntDivResultM is the result of DIV, DIVU, REM or REMU (Funct3E = 100 to 111), or of the W form, if
  Funct3M[1] is the captured Funct3E[1].  It is the value that Sail writes to rd, for division by zero and overflow too.
- **Writeback.**  FIntDivResultW is FIntDivResultM registered with StallW and FlushW.
- The state DONE lasts until StallM = 0.

## Assumptions

| Assumption | Where | Why, and who proves it |
|---|---|---|
| The run starts with reset = 1 in the first cycle | idiv_equiv.sv, idiv_fpu.sv | The way the chip starts |
| misa.M = 1, misa.C = 1 | *_sail.sv, int_equiv.sv, decompress_equiv.sv | Hardwired in csrm.sv; the core |
| FS != 0, misa.F = 1 and misa.D = 1, only for the four words of section 4 | decompress_equiv.sv | See the exception there |
| While a valid instruction is in E, PCE is its PC, ForwardedSrcAE is its rs1 in the Sail state unless the opcode is LUI or AUIPC, and ForwardedSrcBE is its rs2 if the opcode is 33 or 3B (hex).  Nothing is assumed for an operand that the instruction does not use | int_equiv.sv: operand_a, operand_b, operand_pc | The core (forwarding: thm_ops in ../core/rv64gc_refine.sv; PC) |
| While an instruction that was not flushed is in M, Funct3M is the Funct3E with which it left E | mdu_equiv.sv | The core: the registers of the IEU and the MDU move together |
| SqrtE = 0 when an integer divide starts and while it is busy | idiv_equiv.sv | Proved in idiv_fpu.sv with the RTL of controller.sv, fctrl.sv and hazard.sv |

The register files are replaced by arbitrary values (regfile_any.sv, fregfile_any.sv), which only makes the claims harder.

## What the core must do

- Use FIntDivResultM only while Funct3M is the Funct3E that the divide started with.
- Show that the operands and the operation of the cycle in which a unit takes them are those of the instruction that retires.
