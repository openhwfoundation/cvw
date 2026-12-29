///////////////////////////////////////////
// mem_equiv.sv
//
// Purpose: Proves that ram1p1rwbe and ram1p1rwe, at the sizes of the caches, do what ram_model.sv allows
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwfoundation/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// Each RTL memory runs beside its model.  The assumes choose the model's free values: they are the RTL's.  The model allows
// any value there, so this only picks one of its behaviours, and the outputs then have to be equal in every cycle.
// The byte-write model returns any value for every row but the tracked one, so only that row is compared.

module mem_equiv #(parameter DEPTH = 64, WIDTH = 128) (
  input logic                     clk, ce, we,
  input logic [$clog2(DEPTH)-1:0] addr, AnyRow,
  input logic [WIDTH-1:0]         din,
  input logic [(WIDTH-1)/8:0]     bwe
);
  logic                     Started = 1'b0, Read = 1'b0;
  logic [$clog2(DEPTH)-1:0] TrackSet;
  logic [WIDTH-1:0]         RtlOut, ModelOut;
  always_ff @(posedge clk) begin
    Started <= 1'b1;
    Read    <= Read | ce;                                // the address register holds a real address
    if (~Started) TrackSet <= AnyRow;
  end

`ifdef BYTES
  ram1p1rwbe       #(.USE_SRAM(0), .DEPTH(DEPTH), .WIDTH(WIDTH)) rtl(.clk, .ce, .addr, .din, .we, .bwe, .dout(RtlOut));
  ram1p1rwbe_model #(.USE_SRAM(0), .DEPTH(DEPTH), .WIDTH(WIDTH)) model(.clk, .ce, .addr, .din, .we, .bwe, .dout(ModelOut));
`else
  ram1p1rwe        #(.USE_SRAM(0), .DEPTH(DEPTH), .WIDTH(WIDTH)) rtl(.clk, .ce, .addr, .din, .we, .dout(RtlOut));
  ram1p1rwe_model  #(.USE_SRAM(0), .DEPTH(DEPTH), .WIDTH(WIDTH)) model(.clk, .ce, .addr, .din, .we, .dout(ModelOut));
`endif

  always_comb begin
    if (~Started) pick_row: assume (TrackSet == AnyRow & model.Word == rtl.ram.RAM[AnyRow]);
`ifndef BYTES
    if (~Started) pick_other: assume (model.addrd == rtl.ram.addrd & model.Other == rtl.ram.RAM[rtl.ram.addrd]);
    pick_data: assume (model.AnyData == rtl.ram.RAM[addr]);
    if (Started)        inv_other: assert (model.addrd == rtl.ram.addrd & model.Other == rtl.ram.RAM[model.addrd]);
    if (Started & Read) thm_all:   assert (ModelOut == RtlOut);
`endif
    if (Started)        inv_word: assert (model.Word == rtl.ram.RAM[TrackSet]);
    if (Read)           inv_adr:  assert (model.addrd == rtl.ram.addrd);
    if (Started & Read & model.addrd == TrackSet) thm_track: assert (ModelOut == RtlOut);
    cov_track: cover (Started & Read & model.addrd == TrackSet & TrackSet == 5 & RtlOut == WIDTH'(44'h123456789ab) & ~ce);
  end
endmodule
