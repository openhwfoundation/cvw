///////////////////////////////////////////
// fregfile_free.sv
//
// Purpose: Takes the place of src/fpu/fregfile.sv in pipe_equiv.sv: all three values read are arbitrary, even for equal addresses
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

module fregfile #(parameter FLEN) (
  input  logic            clk, reset, we4,
  input  logic [4:0]      a1, a2, a3, a4,
  input  logic [FLEN-1:0] wd4,
  output logic [FLEN-1:0] rd1, rd2, rd3
);
  any #(3*FLEN) anyread({rd1, rd2, rd3});
endmodule
