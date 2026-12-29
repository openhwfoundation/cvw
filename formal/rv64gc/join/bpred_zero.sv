///////////////////////////////////////////
// bpred_zero.sv
//
// Purpose: harness that shows BPRedirectD = 0 for the predictor of rv64gc, which core_ctl.sv and bpred_any.sv assume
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

module bpred_zero (
  input  logic              clk, reset,
  input  logic              StallF, StallD, StallE, StallM, StallW, FlushD, FlushE, FlushM, FlushW,
  input  logic [31:0]       InstrD, PostSpillInstrRawF,
  input  logic [P.XLEN-1:0] PCNextF, PCPlus2or4F, PCF, PCD, PCE, PCM, IEUAdrE, IEUAdrM, PCLinkE,
  input  logic              InstrValidD, InstrValidE, BranchD, BranchE, JumpD, JumpE, PCSrcE,
  output logic              BPRedirectD
);
  bpred #(P) dut(.*, .PC1NextF(), .NextValidPCE(), .IClassM(), .BPWrongE(), .BPWrongM(), .BPDirWrongM(), .BTAWrongM(), .RASPredPCWrongM(), .IClassWrongM());
endmodule
