///////////////////////////////////////////
// fpu_env.sv
//
// Purpose: What surrounds the FPU in the pipeline: the RTL of the hazard unit and of the integer decoder and control pipeline
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// Connected as in wallypipelinedcore.sv.  Every input of this module is arbitrary in every cycle, so nothing is assumed about the pipeline.
// InstrD may change even while Decode is stalled, which only allows more than the pipeline does.
module fpu_env import cvw::*; #(parameter cvw_t P) (
  input  logic        clk, reset,
  input  logic [31:0] InstrD,
  input  logic [1:0]  STATUS_FS,
  input  logic [3:0]  ENVCFG_CBE,
  input  logic        IllegalIEUFPUInstrD, StructuralStallD,
  input  logic        BPWrongE, CSRWriteFenceM, RetM, TrapM, BPRedirectD, LSUStallM, IFUStallF, ExternalStall, WaitM,
  input  logic        FPUStallD, FDivBusyE, FWriteIntE, FCvtIntE,          // from the FPU
  output logic        StallE, StallM, StallW, FlushE, FlushM, FlushW,
  output logic [2:0]  Funct3E, Funct3M,
  output logic        IntDivE, W64E, IntDivW,
  output logic [4:0]  RdE, RdM, RdW
);
  logic StallF, StallD, FlushD;

  controller #(P) c(.clk, .reset, .StallD, .FlushD, .InstrD, .STATUS_FS, .ENVCFG_CBE, .IllegalIEUFPUInstrD,
    .StallE, .FlushE, .FlagsE('0), .FWriteIntE, .FCvtIntE, .StallM, .FlushM, .StallW, .FlushW,
    .ImmSrcD(), .IllegalBaseInstrD(), .JumpD(), .BranchD(), .StructuralStallD(), .LoadStallD(), .StoreStallD(), .Rs1D(), .Rs2D(), .Rs2E(),
    .PCSrcE(), .ALUSrcAE(), .ALUSrcBE(), .ALUResultSrcE(), .ALUSelectE(), .Funct3E, .Funct7E(), .IntDivE, .W64E, .UW64E(), .SubArithE(),
    .JumpE(), .BranchE(), .BranchSignedE(), .BSelectE(), .ZBBSelectE(), .BALUControlE(), .BMUActiveE(), .CZeroE(), .MDUActiveE(), .CMOpM(),
    .IFUPrefetchE(), .LSUPrefetchM(), .ForwardAE(), .ForwardBE(), .MemRWE(), .MemRWM(), .CSRReadM(), .CSRWriteM(), .PrivilegedM(), .AtomicM(),
    .Funct3M, .InvalidateICacheM(), .FlushDCacheM(), .InstrValidD(), .InstrValidE(), .InstrValidM(), .FWriteIntM(), .RegWriteW(), .IntDivW,
    .ResultSrcW(), .CSRWriteFenceM(), .RdE, .RdM, .RdW);
  // with IDIV_ON_FPU the MDU has no divider, and mdu.sv ties DivBusyE to 0
  hazard hzu(.DivBusyE(1'b0), .*);
endmodule
