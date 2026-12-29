///////////////////////////////////////////
// bpred_free.sv
//
// Purpose: All ports of bpred.sv, for bpred_any.sh: the model bpred_any.sv allows every answer, and the RTL has BPRedirectD = 0
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// ".*" stops the build if bpred.sv or its model gets a port that is not here

`include "config.vh"
import cvw::*;
`include "parameter-defs.vh"

module bpred_free (
  input  logic              clk, reset,
  input  logic              StallF, StallD, StallE, StallM, StallW, FlushD, FlushE, FlushM, FlushW,
  input  logic [31:0]       InstrD, PostSpillInstrRawF,
  input  logic [P.XLEN-1:0] PCNextF, PCPlus2or4F, PCF, PCD, PCE, PCM, IEUAdrE, IEUAdrM, PCLinkE,
  input  logic              InstrValidD, InstrValidE, BranchD, BranchE, JumpD, JumpE, PCSrcE,
  output logic [P.XLEN-1:0] PC1NextF, NextValidPCE,
  output logic [3:0]        IClassM,
  output logic              BPWrongE, BPRedirectD, BPWrongM, BPDirWrongM, BTAWrongM, RASPredPCWrongM, IClassWrongM
);
  bpred #(P) dut(.*);
endmodule
