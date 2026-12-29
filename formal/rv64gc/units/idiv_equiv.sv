///////////////////////////////////////////
// idiv_equiv.sv
//
// Purpose: Prove that src/fpu/fdivsqrt divides 64-bit and 32-bit integers, and when its result is ready
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

`include "config.vh"
import cvw::*;
`include "parameter-defs.vh"

// After c cycles, with W = WS + WC, X and D the aligned operands and U the digits so far as a whole number:
//    W * 2^(72-8c) + 4 * U * D = X * 2^72     and     -8D <= 3W <= 8D
// srt_step.sv gives one digit, idiv_start.sv the alignment, and idiv_final.sv the step from here to the quotient and remainder.

module idiv_equiv (
  input logic                 clk, reset, StallM, FlushE,
  input logic [P.FMTBITS-1:0] FmtE,
  input logic                 XsE, XInfE, YInfE, XZeroE, YZeroE, XNaNE, YNaNE,
  input logic [P.NF:0]        XmE, YmE,
  input logic [P.NE-1:0]      XeE, YeE,
  input logic [P.NE-2:0]      BiasE,
  input logic [P.LOGFLEN-1:0] NfE,
  input logic                 FDivStartE, SqrtE, SqrtM, IntDivE, W64E,
  input logic [P.XLEN-1:0]    ForwardedSrcAE, ForwardedSrcBE,
  input logic [2:0]           Funct3E, Funct3M
);
  localparam N = P.XLEN, B = P.DIVb, G = 76, W = 304;
  localparam logic [1:0] IDLE = 2'd0, BUSY = 2'd1, DONE = 2'd2;      // the states of fdivsqrtfsm

  logic         FDivBusyE, IFDivStartE;
  logic [N-1:0] FIntDivResultM;
  fdivsqrt #(P) dut(.clk, .reset, .FmtE, .XsE, .XmE, .YmE, .XeE, .YeE, .XInfE, .YInfE, .XZeroE, .YZeroE, .XNaNE, .YNaNE, .BiasE, .NfE,
    .FDivStartE, .IDivStartE(IntDivE), .StallM, .FlushE, .SqrtE, .SqrtM, .ForwardedSrcAE, .ForwardedSrcBE, .Funct3E, .Funct3M, .IntDivE, .W64E,
    .DivStickyM(), .FDivBusyE, .IFDivStartE, .FDivDoneE(), .UeM(), .UmM(), .FIntDivResultM);

  logic Started = 1'b0;
  always_ff @(posedge clk) Started <= 1'b1;
  always_comb if (~Started) start_in_reset: assume (reset);           // the run starts in reset

  // what the latest division was given in its first cycle
  logic         Int = 1'b0, Ready = 1'b0, WS64;
  logic [1:0]   Op, state;
  logic [N-1:0] A, Bin;
  logic [6:0]   M;
  logic [3:0]   Cycles, c;                                            // c: the cycles done
  logic         Special, Less;
  logic [B+3:0] X;
  logic signed [G-1:0] U, UNext;
  assign state = dut.fdivsqrtfsm.state;
  // fctrl gives an integer division SqrtE = 0; idiv_fpu.sv proves this for the FPU
  always_comb if (IntDivE & IFDivStartE | Int & state == BUSY) no_sqrt: assume (~SqrtE);
  always_ff @(posedge clk) begin
    if (IFDivStartE) begin
      {Int, Op, WS64, A, Bin} <= {IntDivE, Funct3E[1:0], W64E, ForwardedSrcAE, ForwardedSrcBE};
      {M, Cycles, Special, Less, X, U, c} <= {dut.fdivsqrtpreproc.mE, dut.CyclesE, dut.ISpecialCaseE, dut.fdivsqrtpreproc.ALTBE, dut.X, G'(0), 4'd0};
    end else if (state == BUSY) {U, c} <= {UNext, c + 4'd1};
    if (reset)                      Ready <= 1'b0;
    else if (state == DONE)         Ready <= 1'b1;                    // stays until the next division starts
    else if (IFDivStartE)           Ready <= 1'b0;
  end

  // the operands as whole numbers
  logic         NegA, NegB;
  logic [N-1:0] Ax, Bx, PosA, PosB;
  assign Ax   = WS64 ? {{32{A[31] & ~Op[0]}}, A[31:0]} : A;
  assign Bx   = WS64 ? {{32{Bin[31] & ~Op[0]}}, Bin[31:0]} : Bin;
  assign NegA = Ax[N-1] & ~Op[0];
  assign NegB = Bx[N-1] & ~Op[0];
  assign PosA = NegA ? -Ax : Ax;
  assign PosB = NegB ? -Bx : Bx;

  idiv_start #(N, B) start(.Int(IntDivE & ~SqrtE), .RemOp(Funct3E[1]), .BZero(dut.fdivsqrtpreproc.BZeroE), .ALTB(dut.fdivsqrtpreproc.ALTBE), .Special(dut.ISpecialCaseE),
    .PosA(dut.fdivsqrtpreproc.intpreproc.PosA), .PosB(dut.fdivsqrtpreproc.intpreproc.PosB), .M(dut.fdivsqrtpreproc.mE),
    .NormShift(dut.fdivsqrtpreproc.intpipelineregs.IntNormShiftE), .Dnorm(dut.fdivsqrtpreproc.Dnorm), .X(dut.X), .Cycles(dut.CyclesE));

  // the four digits of a cycle
  logic signed [3:0] q[4];
  logic signed [B+8:0] qD[4];
  logic signed [10:0] Digits;
  for (genvar i = 0; i < 4; i++) begin : unit
    srt_step #(B) s(.D(dut.D), .WS(dut.fdivsqrtiter.WS[i]), .WC(dut.fdivsqrtiter.WC[i]), .WSNext(dut.fdivsqrtiter.WSNext[i]), .WCNext(dut.fdivsqrtiter.WCNext[i]),
      .U(dut.fdivsqrtiter.U[i]), .UM(dut.fdivsqrtiter.UM[i]), .UNext(dut.fdivsqrtiter.UNext[i]), .UMNext(dut.fdivsqrtiter.UMNext[i]),
      .C(dut.fdivsqrtiter.C[i]), .CNext(dut.fdivsqrtiter.C[i+1]), .udigit(dut.fdivsqrtiter.iterations[i].stage.fdivsqrtstage.udigit), .q(q[i]), .qD(qD[i]));
    mul_digit #(304, B) times(.q(q[i]), .D(dut.D), .qD(qD[i]));
  end
  assign Digits = 11'sd64*q[0] + 11'sd16*q[1] + 11'sd4*q[2] + 11'(q[3]);
  assign UNext  = U + (G'(Digits) <<< (7'd64 - 7'(8*c)));

  logic               Run, Live;             // Run: digits are being made or were made; Live: the captured values belong to the unit's registers
  logic signed [B+3:0] Sum;
  assign Sum  = dut.WS + dut.WC;
  assign Live = Started & Int & (state != IDLE | Ready);
  assign Run  = Live & ~Special;

  always_comb if (Started & ~reset) begin
    ctl_state: assert (state != 2'd3 & (state != BUSY | ~Ready) & (~Int | state != BUSY | ~Special));
    if (Live) begin
      ctl_flags: assert (dut.AsM == NegA & dut.BsM == NegB & dut.BZeroM == (Bx == 0) & dut.ALTBM == Less & dut.W64M == WS64 & dut.AM == Ax &
                         Special == (Bx == 0 | Less) & (Bx == 0 | ~Less | PosA < PosB));
      if (~Special) begin
        ctl_align: assert (M <= 63 & Cycles >= 1 & Cycles <= 9 & X[B+3:B+1] == 0 & 152'(dut.D) == (152'(PosB) << (M + 7)) & dut.D[B+3:B] == 1 &
                           dut.IntNormShiftM == (Op[1] ? 7'(M + 7) : 7'(72 - 8*Cycles)) & (152'(X) << (8*Cycles)) == (152'(PosA) << (M + 9)));
        if (state == BUSY) ctl_step: assert (dut.fdivsqrtfsm.step == Cycles - c & c < Cycles);
        else               inv_end:  assert (c >= 1 & (c == Cycles | c < Cycles & Sum == 0));
      end
    end
  end
  always_comb if (Started & ~reset & Run) begin
    inv_range: assert (3*(B+9)'(Sum) <= 8*$signed((B+9)'(dut.D)) & -8*$signed((B+9)'(dut.D)) <= 3*(B+9)'(Sum) & (c != 0 | dut.WC == 0 & dut.WS == X));
    inv_low:   assert (c == 0 | dut.WS[1:0] == 0 & dut.WC[1:0] == 0);
    inv_uhigh: assert (c != 0 | U == 0);
  end
  for (genvar k = 0; k <= 9; k++) begin : at
    localparam logic [B:0] UNIT = (B+3)'(1) << (72 - 8*k);         // the weight of the last digit; at k = 0 it does not fit and is not used
    always_comb if (Started & ~reset & Run & c == k) begin
      inv_c: assert (dut.FirstC == ~({(B+2){1'b1}} >> (8*k)));
      inv_u: assert (dut.FirstU == U[B:0] & (U & (G'(1) << (72 - 8*k)) - 1'b1) == 0 & dut.FirstUM == (k == 0 ? {1'b1, {B{1'b0}}} : dut.FirstU - UNIT));
      inv_usize: assert (U <= $signed(G'(3) <<< B) - (G'(1) <<< (72 - 8*k)) & -$signed(G'(3) <<< B) + (G'(1) <<< (72 - 8*k)) <= U | k == 0);
    end
  end

  // the equation
  logic signed [W-1:0] Dx, UD, NextUD, StepD, Wx, Xx, SumNextx;
  assign Dx       = dut.D;
  assign UD       = W'(U) * Dx;
  assign NextUD   = W'(UNext) * Dx;
  assign StepD    = W'(Digits) * Dx;
  assign Wx       = Sum;
  assign Xx       = X;
  logic Eqn;
  assign Eqn = (Wx <<< (7'd72 - 7'(8*c))) + (UD <<< 2) == (Xx <<< 72);
  // Digits = 4*(4*(4*q0 + q1) + q2) + q3
  logic signed [W-1:0] Part1, Part2;
  assign Part1 = 4*W'(q[0]) + W'(q[1]);
  assign Part2 = 4*Part1 + W'(q[2]);
  mul_facts #(W) digits1(.X(W'(q[0])), .C(W'(q[1])), .Y(Dx));
  mul_facts #(W) digits2(.X(Part1), .C(W'(q[2])), .Y(Dx));
  mul_facts #(W) digits3(.X(Part2), .C(W'(q[3])), .Y(Dx));
  mul_facts #(W) add(.X(W'(U)), .C(W'(Digits) <<< (7'd64 - 7'(8*c))), .Y(Dx));
  mul_facts #(W) move(.X(W'(Digits)), .C(W'(1) << (7'd64 - 7'(8*c))), .Y(Dx));
  mul_power #(W) power1(.X(W'(Digits)), .K(7'd64 - 7'(8*c)));
  mul_power #(W) power2(.X(StepD), .K(7'd64 - 7'(8*c)));
  assign SumNextx = $signed(dut.fdivsqrtiter.WS[4] + dut.fdivsqrtiter.WC[4]);
  logic signed [W-1:0] S[5], QD[4], Acc[5];                           // the partial remainder before and after each digit; the digits so far times D
  assign Acc[0] = '0;
  for (genvar i = 0; i < 5; i++) assign S[i] = $signed(dut.fdivsqrtiter.WS[i] + dut.fdivsqrtiter.WC[i]);
  for (genvar i = 0; i < 4; i++) begin : each
    assign QD[i] = qD[i];
    always_comb if (Started & ~reset & Run & state == BUSY) begin
      dig1_range: assert (unit[i].s.Norm & unit[i].s.InRange & unit[i].s.WNext == 4*(unit[i].s.W - qD[i]));
      dig2_wide:  assert (S[i+1] == 4*S[i] - 4*QD[i]);
      if (S[i] == (Wx <<< (2*i)) - 4*Acc[i]) dig3_same: assert (S[i+1] == (Wx <<< (2*i + 2)) - 4*Acc[i+1]);
    end
    assign Acc[i+1] = 4*Acc[i] + QD[i];
    eqn_digit #(W) chain(.X(Wx <<< (2*i)), .A(Acc[i]), .Q(QD[i]));
  end
  always_comb if (Started & ~reset & Run) begin
    if (state == BUSY) begin
      eq1_digits: assert (StepD == Acc[4]);
      eq2_small:  assert (W'(UNext) == W'(U) + (W'(Digits) <<< (7'd64 - 7'(8*c))));
      eq3_next:   assert (NextUD == UD + (StepD <<< (7'd64 - 7'(8*c))));
      eq4_chain:  assert (SumNextx == 256*Wx - 4*StepD);
    end
    if (c == 0) eq0_zero: assert (UD == 0);
    eqn_sum: assert (Eqn);
  end
  for (genvar k = 0; k <= 8; k++) begin : cycle
    logic [W-1:0] Left, Right;
    eqn_step #(W, k) step(.Sum(Wx), .UD(UD), .StepD(StepD), .Left, .Right);
    always_comb if (Started & ~reset & Run & state == BUSY & c == k) begin
      stp1_shift: assert (NextUD == UD + (StepD <<< (64 - 8*k)));
      stp2_left:  assert ((SumNextx <<< (64 - 8*k)) + (NextUD <<< 2) == Left);
      if (Eqn) begin
        stp3_right: assert (Right == (Xx <<< 72));
        eq5_next:   assert ((SumNextx <<< (64 - 8*k)) + (NextUD <<< 2) == (Xx <<< 72));
      end
    end
  end

  // The end: R is the remainder and Uq the quotient, both aligned
  logic                Neg, End;
  logic signed [G-1:0] Uq, Q;
  logic [B+3:0]        R;
  logic [N-1:0]        Rem;
  assign End = Started & ~reset & Run & state != BUSY;
  assign Neg = Sum[B+3];
  assign Uq  = Neg ? U - (G'(1) <<< (7'd72 - 7'(8*c))) : U;
  assign R   = $unsigned(Sum >>> 2) + (Neg ? dut.D : '0);
  logic signed [G+B+4:0] SmallUD;                                     // U * D is small, so that nothing is lost when the equation is divided by 4
  assign SmallUD = U * $signed({1'b0, dut.D});
  mul_facts #(W) last(.X(W'(U)), .C(-(W'(1) << (7'd72 - 7'(8*c)))), .Y(Dx));
  mul_facts #(W) lastm(.X(W'(1) << (7'd72 - 7'(8*c))), .C('0), .Y(Dx));
  mul_power #(W) power3(.X(Dx), .K(7'd72 - 7'(8*c)));
  idiv_final #(N, G, B) final_step(.Holds(End), .A(PosA), .B(PosB), .M, .Cycles, .U(Uq), .D(dut.D), .R, .Q, .Rem);
  // Uq < 2^(B+1), so that the RTL's register has all of it: otherwise Uq * D is more than X * 2^70
  logic signed [W-1:0] Over, OverD;
  logic [W-1:0]        OverU;
  assign Over  = W'(Uq) - (W'(1) <<< (B+1));
  assign OverU = $unsigned(Over[G-1:0]);
  assign OverD = OverU * Dx;
  mul_facts #(W) over(.X(OverU), .C(W'(1) << (B+1)), .Y(Dx));
  mul_power #(W) power4(.X(Dx), .K(7'(B+1)));
  quot_rem #(N, G, 1) less(.A(PosA), .B(PosB), .R(PosA), .Q('0));      // PosA < PosB
  always_comb if (End) begin
    end0_small: assert (UD == W'(SmallUD));
    end1_rest:  assert (R < dut.D & (~Neg | c == Cycles));
    end2_u:     assert (W'(Uq)*Dx == UD - (Neg ? (Dx <<< (7'd72 - 7'(8*c))) : '0));
    end3_low:   assert (W'(Uq) == (W'(Q) <<< (7'd72 - 7'(8*Cycles))));
    end4_hyp:   assert (final_step.Hyp & (((W'(PosA) << (M + 7)) << (7'd72 - 7'(8*Cycles))) == Xx <<< 70));
    end5_mult:  assert (OverD[W-1:150] == 0);
    end6_size:  assert (~Uq[G-1] & Uq[G-2:B+1] == 0);
    end7_unit:  assert ((Op[1] ? Rem : Q[N-1:0]) == dut.fdivsqrtpostproc.intpostproc.PreResultShiftedM[N-1:0] | dut.fdivsqrtpostproc.RemOpM != Op[1]);
  end

  logic [N-1:0] Result;
  idiv_result result(.F(Op), .W(WS64), .A, .B(Bin), .Result);
  logic BusyQ = 1'b0, DropQ;
  always_ff @(posedge clk) {BusyQ, DropQ} <= {FDivBusyE & ~reset, reset | FlushE & ~StallM};
  always_comb if (Started & ~reset) begin
    // ../coreall promises that Funct3M is the Funct3E of the first cycle when it uses the result
    if (Int & (Ready | state == DONE) & Funct3M[1] == Op[1]) thm_result: assert (FIntDivResultM == Result);
    if (IntDivE & state == IDLE & ~StallM) time_starts: assert (FDivBusyE & IFDivStartE);
    if (Int & BusyQ & ~DropQ & ~FDivBusyE) time_ends:   assert (state == DONE);               // busy ends only with the result
    if (Int & state == BUSY & ~Ready)      time_busy:   assert (c < P.FPDUR);                 // at most FPDUR more busy cycles
    if (BusyQ & DropQ)                     time_drops:  assert (state == IDLE & ~Ready);      // a flush abandons it, and the next one can start
    time_idle: assert (FDivBusyE == (state == BUSY | IFDivStartE));
    cov_quot:     cover (Ready & Int & ~Special & c == 3 & Cycles == 3 & Neg & ~Op[1] & NegA);
    cov_early:    cover (Ready & Int & ~Special & c < Cycles);
    cov_longest:  cover (state == DONE & Int & c == 9);
    cov_overflow: cover (Ready & Int & A == {1'b1, 63'b0} & Bin == '1 & ~Op[0] & ~WS64);
    cov_zero:     cover (Ready & Int & Bin == 0 & Op[1] & WS64);
    cov_less:     cover (Ready & Int & Less & Bin != 0);
    cov_after:    cover (Ready & Int & state == IDLE & c == 2 & ~IntDivE);
  end
endmodule
