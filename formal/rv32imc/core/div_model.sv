///////////////////////////////////////////
// div_model.sv
//
// Purpose: Takes the place of src/mdu/div.sv: keeps the operands and returns an arbitrary quotient and remainder for them
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// The states are those of the RTL, but BUSY may last any number of cycles from 0 to XLEN/IDIV_BITSPERCYCLE.
// The core proof shows that A, B and Signed are the specified operands when the result is used.
// ../units proves that the RTL quotient and remainder are the right ones for A, B and Signed.

module div import cvw::*; #(parameter cvw_t P) (
  input  logic              clk, reset, StallM, FlushE, IntDivE, DivSignedE, W64E,
  input  logic [P.XLEN-1:0] ForwardedSrcAE, ForwardedSrcBE,
  output logic              DivBusyE,
  output logic [P.XLEN-1:0] QuotM, RemM);

  localparam logic [1:0] IDLE = 2'd0, BUSY = 2'd1, DONE = 2'd2;
  localparam logic [5:0] LAST = 6'(P.XLEN/P.IDIV_BITSPERCYCLE);

  logic [1:0]        state;
  logic [5:0]        step;
  logic              DivStartE, AnyEnd, Signed, Finished;   // Finished: the result is that of A, B and Signed
  logic [P.XLEN-1:0] A, B, Quot, Rem, AnyQuot, AnyRem, AnyQuotBusy, AnyRemBusy;

  assign DivStartE = IntDivE & state == IDLE & ~StallM;
  assign DivBusyE  = state == BUSY | DivStartE;

  always_ff @(posedge clk)
    if (reset | FlushE & ~StallM)                                   state <= IDLE;
    else if (DivStartE) begin                                       state <= AnyEnd ? DONE : BUSY; step <= 6'd1; end
    else if (state == BUSY) begin if (AnyEnd | step == LAST)        state <= DONE; step <= step + 6'd1; end
    else if (state == DONE & ~StallM)                               state <= IDLE;

  always_ff @(posedge clk)
    if (DivStartE) {A, B, Signed, Quot, Rem} <= {ForwardedSrcAE, ForwardedSrcBE, DivSignedE, AnyQuot, AnyRem};
  always_ff @(posedge clk)
    if (reset | DivStartE)  Finished <= 1'b0;
    else if (state == DONE) Finished <= 1'b1;
  assign {QuotM, RemM} = (state == BUSY) ? {AnyQuotBusy, AnyRemBusy} : {Quot, Rem};

  any #(1)                         anyend(AnyEnd);
  any #(2*P.XLEN)                  anyresult({AnyQuot, AnyRem});
  any #(2*P.XLEN)                  anybusy({AnyQuotBusy, AnyRemBusy});
endmodule
