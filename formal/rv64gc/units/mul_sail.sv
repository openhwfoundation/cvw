///////////////////////////////////////////
// mul_sail.sv
//
// Purpose: Prove that MUL, MULH, MULHSU, MULHU and MULW of the Sail model write the result that mul_result.sv describes
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

module mul_sail (
  input logic [31:0] Instr
);
  logic        Ok, Same, MisaM, InClass, W;
  logic [63:0] PC, XIn[32], XOut[32], A, B, Result;
  logic [127:0] Product, SignedProduct;
  logic [2:0]  F;
  sail_single sail(.Instr, .Ok, .Same, .MisaM, .PC, .XIn, .XOut);
  assign A = XIn[Instr[19:15]];
  assign B = XIn[Instr[24:20]];
  assign F = Instr[14:12];
  assign W = Instr[3];
  mul_product #(64) product(.A, .B, .F, .Product);
  mul_result result(.F, .W, .ProdM(Product), .Result);

  // Lemmas about products, for the solver runs in which a product is an unknown function
  logic [127:0] WordProduct;
  assign SignedProduct = {{64{A[63]}}, A} * {{64{B[63]}}, B};
  assign WordProduct   = {{96{A[31]}}, A[31:0]} * {{96{B[31]}}, B[31:0]};
  always_comb begin
    if (F == 3'b000) low_same: assert (SignedProduct[63:0] == Product[63:0]);
    if (F == 3'b000) low_word: assert (WordProduct[31:0] == Product[31:0]);
  end

  // the words of this class, written independently of Sail
  assign InClass = Instr[31:25] == 7'b0000001 & (Instr[6:0] == 7'b0110011 & ~F[2] | Instr[6:0] == 7'b0111011 & F == 3'b000);
  always_comb misa_m: assume (MisaM);          // hardwired to 1 in the RTL
  always_comb begin
    eq_ok: assert (Ok == InClass);
    if (InClass) eq_same: assert (Same);
    cov_mulhsu: cover (Ok & Same & F == 3'b010 & A == 64'hfffffffffffffff9 & B == 3);
    cov_mulhu:  cover (Ok & F == 3'b011 & A == '1 & B == '1 & XOut[5] == 64'hfffffffffffffffe & XIn[5] == 0);
    cov_mulw:   cover (Ok & W & A == 64'h1_0001_0000 & B == 64'h7_0000_8000 & XOut[5] == 64'hffffffff80000000 & XIn[5] == 0);
  end
  for (genvar i = 1; i < 32; i++) begin : regs
    always_comb if (InClass) eq_reg: assert (XOut[i] == (Instr[11:7] == i ? Result : XIn[i]));
  end
endmodule
