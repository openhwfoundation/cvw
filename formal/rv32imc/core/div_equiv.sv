///////////////////////////////////////////
// div_equiv.sv
//
// Purpose: Proves that the states and timing of src/mdu/div.sv are among those that div_model.sv allows
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// ../units proves the values; this checks the control, how long BUSY lasts, and that a finished result stays put.

`include "config.vh"
import cvw::*;
`include "parameter-defs.vh"

module div_equiv (
  input logic              clk, reset, StallM, FlushE, IntDivE, DivSignedE,
  input logic [P.XLEN-1:0] SrcAE, SrcBE
);

  localparam logic [1:0] IDLE = 2'd0, BUSY = 2'd1, DONE = 2'd2;
  localparam logic [5:0] LAST = 6'(P.XLEN/P.IDIV_BITSPERCYCLE);

  logic              DivBusyE, Started = 1'b0;
  logic [P.XLEN-1:0] QuotM, RemM, QuotQ, RemQ;
  logic [1:0]        State, StateQ;
  logic              ResetQ, StallQ, FlushQ, StartQ, Finished;
  logic [5:0]        Busy;                    // which cycle of BUSY this is

  div #(P) dut(.clk, .reset, .StallM, .FlushE, .IntDivE, .DivSignedE, .W64E(1'b0),
               .ForwardedSrcAE(SrcAE), .ForwardedSrcBE(SrcBE), .DivBusyE, .QuotM, .RemM);
  assign State = dut.state;

  always_ff @(posedge clk) begin
    Started <= 1'b1;
    {ResetQ, StallQ, FlushQ, StateQ, StartQ, QuotQ, RemQ} <= {reset, StallM, FlushE, State, dut.DivStartE, QuotM, RemM};
    Busy <= (State == BUSY) ? Busy + 6'd1 : 6'd1;
    if (reset | dut.DivStartE) Finished <= 1'b0; else if (State == DONE) Finished <= 1'b1;
  end
  always_comb if (~Started) start_in_reset: assume (reset);

  always_comb if (Started) begin
    if (ResetQ | FlushQ & ~StallQ) thm_flush: assert (State == IDLE);
    else if (StartQ)               thm_start: assert (State == BUSY | State == DONE);
    else if (StateQ == BUSY)       thm_busy:  assert (State == BUSY | State == DONE);
    else if (StateQ == DONE)       thm_done:  assert (State == (StallQ ? DONE : IDLE));
    else                           thm_idle:  assert (State == IDLE);
    if (State == BUSY)             thm_last:  assert (Busy <= LAST);
    if (~StartQ & StateQ != BUSY)  thm_keep:  assert ({QuotM, RemM} == {QuotQ, RemQ});
    thm_out:   assert (DivBusyE == (State == BUSY | (IntDivE & State == IDLE & ~StallM)));
    inv_state: assert (State <= DONE & (ResetQ | StateQ <= DONE));
    if (State == BUSY) inv_step: assert (dut.step == Busy & ~Finished);
    if (StartQ)        inv_start: assert (StateQ == IDLE);
  end
  always_comb begin
    cov_last:  cover (Started & State == DONE & StateQ == BUSY & ~ResetQ & QuotM == 32'd3);
    cov_early: cover (Started & State == DONE & StateQ == IDLE);
  end
endmodule
