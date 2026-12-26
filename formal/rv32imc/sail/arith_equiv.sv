///////////////////////////////////////////
// arith_equiv.sv
//
// Purpose: Prove that rv32imc_spec agrees with Sail on the integer instructions and FENCE, with all of x1-x31
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// Combinational: every instruction word, PC and register value.  rv32e_spec.sv is linked to Sail only for x1-x15.  For M this
// checks only that nothing else changes.  For a compressed word, Sail gets the 32-bit instruction that decompress.sv makes from it;
// ../units proves that instruction to do the same as Sail's own compressed one.

`include "config.vh"
import cvw::*;
`include "parameter-defs.vh"

module arith_equiv (
  input logic [31:0] Raw, Rs1Val, Rs2Val
);
  logic [31:0] Instr, PC, NextPC, RdVal, MemAdr, StoreWord, FetchFaultAdr;
  logic        Compressed, FetchFault, Illegal, Sys, Csr, Misaligned, AccessFault, Taken, RdWrite, UsesRs1, UsesRs2, Load, Store, MulDiv, TIM;
  logic [4:0]  Rd;
  logic [2:0]  MulDivOp;
  logic [1:0]  MemSize;
  logic [3:0]  StoreStrb;
  logic [31:0] XIn[32], XOut[32];
  logic        Ok, Class;

  `include "sail_state.svh"
  sail_toplevel sail_globals(.arg0(Instr), .arg1(Compressed), .sail_return(Ok), .*);
  assign PC = in_PC;
  assign XIn[0]  = '0;
  assign XOut[0] = '0;
  assign {XIn[1], XOut[1]} = {in_x1, out_x1};
  assign {XIn[2], XOut[2]} = {in_x2, out_x2};
  assign {XIn[3], XOut[3]} = {in_x3, out_x3};
  assign {XIn[4], XOut[4]} = {in_x4, out_x4};
  assign {XIn[5], XOut[5]} = {in_x5, out_x5};
  assign {XIn[6], XOut[6]} = {in_x6, out_x6};
  assign {XIn[7], XOut[7]} = {in_x7, out_x7};
  assign {XIn[8], XOut[8]} = {in_x8, out_x8};
  assign {XIn[9], XOut[9]} = {in_x9, out_x9};
  assign {XIn[10], XOut[10]} = {in_x10, out_x10};
  assign {XIn[11], XOut[11]} = {in_x11, out_x11};
  assign {XIn[12], XOut[12]} = {in_x12, out_x12};
  assign {XIn[13], XOut[13]} = {in_x13, out_x13};
  assign {XIn[14], XOut[14]} = {in_x14, out_x14};
  assign {XIn[15], XOut[15]} = {in_x15, out_x15};
  assign {XIn[16], XOut[16]} = {in_x16, out_x16};
  assign {XIn[17], XOut[17]} = {in_x17, out_x17};
  assign {XIn[18], XOut[18]} = {in_x18, out_x18};
  assign {XIn[19], XOut[19]} = {in_x19, out_x19};
  assign {XIn[20], XOut[20]} = {in_x20, out_x20};
  assign {XIn[21], XOut[21]} = {in_x21, out_x21};
  assign {XIn[22], XOut[22]} = {in_x22, out_x22};
  assign {XIn[23], XOut[23]} = {in_x23, out_x23};
  assign {XIn[24], XOut[24]} = {in_x24, out_x24};
  assign {XIn[25], XOut[25]} = {in_x25, out_x25};
  assign {XIn[26], XOut[26]} = {in_x26, out_x26};
  assign {XIn[27], XOut[27]} = {in_x27, out_x27};
  assign {XIn[28], XOut[28]} = {in_x28, out_x28};
  assign {XIn[29], XOut[29]} = {in_x29, out_x29};
  assign {XIn[30], XOut[30]} = {in_x30, out_x30};
  assign {XIn[31], XOut[31]} = {in_x31, out_x31};
  rv32imc_spec #(P) spec(.Rs1Val(XIn[Instr[19:15]]), .Rs2Val(XIn[Instr[24:20]]), .LoadWord('0), .Product('0), .Quotient('0), .Remainder('0), .*);
  assign Class = Instr[6:0] inside {7'b0110011, 7'b0010011, 7'b0001111};       // OP with M, OP-IMM, FENCE

  // PC[0] is always 0.  misa has its reset value, and step_equiv.sv proves that no instruction changes either.
  always_comb pc_even: assume (~PC[0]);
  always_comb misa:    assume (in_misa.bits == 32'h40101104);

  always_comb if (~FetchFault) begin
    if (~Illegal) retire: assert (Ok == Class);
    if (Class & ~Illegal) begin
      next_pc: assert (out_nextPC == NextPC & ~sail_have_exception);
      same:    assert (sail_same);                              // no CSR or other state changes
      no_trap: assert (~Load & ~Store & ~Sys & ~Csr & ~Taken);
      fence:   assert (Instr[6:0] != 7'b0001111 | ~RdWrite);
    end
    cov_sub:   cover (Ok & Rd == 5'd31 & Instr[24:15] == {5'd30, 5'd29} & Instr[31:25] == 7'b0100000 & RdVal == 32'd5);
    cov_sra:   cover (Ok & ~Illegal & Compressed & Instr[14:12] == 3'b101 & RdVal == 32'hfffffff0);
    cov_fence: cover (Ok & Instr[6:0] == 7'b0001111 & Rd != 0);
    cov_div:   cover (Ok & MulDiv & MulDivOp == 3'b100);
  end
  // ../units proves what the M instructions write
  for (genvar i = 1; i < 32; i++) begin : regs
    always_comb if (~FetchFault & Class & ~Illegal & ~MulDiv & ~(RdWrite & Rd == i)) keep: assert (XOut[i] == XIn[i]);
  end
  always_comb if (~FetchFault & Class & ~Illegal & ~MulDiv & RdWrite) value: assert (XOut[Rd] == RdVal);

endmodule
