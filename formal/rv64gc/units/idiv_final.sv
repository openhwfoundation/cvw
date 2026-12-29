///////////////////////////////////////////
// idiv_final.sv
//
// Purpose: From the last residual and digits of the divider to the quotient and remainder of the integers
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// quot_rem: a quotient Q and a rest R < B with A = Q*B + R are A / B and A % B.  Q may be any signed number.
// idiv_final: the same for the aligned numbers of src/fpu/fdivsqrt: D = B << (M+7), S = 72 - 8*(cycles), and U is a multiple of 2^S.
// The widths are large enough that nothing is lost when both sides of an equation are shifted right by S and then by M+7.

// Identities of whole numbers modulo 2^W, for all values.  The proofs below use them where a product is an unknown function.
module mul_facts #(parameter W = 304) (
  input logic [W-1:0] X, Y, C
);
  always_comb begin
    ring_assoc: assert ((X*C)*Y == (X*Y)*C);
    ring_right: assert (Y*(X*C) == (Y*X)*C);
    ring_plus:  assert ((X + C)*Y == X*Y + C*Y);
    ring_minus: assert ((-X - 1'b1)*Y == -(X*Y) - Y);
    ring_next:  assert ((X + 1'b1)*Y == X*Y + Y);
    ring_neg:   assert ((-X)*Y == -(X*Y));
    ring_four:  assert ((X + X + X + X + C)*Y == X*Y + X*Y + X*Y + X*Y + C*Y);
  end
endmodule

module mul_digit #(parameter W = 304, B = 70) (   // a digit of the quotient times the divisor
  input logic signed [3:0]   q,
  input logic [B+3:0]        D,
  input logic signed [B+8:0] qD
);
  logic signed [W-1:0] qx, Dx, qDx;
  assign qx  = q;
  assign Dx  = D;
  assign qDx = qD;
  for (genvar v = -2; v <= 2; v++) begin : digit_is
    always_comb if (q == v & qD == v*$signed((B+9)'(D))) scale_mult: assert (qx*Dx == qDx);
  end
endmodule

module eqn_digit #(parameter W = 304) (            // one digit of a cycle: X - 4*A is the partial remainder, A the digits so far times D, Q this digit times D
  input logic [W-1:0] X, A, Q
);
  always_comb chain_sum: assert (4*(X - 4*A) - 4*Q == 4*X - 4*(4*A + Q));
endmodule

module eqn_step #(parameter W = 304, K = 0) (     // the equation of idiv_equiv.sv over cycle K, with any numbers for the products
  input  logic [W-1:0] Sum, UD, StepD,
  output logic [W-1:0] Left, Right
);
  assign Left  = ((256*Sum - 4*StepD) << (64 - 8*K)) + ((UD + (StepD << (64 - 8*K))) << 2);
  assign Right = (Sum << (72 - 8*K)) + (UD << 2);
  always_comb linear: assert (Left == Right);
endmodule

module mul_power #(parameter W = 304) (           // X * 2^K is a shift
  input logic [W-1:0] X,
  input logic [6:0]   K
);
  logic [W-1:0] Power;
  assign Power = W'(1) << K;
  always_comb if (K <= 72) power_thm: assert (X*Power == X << K);
endmodule

module div_def #(parameter N = 64, T = 304) (     // what / and % mean
  input logic [N-1:0] A, B
);
  logic [N-1:0] Quot, Rem;
  assign Quot = A / B;
  assign Rem  = A % B;
  always_comb if (B != 0) def_div: assert (T'(A) == T'(Quot)*T'(B) + T'(Rem) & Rem < B);
endmodule

module quot_rem #(parameter N = 64, G = 76, FIXED = 0) (   // FIXED: Q is a constant, so the cover is left out
  input  logic [N-1:0]        A, B, R,
  input  logic signed [G-1:0] Q
);
  localparam T = 304;
  logic signed [T-1:0] Qx, Bx, Qt, QB, QtB, d, e, ex, exB;
  logic Holds;
  assign Qx  = Q;
  assign Bx  = B;
  assign Qt  = $unsigned(def.Quot);
  assign QB  = Qx * Bx;
  assign QtB = Qt * Bx;
  assign d   = Qx - Qt;                           // 0, as the steps show
  assign e   = d[T-1] ? -T'(1) - d : d - T'(1);   // |d| - 1
  assign ex  = $unsigned(e[G+2:0]);               // the same, because d is small
  assign exB = ex * Bx;                           // cannot overflow, so it is not negative
  assign Holds = B != 0 & R < B & T'(A) == QB + T'(R);
  div_def #(N, T) def(.A, .B);
  mul_facts #(T) sum(.X(Qt), .C(d), .Y(Bx));
  mul_facts #(T) one(.X(e), .C('0), .Y(Bx));
  always_comb begin
    u0_mult: assert (QtB[T-1:2*N] == 0);
    u1_def: assert (B == 0 | T'(A) == QtB + T'(def.Rem));
    if (d != 0) u2_small: assert (e == ex);
    u3_mult: assert (exB[T-1:N+G+3] == 0);
    if (Holds) unique_result: assert (~Q[G-1] & Q[G-2:0] == (G-1)'(def.Quot) & R == def.Rem);
  end
  if (!FIXED) begin : covers
    always_comb cov_unique: cover (Holds & Q == 100 & R == 5 & B == 7);
  end
endmodule

module idiv_final #(parameter N = 64, G = 76, B0 = 70) (
  input logic                 Holds,            // the hypotheses that idiv_equiv.sv proves; see h_ there
  input logic [N-1:0]         A, B,
  input logic [6:0]           M,
  input logic [3:0]           Cycles,
  input logic signed [G-1:0]  U,
  input logic [B0+3:0]        D, R,
  output logic signed [G-1:0] Q,
  output logic [N-1:0]        Rem
);
  localparam W = 304;
  logic signed [W-1:0] Ux, Dx, Qx, Bx, UD, QD, QB, Rx, Ax, Rs;
  logic [6:0] S;
  assign S   = 7'd72 - 7'(8*Cycles);
  assign Q   = U >>> S;
  assign Ux  = U;
  assign Qx  = Q;
  assign Dx  = D;
  assign Bx  = B;
  assign Rx  = R;
  assign Ax  = A;
  assign UD  = Ux * Dx;
  assign QD  = Qx * Dx;
  assign QB  = Qx * Bx;
  assign Rs  = R >> (M + 7);
  assign Rem = Rs[N-1:0];
  logic Hyp;            // written out, so that the lemma stands alone
  assign Hyp = Cycles >= 1 & Cycles <= 9 & M <= 63 & B != 0 & D == ((B0+4)'(B) << (M + 7)) & Dx == (Bx <<< (M + 7)) & R < D &
               Ux == (Qx <<< S) & (Rx <<< S) + UD == ((Ax <<< (M + 7)) <<< S);
  mul_facts #(W) moves(.X(Qx), .C(W'(1) << S), .Y(Dx));
  mul_power #(W) powers(.X(Qx), .K(S));
  mul_power #(W) powerqd(.X(QD), .K(S));
  mul_facts #(W) movem(.X(Bx), .C(W'(1) << (M + 7)), .Y(Qx));   // ring_right
  mul_power #(W) powerb(.X(Bx), .K(M + 7));
  mul_power #(W) powerqb(.X(QB), .K(M + 7));
  always_comb if (Hyp) begin
    f1_shift: assert (UD == (QD <<< S));
    f3_shift: assert (QD == (QB <<< (M + 7)));
    if (Holds) begin
      f2_cancel: assert (240'(Rx + QD) == 240'(Ax <<< (M + 7)));
      f4_cancel: assert (Rx == (Rs <<< (M + 7)) & 170'(Ax) == 170'(QB + Rs));
    end
  end
  quot_rem #(N, G) once(.A, .B, .R(Rem), .Q);
  logic signed [G+N+1:0] SmallQB;
  assign SmallQB = Q * $signed({1'b0, B});
  always_comb begin
    f5_small: assert (QB == W'(SmallQB));          // the product of the short numbers does not overflow
    if (Hyp & Holds) f6_rest: assert (Rs[W-1:N] == 0 & Rem < B);
    if (Hyp & Holds) f7_thm:  assert (~Q[G-1] & Q[G-2:0] == (G-1)'(once.def.Quot) & Rem == once.def.Rem);
    cov_final: cover (Hyp & Holds & Cycles == 1 & M == 61 & A == 100 & B == 7);
  end
endmodule
