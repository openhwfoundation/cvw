///////////////////////////////////////////
// prefetch_equiv.sv
//
// Purpose: Prove that a prefetch changes nothing in Sail, whatever the address, the PMP and the memory map say, and nor in rv64gc_spec
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// Combinational: one prefetch in any mode with translation off.

`include "config.vh"
import cvw::*;
import rv64gc_pkg::*;
`include "parameter-defs.vh"

module prefetch_equiv (
  input logic [31:0] Instr,
  input logic [4:0]  Reg                         // any register
);
  logic [63:0] PC, NextPC;
  logic        Ok, Class, FetchFault, Illegal, Fence, FenceI, Sys, Csr, Cmo, Fp, Taken, RdWrite, Load, Store;
  unit_t       Unit;
  `include "sail_state.svh"
  `include "model_same.svh"
  `include "xregs.svh"
  sail_toplevel sail_globals(.arg0(Instr), .sail_return(Ok), .*);
  assign PC = in_PC;
  `include "spec_fp.svh"
  rv64gc_spec #(P, 0) spec(`FP_ANY .Raw(Instr), .PC, .Rs1Val(XIn[Instr[19:15]]), .Rs2Val('0), .LoadLo('0), .LoadHi('0),
    .UnitVal('0), .Resv(1'b0), .ResvAdr('0), .Priv(2'b11), .DataPriv(2'b11), .SatpMode('0), .FetchT1('0), .FetchT2('0), .DataT1('0), .DataT2('0), .FetchPage(), .FetchPA1(), .FetchPA2(),
    .DataPage(), .MemPA1(), .MemPA2(), .PmpCfg('0), .PmpAddr('0), .Instr(), .Compressed(), .FetchFault, .FetchFaultAdr(),
    .Illegal, .Fence, .FenceI, .Sys, .Csr, .Cmo, .Fp, .NextPC, .Taken, .RdWrite, .Rd(), .RdVal(), .UsesRs1(), .UsesRs2(), .Unit, .UnitOp(), .UnitW(), .Load, .Store,
    .Lr(), .Sc(), .Rmw(), .ScFail(), .Zero(), .Inval(), .DataFault(), .FirstOK(), .SecondOK(), .DataFaultAdr(), .Cached(), .MemAdr(), .MemSize(),
    .StoreMask(), .StoreData());
  // ORI x0 with a multiple of 32 and the low bits of PREFETCH.I, .R and .W
  assign Class = Instr[14:0] == 15'h6013 & Instr[24:20] inside {5'd0, 5'd1, 5'd3};
  // It selects the case: the export of this part knows only these instructions, and decode_equiv.sv proves which words they are
  always_comb opcode: assume (Class);
  always_comb begin
    // step_equiv.sv proves that every step keeps these; translation is off as long as the specification's run goes on
    mode:   assume (in_cur_privilege inside {Machine, Supervisor, User});
    csrs:   assume (in_misa.bits == {2'b10, 36'b0, P.MISA[25:0]} & in_mstatus.bits[39:32] == 8'h0A & in_mstatus.bits[12:11] != 2'b10 & in_satp[63:60] inside {4'd0, 4'd8, 4'd9, 4'd10});
    absent: assume (in_menvcfg.bits[60:8] == '0 & in_senvcfg.bits[63:8] == '0 & in_mseccfg.bits == '0);     // among them the modes of pointer masking
    if (Class) begin
      no_exception: assert (~sail_have_exception);
      retire:  assert (Ok);
      same:    assert (model_same);                                // the export has no nextPC, so it cannot change it either
      if (~FetchFault) spec_same: assert (~Illegal & ~RdWrite & ~Taken & NextPC == PC + 64'd4 & {Load, Store, Fence, FenceI, Sys, Csr, Cmo, Fp} == '0 & Unit == U_NONE);
    end
    cov_fault: cover (Class & Ok & ~FetchFault & in_w_any & Instr[24:20] == 5'd3 & XIn[Instr[19:15]] == 64'h80000000);
    cov_ok:    cover (Class & Ok & ~FetchFault & ~in_w_any & Instr[24:20] == 5'd1);
  end
  always_comb if (Class & Reg != 5'd0) keep_reg: assert (XOut[Reg] == XIn[Reg]);
endmodule
