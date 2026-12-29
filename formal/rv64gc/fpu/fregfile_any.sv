///////////////////////////////////////////
// fregfile_any.sv
//
// Purpose: Takes the place of src/fpu/fregfile.sv where one instruction runs alone: every value read is arbitrary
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
  logic [FLEN-1:0] any2, any3;
  any #(3*FLEN) anyread({rd1, any2, any3});
  // one register has one value
  assign rd2 = a2 == a1 ? rd1 : any2;
  assign rd3 = a3 == a1 ? rd1 : a3 == a2 ? rd2 : any3;
endmodule
