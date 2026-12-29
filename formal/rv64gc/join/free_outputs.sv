///////////////////////////////////////////
// free_outputs.sv
//
// Purpose: the models of the core proof that may answer anything, to check that every bit of their outputs is free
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

module free_outputs (output logic [63:0] ZBCResult, ZBKXResult, ZKNDEResult, ZKNHResult, BPBTAF, RASPCF, output logic [3:0] BTBIClassF,
                     output logic BPBTAWrongM, BPDirWrongE, output logic [1:0] BPDirF);
  zbc         #(P)       zbc(.ZBCResult);
  zbkx        #(64)      zbkx(.ZBKXResult);
  zknde64     #(P)       zknde(.ZKNDEResult);
  zknh64                 zknh(.ZKNHResult);
  btb         #(P)       btb(.BPBTAF, .BTBIClassF, .BPBTAWrongM);
  gshare      #(P, 64)   gshare(.BPDirF, .BPDirWrongE);
  RASPredictor #(P)      ras(.RASPCF);
endmodule
