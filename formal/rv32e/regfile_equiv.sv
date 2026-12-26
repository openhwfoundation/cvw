///////////////////////////////////////////
// regfile_equiv.sv
//
// Purpose: Proves that src/ieu/regfile.sv, latch or flop version, matches regfile_model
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

module regfile_equiv #(parameter LATCH_BASED = 1) (
  input logic        clk,
  input logic        resetIn, we3In,
  input logic [4:0]  a1In, a2In, a3In,
  input logic [31:0] wd3In
);

  logic        reset, we3;
  logic [4:0]  a1, a2, a3;
  logic [31:0] wd3, rd1RTL, rd2RTL, rd1, rd2;
  logic        Ready = 1'b0;    // a rising edge has sampled reset

  always_ff @(posedge clk) begin
    {we3, a1, a2, a3, wd3} <= {we3In, a1In, a2In, a3In, wd3In};
    reset <= resetIn | ~Ready;
    Ready <= 1'b1;
  end

  regfile #(32, 1, LATCH_BASED) rtl(.clk, .reset, .we3, .a1, .a2, .a3, .wd3, .rd1(rd1RTL), .rd2(rd2RTL));
  regfile_model #(32, 1) model(.clk, .reset, .we3, .a1, .a2, .a3, .wd3, .rd1, .rd2);

  logic Written = 1'b0;         // the reset write has happened
  always_ff @(posedge clk) Written <= Ready;

  always_comb begin
    assert (~Ready | Written | reset);
    assert (Ready | ~Written);
  end

  // The flop version writes x(n-16) when told to write a nonexistent x(n), so claim nothing from then until reset.
  // inv_rdW in rv32e_refine.sv proves that a defined program never does this.
  logic Bad, BadQ;
  assign Bad = ~reset & (BadQ | we3 & a3[4]);
  always_ff @(posedge clk) BadQ <= Bad;

  for (genvar r = 1; r < 16; r++) begin : rows
    always_comb if (~Bad) begin
      if (Ready & ~clk)          assert (rtl.rf[r] == model.rfNow[r]);
      if (Ready & Written & clk & ~BadQ) assert (rtl.rf[r] == model.rf[r]);
    end
    if (LATCH_BASED) begin : latch
      always_comb if (Ready & ~clk) assert (rtl.regs.rows[r].cg.EnLatched == rtl.regs.WriteEn[r]);
    end
  end

  always_comb if (Ready & ~clk & ~Bad) begin
    if (~a1[4]) assert (rd1RTL == rd1);
    if (~a2[4]) assert (rd2RTL == rd2);
  end
endmodule
