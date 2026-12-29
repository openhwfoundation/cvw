///////////////////////////////////////////
// bpred_any.sv
//
// Purpose: Takes the place of src/ifu/bpred/bpred.sv: any prediction and any redirection
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////


module bpred import cvw::*; #(parameter cvw_t P) (
  input  logic              clk, reset,
  input  logic              StallF, StallD, StallE, StallM, StallW,
  input  logic              FlushD, FlushE, FlushM, FlushW,
  input  logic [31:0]       InstrD,
  input  logic [P.XLEN-1:0] PCNextF, PCPlus2or4F,
  output logic [P.XLEN-1:0] PC1NextF, NextValidPCE,
  input  logic [P.XLEN-1:0] PCF, PCD, PCE, PCM,
  input  logic [31:0]       PostSpillInstrRawF,
  input  logic              InstrValidD, InstrValidE,
  input  logic              BranchD, BranchE,
  input  logic              JumpD, JumpE,
  input  logic              PCSrcE,
  input  logic [P.XLEN-1:0] IEUAdrE, IEUAdrM, PCLinkE,
  output logic [3:0]        IClassM,
  output logic              BPWrongE, BPRedirectD, BPWrongM, BPDirWrongM, BTAWrongM, RASPredPCWrongM, IClassWrongM
);
  any #(2*P.XLEN + 10) outputs({PC1NextF, NextValidPCE, IClassM, BPWrongE, BPWrongM, BPDirWrongM, BTAWrongM, RASPredPCWrongM, IClassWrongM});
  assign BPRedirectD = 1'b0;                 // as with BPRED_TYPE = BP_GSHARE; only the static predictor redirects in D
endmodule
