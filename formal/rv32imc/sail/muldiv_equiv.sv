///////////////////////////////////////////
// muldiv_equiv.sv
//
// Purpose: Prove that rv32imc_spec picks the result of the multiplier or divider that M instructions need
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// Combinational: every instruction word, PC and register value.  The specification picks the same half of the product, quotient or
// remainder as mdu_result, which ../units proves equal to Sail.  decode_equiv.sv compares the M decode with Sail.

`include "config.vh"
import cvw::*;
`include "parameter-defs.vh"

module muldiv_equiv (
  input logic [31:0] Raw, PC, Rs1Val, Rs2Val
);
  logic [31:0] InstrM, RdValM, Result;
  logic        MulDivM, RdWriteM, FetchFaultM;
  logic [4:0]  RdM;
  logic [2:0]  OpM;
  mdu_result #(32) result(.F(OpM), .A(Rs1Val), .B(Rs2Val), .Result);
  rv32imc_spec #(P) specm(.Raw, .PC, .Rs1Val, .Rs2Val, .LoadWord('0), .Product(result.Product), .Quotient(result.Quot), .Remainder(result.Rem),
    .Instr(InstrM), .RdVal(RdValM), .MulDiv(MulDivM), .RdWrite(RdWriteM), .Rd(RdM), .MulDivOp(OpM), .FetchFault(FetchFaultM));
  always_comb if (MulDivM) begin
    md_value: assert (RdValM == Result & OpM == InstrM[14:12]);
    md_rd:    assert (RdM == InstrM[11:7] & RdWriteM == (InstrM[11:7] != 0));
    cov_mulh: cover (OpM == 3'b001 & RdM != 0);
  end
endmodule
