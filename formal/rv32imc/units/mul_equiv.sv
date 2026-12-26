///////////////////////////////////////////
// mul_equiv.sv
//
// Purpose: Prove that ProdM in src/mdu/mul.sv is the sum of the partial products of the operands registered at the last unstalled cycle
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// The sum is taken from a second copy of the RTL whose inputs are the captured operands.
// mul_case.sv proves that this sum is the product.

module mul_equiv #(parameter XLEN = 32) (
  input logic            clk, reset, StallM, FlushM,
  input logic [XLEN-1:0] SrcAE, SrcBE,
  input logic [2:0]      Funct3E
);
  localparam N = XLEN, W = 2*XLEN;

  logic [W-1:0] ProdM, Sum;
  mul #(N) dut(.clk, .reset, .StallM, .FlushM, .ForwardedSrcAE(SrcAE), .ForwardedSrcBE(SrcBE), .Funct3E, .ProdM);

  logic         Valid = 1'b0;     // the Memory stage holds an instruction that was not flushed
  logic         Loaded = 1'b0;    // it entered the Memory stage in the last cycle
  logic [N-1:0] A, B;             // operands of the instruction in the Memory stage
  logic [2:0]   F;
  logic         Held = 1'b0;      // the last cycle had StallM high and reset low
  logic [W-1:0] ProdQ;
  always_ff @(posedge clk) begin
    Held   <= StallM & ~reset;
    ProdQ  <= ProdM;
    Loaded <= ~StallM & ~FlushM & ~reset;
    if (reset)        Valid <= 1'b0;
    else if (~StallM) Valid <= ~FlushM;
    if (~StallM)      {A, B, F} <= {SrcAE, SrcBE, Funct3E};
  end

  mul #(N) copy(.clk, .reset, .StallM, .FlushM, .ForwardedSrcAE(A), .ForwardedSrcBE(B), .Funct3E(F), .ProdM());
  assign Sum = copy.PP1E + copy.PP2E + copy.PP3E + copy.PP4E;

  // the two cases of the stall are separate steps, so that the solver never sees a multiplexer in front of a multiplier
  always_comb begin
    if (Valid & Loaded)  step1_load:  assert (dut.PP1M == copy.PP1E);
    if (Valid & ~Loaded) step2_stall: assert (dut.PP1M == copy.PP1E);
    if (Valid)           step3_terms: assert (dut.PP2M == copy.PP2E & dut.PP3M == copy.PP3E & dut.PP4M == copy.PP4E);
    if (Valid)           step4_thm:   assert (ProdM == Sum);
    if (Held)            step5_hold:  assert (ProdM == ProdQ);     // also after a flush, as in ../core/mul_model.sv
    cov_mulh:  cover (Valid & F == 3'b001 & A == '1 & B == '1 & ProdM == 1);
    cov_stall: cover (Valid & ~Loaded & F == 3'b010 & ProdM == 6);
  end
endmodule
