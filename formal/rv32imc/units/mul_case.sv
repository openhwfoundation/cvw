///////////////////////////////////////////
// mul_case.sv
//
// Purpose: Prove that the partial products of src/mdu/mul.sv add up to the product, for one value of the signs and function
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// Combinational.  CASE holds {A[31], B[31], Funct3[1:0]}; mul.sh proves all 16 values, for every value of the other bits.
// Each operand is a low part plus a constant.  The steps are proved in order, each using the ones before it.

module mul_case #(parameter XLEN = 32, parameter logic [3:0] CASE = 4'b0000) (
  input logic [XLEN-2:0] ALow, BLow
);
  localparam N = XLEN, W = 2*XLEN;
  localparam logic [2:0] F    = {1'b0, CASE[1:0]};
  localparam logic       NegA = CASE[3] & (F == 3'b001 | F == 3'b010);
  localparam logic       NegB = CASE[2] & F == 3'b001;
  // value of the top bit of each operand
  localparam logic [W-1:0] TopA = ~CASE[3] ? '0 : NegA ? -(W'(1) << (N-1)) : W'(1) << (N-1);
  localparam logic [W-1:0] TopB = ~CASE[2] ? '0 : NegB ? -(W'(1) << (N-1)) : W'(1) << (N-1);

  logic [N-1:0] A, B;
  logic [W-1:0] X, Y, Sum, Product, Split, Expanded;
  assign A = {CASE[3], ALow};
  assign B = {CASE[2], BLow};
  assign X = W'(ALow);
  assign Y = W'(BLow);

  mul #(N) dut(.clk(1'b0), .reset(1'b0), .StallM(1'b0), .FlushM(1'b0), .ForwardedSrcAE(A), .ForwardedSrcBE(B), .Funct3E(F), .ProdM());
  assign Sum = dut.PP1E + dut.PP2E + dut.PP3E + dut.PP4E;
  mul_product #(N) product(.A, .B, .F, .Product);

  assign Split    = (X + TopA) * (Y + TopB);
  assign Expanded = X*Y + TopB*X + TopA*Y + TopA*TopB;
  mul_ring #(W) ring(.X, .Y, .C(TopA), .D(TopB));    // Split == Expanded
  always_comb begin
    step1_split:  assert (Product == Split);
    step2_sum:    assert (Sum == Expanded);
    step3_thm:    assert (Sum == Product);
    cov_case:     cover (ALow == 3 & BLow == 5);
  end
endmodule
