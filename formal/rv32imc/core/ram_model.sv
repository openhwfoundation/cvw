///////////////////////////////////////////
// ram_model.sv
//
// Purpose: Takes the place of src/generic/mem/ram1p1rwbe.sv: one arbitrary row is tracked, and the others read as any value
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// mem_equiv.sv proves that this model allows everything the RTL memory does.

module ram1p1rwbe import cvw::*; #(parameter USE_SRAM = 0, DEPTH = 64, WIDTH = 44, PRELOAD_ENABLED = 0) (
  input  logic                     clk, ce,
  input  logic [$clog2(DEPTH)-1:0] addr,
  input  logic [WIDTH-1:0]         din,
  input  logic                     we,
  input  logic [(WIDTH-1)/8:0]     bwe,
  output logic [WIDTH-1:0]         dout);

  logic [$clog2(DEPTH)-1:0] AnyRow, Row, addrd;
  logic [WIDTH-1:0]         AnyWord, AnyData, Word, WordNext;
  logic                     Started = 1'b0;

  always_ff @(posedge clk) begin
    Started <= 1'b1;
    if (~Started) Row <= AnyRow;
    if (ce) addrd <= addr;
    Word <= WordNext;
  end
  for (genvar b = 0; b < WIDTH/8; b++) begin : bytes
    assign WordNext[8*b+:8] = ~Started ? AnyWord[8*b+:8] : (ce & we & bwe[b] & addr == Row) ? din[8*b+:8] : Word[8*b+:8];
  end
  assign dout = (addrd == Row) ? Word : AnyData;

  any #($clog2(DEPTH)) anyrow(AnyRow);
  any #(WIDTH)         anyword(AnyWord);
  any #(WIDTH)         anydata(AnyData);
endmodule
