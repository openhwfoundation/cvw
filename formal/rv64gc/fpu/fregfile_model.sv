///////////////////////////////////////////
// fregfile_model.sv
//
// Purpose: The floating-point register file with a rising clock edge only: a read sees the write of the same cycle
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

module fregfile_model #(parameter FLEN) (
  input  logic            clk, reset, we4,
  input  logic [4:0]      a1, a2, a3, a4,
  input  logic [FLEN-1:0] wd4,
  output logic [FLEN-1:0] rd1, rd2, rd3
);
  logic [31:0][FLEN-1:0] rf, rfNow;
  for (genvar r = 0; r < 32; r++) begin : rows
    assign rfNow[r] = reset ? '0 : (we4 & a4 == r) ? wd4 : rf[r];
  end
  always_ff @(posedge clk) rf <= rfNow;
  assign rd1 = rfNow[a1];
  assign rd2 = rfNow[a2];
  assign rd3 = rfNow[a3];
endmodule
