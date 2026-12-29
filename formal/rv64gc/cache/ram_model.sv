///////////////////////////////////////////
// ram_model.sv
//
// Purpose: Takes the place of ram1p1rwbe.sv and ram1p1rwe.sv in the caches: one row is tracked, and any other row holds any value when it is addressed
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwfoundation/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// RAM_TRACK is the tracked row, a signal of the proof that never changes.  mem_equiv.sv proves these models.

module ram1p1rwbe import cvw::*; #(parameter USE_SRAM = 0, DEPTH = 64, WIDTH = 44, PRELOAD_ENABLED = 0) (
  input  logic                     clk, ce,
  input  logic [$clog2(DEPTH)-1:0] addr,
  input  logic [WIDTH-1:0]         din,
  input  logic                     we,
  input  logic [(WIDTH-1)/8:0]     bwe,
  output logic [WIDTH-1:0]         dout);

  logic [$clog2(DEPTH)-1:0] Row, addrd;
  logic [WIDTH-1:0]         AnyData, Word;             // Word is the tracked row; its first value is arbitrary

  assign Row = `RAM_TRACK;
  always_ff @(posedge clk) if (ce) addrd <= addr;
  for (genvar b = 0; b < WIDTH/8; b++) begin : bytes
    always_ff @(posedge clk) if (ce & we & bwe[b] & addr == Row) Word[8*b+:8] <= din[8*b+:8];
  end
  assign dout = (addrd == Row) ? Word : AnyData;
  any #(WIDTH) anydata(AnyData);
endmodule

module ram1p1rwe import cvw::*; #(parameter USE_SRAM = 0, DEPTH = 64, WIDTH = 44) (
  input  logic                     clk, ce,
  input  logic [$clog2(DEPTH)-1:0] addr,
  input  logic [WIDTH-1:0]         din,
  input  logic                     we,
  output logic [WIDTH-1:0]         dout);

  logic [$clog2(DEPTH)-1:0] Row, addrd;
  logic [WIDTH-1:0]         AnyData, Word, Other;      // Other is the row at addrd, forgotten when the address moves on

  assign Row = `RAM_TRACK;
  always_ff @(posedge clk) begin
    if (ce) addrd <= addr;
    if (ce & we & addr == Row) Word <= din;
    if (ce & we)                 Other <= din;
    else if (ce & addr != addrd) Other <= AnyData;
  end
  assign dout = (addrd == Row) ? Word : Other;
  any #(WIDTH) anydata(AnyData);
endmodule
