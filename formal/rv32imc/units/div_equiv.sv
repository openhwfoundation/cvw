///////////////////////////////////////////
// div_equiv.sv
//
// Purpose: Prove that src/mdu/div.sv gives the quotient and remainder of the operands it started with
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// The RTL's registers are related to the long division in div_ghost.sv, whose Quot and Rest satisfy
// |A| = Quot*|B| + Rest with Rest < |B|, and are therefore |A| / |B| and |A| % |B| (step10_quotient there).

`include "config.vh"
import cvw::*;
`include "parameter-defs.vh"

module div_equiv (
  input logic              clk, reset, StallM, FlushE, IntDivE, DivSignedE,
  input logic [P.XLEN-1:0] SrcAE, SrcBE
);
  localparam N = P.XLEN, K = P.IDIV_BITSPERCYCLE, STEPS = N/K;
  localparam logic [1:0] IDLE = 2'd0, BUSY = 2'd1, DONE = 2'd2;

  logic          DivBusyE, Started = 1'b0;
  logic [N-1:0]  QuotM, RemM;
  div #(P) dut(.clk, .reset, .StallM, .FlushE, .IntDivE, .DivSignedE, .W64E(1'b0),
               .ForwardedSrcAE(SrcAE), .ForwardedSrcBE(SrcBE), .DivBusyE, .QuotM, .RemM);

  // the run starts in reset
  always_ff @(posedge clk) Started <= 1'b1;
  always_comb if (~Started) start_in_reset: assume (reset);

  // operands of the latest division, and whether its result is ready
  logic         Signed, Ready, ReadyQ = 1'b0;
  logic [N-1:0] A, B, AbsA, AbsB;
  always_ff @(posedge clk) begin
    if (dut.DivStartE) {Signed, A, B} <= {DivSignedE, SrcAE, SrcBE};
    ReadyQ <= Ready & ~dut.DivStartE & ~reset;
  end
  assign Ready = Started & (dut.state == DONE | ReadyQ);   // stays set until the next division starts
  assign AbsA  = (Signed & A[N-1]) ? -A : A;
  assign AbsB  = (Signed & B[N-1]) ? -B : B;

  logic [N-1:0] GhostA, GhostB, Quot, Rest;
  logic [N-1:0] QuotHigh;
  logic [$clog2(STEPS):0] Count;
  logic         Active;
  div_ghost #(N, K) ghost(.clk, .Start(dut.DivStartE), .Advance(dut.state == BUSY),
    .DividendIn(DivSignedE & SrcAE[N-1] ? -SrcAE : SrcAE), .DivisorIn(DivSignedE & SrcBE[N-1] ? -SrcBE : SrcBE),
    .Dividend(GhostA), .Divisor(GhostB), .Quot({QuotHigh, Quot}), .Rest, .Count, .Active);

  logic [N-1:0] QuotResult, RemResult;
  div_result #(N) result(.Signed, .A, .B, .Quot(QuotResult), .Rem(RemResult));

  // cycles in a row that one division has kept DivBusyE high
  logic [$clog2(STEPS)+1:0] BusyCount = '0;
  logic Aborted;
  assign Aborted = reset | (FlushE & ~StallM);
  always_ff @(posedge clk) BusyCount <= (DivBusyE & ~Aborted) ? BusyCount + 1'b1 : '0;

  always_comb if (Started & ~reset) begin
    inv_state: assert (dut.state == IDLE | dut.state == BUSY | dut.state == DONE);
    if (dut.state != IDLE | Ready) begin
      inv_operands: assert (Active & GhostA == AbsA & GhostB == AbsB);
      inv_dabs:     assert (dut.DAbsB == -AbsB);
      inv_flags:    assert (dut.Div0M == (B == 0) & dut.NegQM == (Signed & (A[N-1] ^ B[N-1])) & dut.NegWM == (Signed & A[N-1]));
      inv_zero:     assert (B != 0 | dut.state != BUSY & dut.XQ[0] == A);
    end
    if (dut.state == BUSY)
      inv_step:     assert (dut.step == Count + 1'b1 & Count < STEPS & BusyCount == Count + 1'b1);
    if (dut.state != BUSY)
      inv_busy:     assert (BusyCount <= STEPS + 1 & (dut.state != IDLE | BusyCount == 0));
    if (Ready & B != 0)
      inv_last:     assert (Count == STEPS);
    if (dut.state != IDLE | Ready)
      if (B != 0) begin
        // the RTL packs Rest above the quotient bits, in {W, XQ}
        inv_rest:   assert ({{N{1'b0}}, Rest} < ({{N{1'b0}}, AbsB} << (N - K*Count)));
        inv_quot:   assert ((Quot & ({N{1'b1}} >> (K*Count))) == 0 & QuotHigh == 0);
        inv_w:      assert (dut.W[0] == N'({{N{1'b0}}, Rest} >> (N - K*Count)));
        inv_xq:     assert (dut.XQ[0] == ((Rest << (K*Count)) | N'({{N{1'b0}}, Quot} >> (N - K*Count))));
      end
    if (Ready) begin
      if (B == 0) sign_zero:   assert (QuotM == '1 & RemM == A);
      else        sign_result: assert (QuotM == ((Signed & (A[N-1] ^ B[N-1])) ? -Quot : Quot) & RemM == ((Signed & A[N-1]) ? -Rest : Rest) &
                                      Count == STEPS & QuotHigh == 0 & GhostA == AbsA & GhostB == AbsB);
    end
    if (Ready) thm_result: assert (QuotM == QuotResult & RemM == RemResult);
    thm_busy:  assert (BusyCount <= STEPS + 1 & (~(BusyCount == STEPS + 1) | ~DivBusyE));  // busy for at most STEPS + 1 cycles
    if (BusyCount != 0 & ~DivBusyE)                            // the RTL ends a division only with the result
      thm_ends:  assert (Ready);
  end
  always_comb begin
    cov_done:     cover (Started & Ready & B == 7 & Quot > 100 & dut.state == DONE);
    cov_overflow: cover (Started & Ready & Signed & A == {1'b1, {(N-1){1'b0}}} & B == '1);
    cov_zero:     cover (Started & Ready & B == 0 & A != 0);
    cov_longest:  cover (Started & BusyCount == STEPS + 1);
    cov_held:     cover (Started & dut.state == IDLE & Ready & B == 3);
  end
endmodule
