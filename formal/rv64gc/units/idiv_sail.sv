///////////////////////////////////////////
// idiv_sail.sv
//
// Purpose: Prove that DIV, DIVU, REM, REMU and their W forms of the Sail model write the result that idiv_result.sv describes
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////


module idiv_sail #(parameter logic [31:0] CLASS = "div") (       // div, rem or divw of sail/extract.py; divw is also remw
  input logic [31:0] Instr
);
  logic        Ok, Same, MisaM, InClass, W;
  logic [63:0] PC, XIn[32], XOut[32], A, B, Result;
  logic [2:0]  F;
  sail_single sail(.Instr, .Ok, .Same, .MisaM, .PC, .XIn, .XOut);
  assign A = XIn[Instr[19:15]];
  assign B = XIn[Instr[24:20]];
  assign F = Instr[14:12];
  assign W = Instr[3];
  idiv_result result(.F(F[1:0]), .W, .A, .B, .Result);
  quot_bound #(64) bound(.A(result.quotient.AbsA), .B(result.quotient.AbsB));    // a quotient is not larger than the dividend

  // the words of this class, written independently of Sail
  assign InClass = Instr[31:25] == 7'b0000001 & F[2] & (CLASS == "divw" ? Instr[6:0] == 7'b0111011 : Instr[6:0] == 7'b0110011 & F[1] == (CLASS == "rem"));
  always_comb misa_m: assume (MisaM);          // hardwired to 1 in the RTL
  always_comb begin
    eq_ok: assert (Ok == InClass);
    if (InClass) eq_same: assert (Same);
    cov_signed: cover (Ok & Same & ~F[0] & A == 64'hfffffffffffffff9 & B == 3);
    cov_zero:   cover (Ok & Same & B == 0);
    cov_over:   cover (Ok & Same & ~F[0] & B == '1 & A == (W ? 64'h80000000 : 64'h8000000000000000));
  end
  for (genvar i = 1; i < 32; i++) begin : regs
    always_comb if (InClass) eq_reg: assert (XOut[i] == (Instr[11:7] == i ? Result : XIn[i]));
  end
endmodule
