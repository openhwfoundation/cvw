///////////////////////////////////////////
// regfile_model.sv
//
// Purpose: Single-clock-edge model of src/ieu/regfile.sv, which writes in the middle of the cycle
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// Reads in a cycle see that cycle's write.  regfile_equiv.sv proves that both RTL register files match this model.

module regfile_model #(parameter XLEN, E_SUPPORTED) (
  input  logic            clk, reset,
  input  logic            we3,
  input  logic [4:0]      a1, a2, a3,
  input  logic [XLEN-1:0] wd3,
  output logic [XLEN-1:0] rd1, rd2);

  localparam NUMREGS = E_SUPPORTED ? 16 : 32;

  logic [NUMREGS-1:1][XLEN-1:0] rf, rfNow;

  for (genvar r = 1; r < NUMREGS; r++) begin : rows
    assign rfNow[r] = reset ? '0 : (we3 & a3 == r) ? wd3 : rf[r];
  end
  always_ff @(posedge clk) rf <= rfNow;

  // registers that do not exist read as unknown, which the proof treats as any value
  assign rd1 = (a1 == 0) ? '0 : (a1 < NUMREGS) ? rfNow[a1] : 'x;
  assign rd2 = (a2 == 0) ? '0 : (a2 < NUMREGS) ? rfNow[a2] : 'x;
endmodule
