///////////////////////////////////////////
// regfile_equiv.sv
//
// Purpose: Proves that the 32-entry src/ieu/regfile.sv, latch or flop version, matches rv32e/regfile_model.sv
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// Every net is sampled at every instant (clk2fflogic) and clk is an arbitrary waveform.  All inputs change on the
// rising edge, as they do in the core.  Outputs are compared throughout the low phase, which ends when they are used.

module regfile_equiv #(parameter LATCH_BASED = 1, XLEN = 64) (
  input logic        clk,
  input logic        resetIn, we3In,
  input logic [4:0]  a1In, a2In, a3In,
  input logic [XLEN-1:0] wd3In
);

  logic        reset, we3;
  logic [4:0]  a1, a2, a3;
  logic [XLEN-1:0] wd3, rd1RTL, rd2RTL, rd1, rd2;
  logic        Ready = 1'b0;    // a rising edge has sampled reset

  always_ff @(posedge clk) begin
    {we3, a1, a2, a3, wd3} <= {we3In, a1In, a2In, a3In, wd3In};
    reset <= resetIn | ~Ready;
    Ready <= 1'b1;
  end

  regfile #(XLEN, 0, LATCH_BASED) rtl(.clk, .reset, .we3, .a1, .a2, .a3, .wd3, .rd1(rd1RTL), .rd2(rd2RTL));
  regfile_model #(XLEN, 0) model(.clk, .reset, .we3, .a1, .a2, .a3, .wd3, .rd1, .rd2);

  logic Written = 1'b0;         // the reset write has happened
  always_ff @(posedge clk) Written <= Ready;

  always_comb begin
    assert (~Ready | Written | reset);
    assert (Ready | ~Written);
  end

  for (genvar r = 1; r < 32; r++) begin : rows
    always_comb begin
      if (Ready & ~clk)          assert (rtl.rf[r] == model.rfNow[r]);
      if (Ready & Written & clk) assert (rtl.rf[r] == model.rf[r]);
    end
    if (LATCH_BASED) begin : latch
      always_comb if (Ready & ~clk) assert (rtl.regs.rows[r].cg.EnLatched == rtl.regs.WriteEn[r]);
    end
  end

  always_comb if (Ready & ~clk) begin
    assert (rd1RTL == rd1);
    assert (rd2RTL == rd2);
  end
endmodule
