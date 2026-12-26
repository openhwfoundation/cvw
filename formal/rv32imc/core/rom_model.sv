///////////////////////////////////////////
// rom_model.sv
//
// Purpose: Takes the place of src/generic/mem/rom1p1r.sv: one arbitrary row is tracked, and the others read as any value
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// mem_equiv.sv proves that this model allows everything the RTL memory does.

module rom1p1r #(parameter ADDR_WIDTH = 8, DATA_WIDTH = 32, PRELOAD_ENABLED = 0) (
  input  logic                  clk, ce,
  input  logic [ADDR_WIDTH-1:0] addr,
  output logic [DATA_WIDTH-1:0] dout);

  logic [ADDR_WIDTH-1:0] AnyRow, Row, AddrQ;
  logic [DATA_WIDTH-1:0] AnyWord, AnyData, Word, DataQ;
  logic                  Started = 1'b0;

  // the row and its contents are chosen once
  always_ff @(posedge clk) begin
    Started <= 1'b1;
    if (~Started) {Row, Word} <= {AnyRow, AnyWord};
  end

  always_ff @(posedge clk) if (ce) {AddrQ, DataQ} <= {addr, AnyData};
  assign dout = (AddrQ == Row) ? Word : DataQ;

  any #(ADDR_WIDTH) anyrow(AnyRow);
  any #(DATA_WIDTH) anyword(AnyWord);
  any #(DATA_WIDTH) anydata(AnyData);
endmodule
