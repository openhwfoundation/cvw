///////////////////////////////////////////
// idiv_fpu.sv
//
// Purpose: Prove that the FPU, the instruction decoder and the hazard unit use the divider as idiv_equiv.sv assumes, and pass its result on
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

// The decoder, the FPU and the hazard unit are the RTL, connected as in wallypipelinedcore.sv.  Everything else is arbitrary.

module idiv_fpu (
  input logic              clk, reset,
  input logic [31:0]       InstrD,
  input logic [1:0]        STATUS_FS,
  input logic [2:0]        FRM_REGW,
  input logic [3:0]        ENVCFG_CBE,
  input logic              IllegalIEUFPUInstrD, StructuralStallD, DivBusyE,
  input logic              BPWrongE, CSRWriteFenceM, RetM, TrapM, BPRedirectD, LSUStallM, IFUStallF, ExternalStall, WaitM,
  input logic [P.XLEN-1:0] ForwardedSrcAE, ForwardedSrcBE,
  input logic [P.FLEN-1:0] ReadDataW
);
  logic              StallF, StallD, StallE, StallM, StallW, FlushD, FlushE, FlushM, FlushW;
  logic              FPUStallD, FDivBusyE, FWriteIntE, FCvtIntE, IntDivE, W64E;
  logic [2:0]        Funct3E, Funct3M;
  logic [4:0]        RdE, RdM, RdW;
  logic [P.XLEN-1:0] FIntDivResultW;

  controller #(P) c(.clk, .reset, .StallD, .FlushD, .InstrD, .STATUS_FS, .ENVCFG_CBE, .IllegalIEUFPUInstrD,
    .StallE, .FlushE, .FlagsE('0), .FWriteIntE, .FCvtIntE, .StallM, .FlushM, .StallW, .FlushW,
    .ImmSrcD(), .IllegalBaseInstrD(), .JumpD(), .BranchD(), .StructuralStallD(), .LoadStallD(), .StoreStallD(), .Rs1D(), .Rs2D(), .Rs2E(),
    .PCSrcE(), .ALUSrcAE(), .ALUSrcBE(), .ALUResultSrcE(), .ALUSelectE(), .Funct3E, .Funct7E(), .IntDivE, .W64E, .UW64E(), .SubArithE(),
    .JumpE(), .BranchE(), .BranchSignedE(), .BSelectE(), .ZBBSelectE(), .BALUControlE(), .BMUActiveE(), .CZeroE(), .MDUActiveE(), .CMOpM(),
    .IFUPrefetchE(), .LSUPrefetchM(), .ForwardAE(), .ForwardBE(), .MemRWE(), .MemRWM(), .CSRReadM(), .CSRWriteM(), .PrivilegedM(), .AtomicM(),
    .Funct3M, .InvalidateICacheM(), .FlushDCacheM(), .InstrValidD(), .InstrValidE(), .InstrValidM(), .FWriteIntM(), .RegWriteW(), .IntDivW(),
    .ResultSrcW(), .CSRWriteFenceM(), .RdE, .RdM, .RdW);
  hazard hzu(.*);
  fpu #(P) dut(.*, .FRegWriteM(), .FpLoadStoreM(), .FWriteDataM(), .FIntResM(), .IllegalFPUInstrD(), .SetFflagsM(), .FCvtIntResW(), .FCvtIntW());

  localparam logic [1:0] BUSY = 2'd1;
  logic              Started = 1'b0, Int = 1'b0;      // Int: the latest division was an integer division
  logic [1:0]        state;
  logic [P.XLEN-1:0] ResultW;
  assign state = dut.fdivsqrt.fdivsqrtfsm.state;
  always_ff @(posedge clk) begin
    Started <= 1'b1;
    if (dut.IFDivStartE) Int <= IntDivE;
    if (reset)           ResultW <= '0;
    else if (~StallW)    ResultW <= FlushW ? '0 : dut.FIntDivResultM;
  end
  always_comb if (~Started) start_in_reset: assume (reset);           // the run starts in reset

  always_comb begin
    hz_stall: assert ((~FDivBusyE | FlushE & ~StallM | StallE) & (~StallM | StallE));     // a busy divide stays in E unless it is abandoned
    if (Started & ~reset) begin
      use_op:     assert (~IntDivE | dut.OpCtrlE == 0);
      use_stay:   assert (~(Int & state == BUSY) | IntDivE);
      use_result: assert (FIntDivResultW == ResultW);
      // what idiv_equiv.sv assumes, and the connections
      top_sqrt:   assert (~(IntDivE & dut.IFDivStartE | Int & state == BUSY) | ~dut.fdivsqrt.SqrtE);
      top_wires:  assert (dut.fdivsqrt.IDivStartE == IntDivE & dut.fdivsqrt.IntDivE == IntDivE & dut.fdivsqrt.W64E == W64E & dut.fdivsqrt.Funct3E == Funct3E &
                          dut.fdivsqrt.Funct3M == Funct3M & dut.fdivsqrt.ForwardedSrcAE == ForwardedSrcAE & dut.fdivsqrt.ForwardedSrcBE == ForwardedSrcBE &
                          dut.fdivsqrt.StallM == StallM & dut.fdivsqrt.FlushE == FlushE & dut.fdivsqrt.reset == reset & dut.fdivsqrt.FDivBusyE == FDivBusyE);
      cov_busy:   cover (Int & state == BUSY & dut.fctrl.FDivStartD);          // an fdiv or fsqrt waits behind the divide
      cov_drop:   cover (Int & state == BUSY & FlushE & ~StallM);
      cov_held:   cover (Int & state == BUSY & StallM);
      cov_result: cover (Int & ResultW == 64'd3 & ~IntDivE);
    end
  end
endmodule
