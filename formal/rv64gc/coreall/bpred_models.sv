///////////////////////////////////////////
// bpred_models.sv
//
// Purpose: Take the place of the predictor arrays: every prediction is arbitrary, in every cycle
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////


module btb import cvw::*; #(parameter cvw_t P,
                            parameter Depth = 10) (
  input  logic              clk,
  input  logic              reset,
  input  logic              StallF, StallD, StallE, StallM, StallW, FlushD, FlushE, FlushM, FlushW,
  input  logic [P.XLEN-1:0] PCNextF, PCF, PCD, PCE, PCM,
  output logic [P.XLEN-1:0] BPBTAF,
  output logic [3:0]        BTBIClassF,
  output logic              BPBTAWrongM,

  input  logic              IClassWrongM,
  input  logic [P.XLEN-1:0] IEUAdrE,
  input  logic [P.XLEN-1:0] IEUAdrM,
  input  logic [3:0]        IClassD,
  input  logic [3:0]        IClassE,
  input  logic [3:0]        IClassM,
  input  logic [3:0]        IClassW
);
  any #(P.XLEN+5) prediction({BPBTAF, BTBIClassF, BPBTAWrongM});
endmodule

module gshare import cvw::*; #(parameter cvw_t P,
                               parameter XLEN,
                               parameter k = 10,
                               parameter integer TYPE = 1) (
  input  logic            clk,
  input  logic            reset,
  input  logic            StallF, StallD, StallE, StallM, StallW,
  input  logic            FlushD, FlushE, FlushM, FlushW,
  output logic [1:0]      BPDirF,
  output logic            BPDirWrongE,

  input  logic [XLEN-1:0] PCNextF, PCF, PCD, PCE, PCM,
  input  logic            BPBranchF, BranchD, BranchE, BranchM, BranchW, PCSrcE
);
  any #(3) prediction({BPDirF, BPDirWrongE});
endmodule

module RASPredictor import cvw::*; #(parameter cvw_t P) (
  input  logic              clk,
  input  logic              reset,
  input  logic              StallD, StallE, StallM, FlushD, FlushE, FlushM,
  input  logic              BPReturnWrongD,
  input  logic              BPReturnD,
  input  logic              ReturnD,
  input  logic              ReturnE, CallE,
  input  logic              BPCallD,
  input  logic [P.XLEN-1:0] PCLinkD,
  input  logic              BPReturnF,
  input  logic [P.XLEN-1:0] PCLinkE,
  output logic [P.XLEN-1:0] RASPCF
);
  any #(P.XLEN) prediction(RASPCF);
endmodule
