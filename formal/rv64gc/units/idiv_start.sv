///////////////////////////////////////////
// idiv_start.sv
//
// Purpose: How src/fpu/fdivsqrt/fdivsqrtpreproc.sv aligns the operands of an integer division
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// The inputs are signals of fdivsqrtpreproc.  idiv_pre.sv proves the assertions for that module with arbitrary inputs, and idiv_equiv.sv then
// assumes them for the divider.  The divisor is moved left by M + 7 bits, and the dividend so that the quotient takes whole cycles.

module idiv_start #(parameter N = 64, B = 70) (
  input logic         Int, RemOp, BZero, ALTB, Special,
  input logic [N-1:0] PosA, PosB,
  input logic [6:0]   M, NormShift,
  input logic [B:0]   Dnorm,
  input logic [B+3:0] X,
  input logic [3:0]   Cycles
);
  always_comb if (Int) begin
    s_special: assert (Special == (BZero | ALTB));
    if (~BZero & ALTB) s_less: assert (PosA < PosB);
    if (~Special) begin
      s_cycles: assert (Cycles >= 1 & Cycles <= 9 & M <= 63);
      s_norm:   assert (Dnorm[B] & 152'(Dnorm) == (152'(PosB) << (M + 7)));
      s_x:      assert (X[B+3:B+1] == 0 & (152'(X) << (8*Cycles)) == (152'(PosA) << (M + 9)));
      s_shift:  assert (NormShift == (RemOp ? 7'(M + 7) : 7'(72 - 8*Cycles)));
    end
  end
endmodule
