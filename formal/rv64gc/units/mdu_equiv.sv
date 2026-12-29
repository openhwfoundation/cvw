///////////////////////////////////////////
// mdu_equiv.sv
//
// Purpose: Prove that src/mdu/mdu.sv selects the result of a multiplication from the product, for the instruction that is in the Memory stage
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

`include "config.vh"
import cvw::*;
`include "parameter-defs.vh"

// mul.sv is replaced by one with an arbitrary product that has the timing proved in mul_equiv.sv; the product does not matter here.
module mul #(parameter XLEN) (
  input  logic              clk, reset, StallM, FlushM,
  input  logic [XLEN-1:0]   ForwardedSrcAE, ForwardedSrcBE,
  input  logic [2:0]        Funct3E,
  output logic [XLEN*2-1:0] ProdM
);
  logic [XLEN*2-1:0] Any;               // no driver: arbitrary
  assign ProdM = Any;
endmodule

module mdu_equiv (
  input logic              clk, reset, StallM, StallW, FlushE, FlushM, FlushW,
  input logic [P.XLEN-1:0] ForwardedSrcAE, ForwardedSrcBE,
  input logic [2:0]        Funct3E, Funct3M,
  input logic              IntDivE, W64E, MDUActiveE
);
  logic [63:0] MDUResultW, Result;
  logic        DivBusyE;
  mdu #(P) dut(.*);

  logic        ValidM = 1'b0, ValidW = 1'b0, W, Mul;
  logic [2:0]  F;
  logic [63:0] ResultW;
  always_ff @(posedge clk) begin
    if (reset)        ValidM <= 1'b0;
    else if (~StallM) ValidM <= ~FlushM;
    if (~StallM)      {F, W} <= {Funct3E, W64E};
    if (reset)        ValidW <= 1'b0;
    else if (~StallW) ValidW <= ValidM & ~FlushW;
    if (~StallW)      ResultW <= Result;
  end
  assign Mul = ~F[2] & (~W | F == 3'b000);         // mulw is the only multiplication with W; int_equiv.sv proves that the others are illegal
  mul_result result(.F, .W, .ProdM(dut.ProdM), .Result);

  // ../coreall proves this one: the Memory stage registers of the IEU and of the MDU move together
  always_comb if (ValidM) funct3: assume (Funct3M == F);
  always_comb begin
    if (ValidM)         step1_w:      assert (dut.W64M == W);
    if (ValidM & Mul)   step2_result: assert (dut.MDUResultM == Result);
    busy: assert (~DivBusyE);           // the divider is in the FPU
    cov_w: cover (ValidW & MDUResultW == 64'hffffffff80000000);
  end
  // the Writeback register, for multiplications
  logic MulW = 1'b0;
  always_ff @(posedge clk) if (~StallW) MulW <= Mul;
  always_comb if (ValidW & MulW) step3_wb: assert (MDUResultW == ResultW);
endmodule
