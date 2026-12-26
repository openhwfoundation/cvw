///////////////////////////////////////////
// div_ghost.sv
//
// Purpose: Long division that keeps the dividend equal to Quot*Divisor + Rest, K quotient bits per cycle
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// Quot holds the quotient bits found so far, in place.  Rest is what is left of the dividend.
// div_equiv.sv proves that src/mdu/div.sv follows this machine.  The theorem of this machine is proved here, for any
// inputs, in the order of the step numbers: each step may use the ones before it.

module div_ghost #(parameter N = 32, K = 2) (
  input  logic         clk, Start, Advance,
  input  logic [N-1:0] DividendIn, DivisorIn,
  output logic [N-1:0] Dividend, Divisor, Rest,
  output logic [2*N-1:0] Quot,                 // twice as wide as needed, so that its sums cannot overflow
  output logic [$clog2(N/K):0] Count,          // cycles done; the result is ready when this is N/K
  output logic         Active                  // a division has started
);
  localparam W = 2*N;
  logic [N-1:0] R[K:0], DivisorNext;
  logic [W-1:0] Q[K:0], Prod[K:0], D[K-1:0], U[K-1:0];
  logic [W-1:0] Product, QuotNext, ProductNext;     // Product is the running value of Quot*Divisor
  logic         Go, Hold;

  initial Active = 1'b0;
  assign Q[0]    = Quot;
  assign R[0]    = Rest;
  assign Prod[0] = Product;
  for (genvar i = 0; i < K; i++) begin : bits
    logic Bit;                                      // the next quotient bit
    assign D[i]      = W'(Divisor) << (N - 1 - i - K*Count);
    assign Bit       = W'(R[i]) >= D[i];
    assign U[i]      = Bit ? W'(1) << (N - 1 - i - K*Count) : '0;
    assign Q[i+1]    = Q[i] + U[i];
    assign R[i+1]    = Bit ? N'(W'(R[i]) - D[i]) : R[i];
    assign Prod[i+1] = Prod[i] + U[i]*W'(Divisor);
  end

  assign Go          = ~Start & Active & Advance & Count < N/K;
  assign Hold        = ~Start & ~Go;
  assign QuotNext    = Hold ? Quot : Start ? '0 : Q[K];
  assign ProductNext = Hold ? Product : Start ? '0 : Prod[K];
  assign DivisorNext = Start ? DivisorIn : Divisor;
  always_ff @(posedge clk) begin
    {Quot, Product, Divisor} <= {QuotNext, ProductNext, DivisorNext};
    if (Start)   {Active, Dividend, Rest, Count} <= {1'b1, DividendIn, DividendIn, ($clog2(N/K)+1)'(0)};
    else if (Go) {Rest, Count} <= {R[K], Count + 1'b1};
  end

  // the theorem, which div_equiv.sv uses; the steps below lead to it
  always_comb if (Active & Count == N/K & Divisor != 0)
    step10_quotient: assert (Quot[N-1:0] == Dividend / Divisor & Rest == Dividend % Divisor);

`ifdef GHOST_PROPERTIES
  for (genvar i = 0; i < K; i++) begin : steps
    always_comb if (Count < N/K) step1_unit: assert (U[i]*W'(Divisor) == (bits[i].Bit ? D[i] : '0));
    mul_ring #(W) ring(.X(Q[i]), .Y(W'(Divisor)), .C(U[i]), .D('0));
    always_comb step3_bit: assert (Q[i+1]*W'(Divisor) == Q[i]*W'(Divisor) + U[i]*W'(Divisor));
  end
  always_comb if (Active) begin
    step2_count: assert (Count <= N/K);
    step2_low:   assert ((Quot & (W'({N{1'b1}}) >> (K*Count))) == 0 & Quot[W-1:N] == 0);
    step2_rest:  assert (Divisor == 0 | W'(Rest) < (W'(Divisor) << (N - K*Count)));
    step2_sum:   assert (W'(Dividend) == Product + W'(Rest));
  end
  div_unique #(N) once(.A(Dividend), .B(Divisor), .Q(Quot[N-1:0]), .R(Rest));
  // Product stays Quot*Divisor, in each case of the next-state logic
  logic Holds;
  assign Holds = Active & Product == Quot*W'(Divisor);
  always_comb begin
    if (Start)               step4_start: assert (ProductNext == QuotNext*W'(DivisorNext));
    if (Go & Holds)          step5_go:    assert (ProductNext == Q[K]*W'(Divisor));
    if (Go)                  step6_go:    assert (QuotNext*W'(DivisorNext) == Q[K]*W'(Divisor));
    if (Hold)                step7_hold:  assert (QuotNext*W'(DivisorNext) == Quot*W'(Divisor));
    if (Active)              step8_product: assert (Product == Quot*W'(Divisor));
    if (Active & Count == N/K & Divisor != 0) begin
      step9_thm_sum:  assert (W'(Dividend) == Quot*W'(Divisor) + W'(Rest) & Quot[W-1:N] == 0);
      step9_thm_rest: assert (Rest < Divisor);
    end
    cov_done: cover (Active & Count == N/K & Divisor == 7 & Quot > 100 & Rest == 5);
  end
`endif
endmodule
