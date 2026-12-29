///////////////////////////////////////////
// jump_equiv.sv
//
// Purpose: Prove that rv64gc_spec agrees with Sail on jumps, branches, fences, FENCE.I, PAUSE and NTL hints
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// Combinational: every word, PC and register value.  For a compressed word, Sail gets the 32-bit instruction that decompress.sv makes
// from it; ../units/decompress.sh proves that instruction to do the same as Sail's own compressed one.

`include "config.vh"
import cvw::*;
import rv64gc_pkg::*;
`include "parameter-defs.vh"

module jump_equiv (
  input logic [31:0] Raw,
  input logic [4:0]  Reg                         // any register
);
  logic [31:0] Instr;
  logic        Compressed, FetchFault, Illegal, Fence, FenceI, Sys, Csr, Cmo, Fp, Taken, RdWrite, Load, Store, UsesRs1, UsesRs2;
  logic [63:0] PC, NextPC, RdVal;
  logic [4:0]  Rd;
  unit_t       Unit;
  logic        Ok, Jump, Hint, Class;

  `include "sail_state.svh"
  `include "xregs.svh"
  sail_toplevel sail_globals(.arg0(Instr), .arg1(Compressed), .sail_return(Ok), .*);
  assign PC = in_PC;
  // Registers that the instruction does not name are 0, so the proof also shows that the Uses signals are right
  `include "spec_fp.svh"
  rv64gc_spec #(P, 0) spec(`FP_ANY .Raw, .PC, .Rs1Val(UsesRs1 ? XIn[Instr[19:15]] : 64'b0), .Rs2Val(UsesRs2 ? XIn[Instr[24:20]] : 64'b0), .LoadLo('0), .LoadHi('0),
    .UnitVal('0), .Resv(1'b0), .ResvAdr('0), .Priv(2'b11), .DataPriv(2'b11), .SatpMode('0), .FetchT1('0), .FetchT2('0), .DataT1('0), .DataT2('0), .FetchPage(), .FetchPA1(), .FetchPA2(),
    .DataPage(), .MemPA1(), .MemPA2(), .PmpCfg('0), .PmpAddr('0), .Instr, .Compressed, .FetchFault, .FetchFaultAdr(),
    .Illegal, .Fence, .FenceI, .Sys, .Csr, .Cmo, .Fp, .NextPC, .Taken, .RdWrite, .Rd, .RdVal, .UsesRs1, .UsesRs2, .Unit, .UnitOp(), .UnitW(), .Load, .Store,
    .Lr(), .Sc(), .Rmw(), .ScFail(), .Zero(), .Inval(), .DataFault(), .FirstOK(), .SecondOK(), .DataFaultAdr(), .Cached(), .MemAdr(), .MemSize(),
    .StoreMask(), .StoreData());
  assign Jump  = Instr[6:0] inside {7'b1101111, 7'b1100111, 7'b1100011, 7'b0001111} & ~(Instr[6:0] == 7'b0001111 & Instr[14:13] != 2'b00);
  assign Hint  = Instr[31:25] == 0 & Instr[24:20] inside {5'd2, 5'd3, 5'd4, 5'd5} & Instr[19:0] == 20'h00033;     // ADD x0, x0, x2 to x5
  assign Class = Jump | Hint;

  // PC[0] is always 0 and misa has its reset value.  step_equiv.sv proves that no instruction changes either.
  always_comb pc_even: assume (~PC[0]);
  always_comb misa:    assume (in_misa.bits == {2'b10, 36'b0, P.MISA[25:0]});

  always_comb begin
    if (~FetchFault & ~Illegal) retire: assert (Ok == Class);
    if (~FetchFault & ~Illegal & Class) begin
      no_exception: assert (~sail_have_exception);
      next_pc: assert (out_nextPC == NextPC);
      same:    assert (sail_same);                              // no CSR or other state changes
      no_trap: assert ({Load, Store, Sys, Csr, Cmo, Fp} == '0 & Unit == U_NONE);
    end
    cov_target2: cover (Ok & Taken & NextPC[1] & ~PC[1] & Compressed & ~Illegal & ~FetchFault);
    cov_jalr:    cover (Ok & Taken & NextPC[1] & Instr[6:0] == 7'b1100111 & ~Compressed & XOut[1] != XIn[1] & ~FetchFault);
    cov_top:     cover (Ok & Taken & NextPC[63:62] == 2'b10 & Instr[6:0] == 7'b1100111 & ~FetchFault);
    cov_branch:  cover (Ok & Taken & Instr[14:12] == 3'b110 & NextPC < PC & ~FetchFault);
    cov_ntl:     cover (Ok & Hint & ~FetchFault);          // C.NTL is decompressed to a NOP, so arith_equiv.sv has it
    cov_fencei:  cover (Ok & FenceI & ~FetchFault);
  end
  always_comb if (~FetchFault & Class & ~Illegal & Reg != 5'd0) eq_reg: assert (XOut[Reg] == ((RdWrite & Rd == Reg) ? RdVal : XIn[Reg]));
endmodule
