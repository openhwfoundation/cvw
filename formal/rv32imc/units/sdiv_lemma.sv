///////////////////////////////////////////
// sdiv_lemma.sv
//
// Purpose: Prove that the functions of sail/sdiv.svh are signed / and % for operands of magnitude below 2^32
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

`include "sail/sdiv.svh"

// Division gives the same result in 128 bits as in 32
module udiv_width (
  input logic [31:0] A, B
);
  logic [31:0]  Q, R;
  logic [127:0] WideQ, WideR;
  assign Q     = A / B;
  assign R     = A % B;
  assign WideQ = 128'(A) / 128'(B);
  assign WideR = 128'(A) % 128'(B);
  always_comb if (B != 0) begin
    width_quot: assert (WideQ == {96'b0, Q});
    width_rem:  assert (WideR == {96'b0, R});
  end
endmodule

module sdiv_lemma (
  input logic [127:0] A, B
);
  logic [127:0] AbsA, AbsB, Quot, Rem, AbsQuot, AbsRem;
  logic         InRange;
  assign AbsA    = sdiv_abs(A);
  assign AbsB    = sdiv_abs(B);
  assign InRange = B != 0 & sdiv_in_range(A, B);
  // separate assignments, because a comparison with an unsigned value would make the division unsigned
  assign Quot    = $signed(A) / $signed(B);
  assign Rem     = $signed(A) % $signed(B);
  assign AbsQuot = AbsA / AbsB;
  assign AbsRem  = AbsA % AbsB;
  udiv_width width(.A(AbsA[31:0]), .B(AbsB[31:0]));
  always_comb begin
    if (B != 0)  step1_quot: assert (Quot == ((A[127] ^ B[127]) ? -AbsQuot : AbsQuot));
    if (B != 0)  step2_rem:  assert (Rem == (A[127] ? -AbsRem : AbsRem));
    if (InRange) step3_quot: assert (AbsQuot == {96'b0, width.Q});
    if (InRange) step3_rem:  assert (AbsRem == {96'b0, width.R});
    if (InRange) step4_thm:  assert (Quot == sdiv_quot(A, B) & Rem == sdiv_rem(A, B));
    cov_sdiv: cover (InRange & A[127] & ~B[127] & sdiv_quot(A, B) == -128'd3 & sdiv_rem(A, B) == -128'd1);
  end
endmodule
