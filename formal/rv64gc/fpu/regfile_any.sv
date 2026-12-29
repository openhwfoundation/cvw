///////////////////////////////////////////
// regfile_any.sv
//
// Purpose: Takes the place of src/ieu/regfile.sv in commit_equiv.sv: every value read is arbitrary.  The integer registers are the core's subject
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

module regfile #(parameter XLEN, E_SUPPORTED, LATCH_BASED) (
  input  logic             clk, reset,
  input  logic             we3,
  input  logic [4:0]       a1, a2, a3,
  input  logic [XLEN-1:0]  wd3,
  output logic [XLEN-1:0]  rd1, rd2
);
  any #(2*XLEN) anyread({rd1, rd2});
endmodule
