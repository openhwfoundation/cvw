// fpu_div_top.sv
//
// Purpose: The unmodified rv64gc FPU with the unmodified hazard unit, which stalls the pipeline while the divider works
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

`include "config.vh"

module fpu_div_top import cvw::*; (
  input  logic        clk, reset,
  input  logic [1:0]  STATUS_FS,
  input  logic [2:0]  FRM_REGW,
  input  logic [31:0] InstrD,
  input  logic [2:0]  Funct3E, Funct3M,
  input  logic        IntDivE, W64E,
  input  logic [63:0] ForwardedSrcAE, ForwardedSrcBE, ReadDataW,
  input  logic [4:0]  RdE, RdM, RdW,
  output logic        FPUStallD, FDivBusyE, FWriteIntE, FCvtIntE, FRegWriteM, FpLoadStoreM, IllegalFPUInstrD, FCvtIntW,
  output logic [63:0] FWriteDataM, FIntResM, FCvtIntResW, FIntDivResultW,
  output logic [4:0]  SetFflagsM
);
  `include "parameter-defs.vh"
  logic StallF, StallD, StallE, StallM, StallW, FlushD, FlushE, FlushM, FlushW;

  // Nothing but the FPU stalls or flushes the pipeline.
  hazard hazard(.BPWrongE(1'b0), .CSRWriteFenceM(1'b0), .RetM(1'b0), .TrapM(1'b0), .BPRedirectD(1'b0), .StructuralStallD(1'b0),
    .LSUStallM(1'b0), .IFUStallF(1'b0), .FPUStallD, .ExternalStall(1'b0), .DivBusyE(1'b0), .FDivBusyE, .WaitM(1'b0),
    .StallF, .StallD, .StallE, .StallM, .StallW, .FlushD, .FlushE, .FlushM, .FlushW);
  fpu #(P) fpu(.*);
endmodule
