///////////////////////////////////////////
// mdu_sail.sv
//
// Purpose: Prove that mdu_result.sv agrees with the SystemVerilog that Sail generates for MUL or for DIV and REM
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// Combinational: every instruction word and every value of the registers.  CLASS is a class of extract.py.

module mdu_sail #(parameter logic [23:0] CLASS = "mul") (
  input logic [31:0] Instr
);
  logic        Ok, MisaM, InClass;
  logic [31:0] XIn[32], XOut[32], A, B, Result;
  sail_single sail(.Instr, .Ok, .MisaM, .XIn, .XOut);
  assign A = XIn[Instr[19:15]];
  assign B = XIn[Instr[24:20]];
  mdu_result #(32) result(.F(Instr[14:12]), .A, .B, .Result);
  low_half #(32) low(.A, .B);
  quot_bound #(32) bound(.A(result.quotient.AbsA), .B(result.quotient.AbsB));
  assign InClass = Instr[31:25] == 7'b0000001 & Instr[6:0] == 7'b0110011 & Instr[14] == (CLASS == "div");

  always_comb misa_m: assume (MisaM);          // hardwired to 1 in the RTL
  always_comb begin
    eq_ok: assert (Ok == InClass);
    cov_ok: cover (Ok & Instr[14:12] == {CLASS == "div", 2'b10} & A == 32'hfffffff9 & B == 3);
  end
  for (genvar i = 1; i < 32; i++) begin : regs
    always_comb if (InClass) eq_reg: assert (XOut[i] == (Instr[11:7] == i ? Result : XIn[i]));
  end
endmodule
