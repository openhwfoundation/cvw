// fpu_top.sv
//
// Purpose: The unmodified rv64gc FPU as a top module, with the wires the proof reads in the E and W stages.
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

`include "config.vh"

module fpu_top import cvw::*; (
  input  logic        clk, reset,
  input  logic        StallE, StallM, StallW, FlushE, FlushM, FlushW,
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

  fpu #(P) fpu(.*);
endmodule
