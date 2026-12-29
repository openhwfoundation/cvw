///////////////////////////////////////////
// single_equiv.sv
//
// Purpose: One instruction alone in the FPU, from reset, does what the official Sail clause says: moves, fli, fcvtmod.w.d, loads and stores
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// Cycle 0 is reset, and then the instruction is in Decode, Execute, Memory and Writeback in cycles 1 to 4.
// sail_state is written by sail/wrap.py around the SystemVerilog that Sail generates for one instruction.

`include "config.vh"
import cvw::*;
`include "parameter-defs.vh"

module single_equiv (
  input logic               clk,
  // arbitrary in every cycle
  input logic [31:0]        InstrD,
  input logic [2:0]         FRM_REGW, Funct3E,
  input logic [1:0]         STATUS_FS,
  input logic               W64E,
  input logic [P.XLEN-1:0]  ForwardedSrcAE, ForwardedSrcBE,
  input logic [4:0]         RdE, RdM, RdW,
  input logic [63:0]        MemWord,               // the aligned doubleword at the address of a load
  input logic [3:0]         PAdrM
);
  logic              reset, StallE, StallM, StallW, FlushE, FlushM, FlushW, FPUStallD, FDivBusyE, FWriteIntE, FCvtIntE, IntDivE;
  logic              FRegWriteM, FpLoadStoreM, IllegalFPUInstrD, FCvtIntW;
  logic [P.FLEN-1:0] FWriteDataM, ReadDataW, ReadDataM;
  logic [P.XLEN-1:0] FIntResM, FCvtIntResW, FIntDivResultW;
  logic [4:0]        SetFflagsM;
  logic [2:0]        Cycle = 3'd0, Funct3M;

  always_ff @(posedge clk) if (Cycle != 3'd5) Cycle <= Cycle + 3'd1;
  assign reset = Cycle == 0;
  assign {StallE, StallM, StallW, FlushE, FlushM, FlushW, IntDivE} = '0;
  fpu #(P) dut(.*);

  logic [31:0] InstrE, InstrM;
  logic        IllegalE, IllegalM, BusyM;
  always_ff @(posedge clk) {InstrE, InstrM, IllegalE, IllegalM, BusyM} <= {InstrD, InstrE, IllegalFPUInstrD, IllegalE, FDivBusyE};
  logic [2:0]  FrmE, FrmM;                         // the frm that the instruction read in Decode
  always_ff @(posedge clk) {FrmE, FrmM} <= {FRM_REGW, FrmE};
  assign Funct3M = InstrM[14:12];
  // the bytes that a load reads, and how lsu.sv delivers them.  Misaligned accesses reach subwordread shifted down by align.sv, as address 0.
  subwordread #(P) subwordread(.ReadDataWordMuxM(MemWord), .PAdrM, .Funct3M, .FpLoadStoreM, .BigEndianM(1'b0), .ReadDataM);
  always_ff @(posedge clk) ReadDataW <= ReadDataM;

  // Sail runs in Memory, on the operands of the instruction in Execute
  logic              Ok, FdWe, XdWe, StWe, OkW, FdWeW, XdWeW;
  logic [63:0]       FdVal, XdVal, StVal, FdValW, XdValW, XM, YM, AM, Mem, FIntResW;
  logic [4:0]        Flags;
  always_ff @(posedge clk) {XM, YM, AM} <= {dut.XE, dut.PreYE, ForwardedSrcAE};
  assign Mem = MemWord >> {PAdrM[2:0], 3'b0};
  sail_state sail(.Active(Cycle == 3), .Instr(InstrM), .Frm(FrmM), .A(XM), .B(YM), .X(AM), .Mem, .Ok, .FdWe, .XdWe, .StWe, .FdVal, .XdVal, .StVal, .Flags);
  always_ff @(posedge clk) {OkW, FdWeW, XdWeW, FdValW, XdValW, FIntResW} <= {Ok, FdWe, XdWe, FdVal, XdVal, FIntResM};

  logic [63:0] Mask;                              // the bytes that a store writes
  assign Mask = InstrM[13:12] == 2'b01 ? 64'hffff : InstrM[13:12] == 2'b10 ? 64'hffffffff : '1;

  // With FS = 0 every floating-point instruction is illegal; the Sail clauses leave that check to their caller
  always_comb if (Cycle == 1) assume_fs: assume (STATUS_FS != 2'b00);
  // the LSU takes the bytes of a naturally aligned access from the doubleword, and align.sv makes other accesses aligned
  logic Aligned;
  assign Aligned = (InstrM[13:12] == 2'b01 & ~PAdrM[0]) | (InstrM[13:12] == 2'b10 & PAdrM[1:0] == 0) | (InstrM[13:12] == 2'b11 & PAdrM[2:0] == 0);

  always_comb begin
    if (Cycle == 1) thm_nostall: assert (~FPUStallD);
    if (Cycle == 3 & Ok) begin
      thm_nodiv: assert (~BusyM);
      thm_legal: assert (~IllegalM);
      thm_flags: assert (SetFflagsM == Flags);
      thm_we:    assert (FRegWriteM == FdWe & dut.FWriteIntM == XdWe);
      thm_mem:   assert (~(InstrM[6:0] inside {7'b0000111, 7'b0100111}) | FpLoadStoreM);
      if (StWe) thm_store: assert ((FWriteDataM & Mask) == (StVal & Mask));
    end
    if (Cycle == 4 & OkW) begin
      thm_weW: assert (dut.FRegWriteW == FdWeW);
      if (XdWeW) thm_x: assert ((FCvtIntW ? FCvtIntResW : FIntResW) == XdValW);
    end
  end
  logic AlignedW, LoadW;
  always_ff @(posedge clk) {AlignedW, LoadW} <= {Aligned, InstrM[6:0] == 7'b0000111};
  always_comb if (Cycle == 4 & OkW & FdWeW & (AlignedW | ~LoadW)) thm_f: assert (dut.FResultW == FdValW);

  always_comb begin
    cov_ok:   cover (Cycle == 4 & OkW);
    cov_val:  cover (Cycle == 4 & OkW & (FdWeW ? FdValW[9:0] != 0 | FdValW[60] : XdWeW ? XdValW[9:0] == 10'h155 : 1'b1));
`ifdef HASFLAGS
    cov_nv:   cover (Cycle == 3 & Ok & Flags == 5'b10000);
    cov_nx:   cover (Cycle == 3 & Ok & Flags == 5'b00001);
`endif
  end
endmodule
