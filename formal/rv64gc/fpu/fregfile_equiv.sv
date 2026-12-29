///////////////////////////////////////////
// fregfile_equiv.sv
//
// Purpose: src/fpu/fregfile.sv, which writes on the falling edge, gives what fregfile_model.sv gives at every rising edge
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// The inputs change just after the rising edge, as those of a pipeline do.  clk2fflogic makes the clock an ordinary signal.
module fregfile_equiv #(parameter FLEN = 64) (
  input logic            clk,
  input logic            resetIn, we4In,
  input logic [4:0]      a1In, a2In, a3In, a4In,
  input logic [FLEN-1:0] wd4In
);
  logic            reset, we4;
  logic [4:0]      a1, a2, a3, a4;
  logic [FLEN-1:0] wd4, rd1RTL, rd2RTL, rd3RTL, rd1, rd2, rd3;
  logic            Ready = 1'b0;     // a rising edge has sampled reset
  logic            Written = 1'b0;   // and the falling edge after it has passed

  always_ff @(posedge clk) begin
    {we4, a1, a2, a3, a4, wd4} <= {we4In, a1In, a2In, a3In, a4In, wd4In};
    reset   <= resetIn | ~Ready;
    Ready   <= 1'b1;
    Written <= Ready;
  end

  fregfile #(FLEN) rtl(.clk, .reset, .we4, .a1, .a2, .a3, .a4, .wd4, .rd1(rd1RTL), .rd2(rd2RTL), .rd3(rd3RTL));
  fregfile_model #(FLEN) model(.clk, .reset, .we4, .a1, .a2, .a3, .a4, .wd4, .rd1, .rd2, .rd3);

  always_comb begin
    inv_first: assert (~Ready | Written | reset);
    inv_ready: assert (Ready | ~Written);
  end
  for (genvar r = 0; r < 32; r++) begin : rows
    always_comb begin
      if (Ready & ~clk)          inv_low:  assert (rtl.rf[r] == model.rfNow[r]);
      if (Ready & Written & clk) inv_high: assert (rtl.rf[r] == model.rf[r]);
    end
  end
  always_comb begin
    if (Ready & ~clk) thm_read: assert ({rd1RTL, rd2RTL, rd3RTL} == {rd1, rd2, rd3});
    cov_read: cover (Ready & ~clk & ~reset & rd1 == 64'd5 & rd2 == 64'd6 & rd3 == 64'd7);
  end
endmodule
