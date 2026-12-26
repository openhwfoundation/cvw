///////////////////////////////////////////
// fcmp.sv
//
// Written:  Katherine Parry me@KatherineParry.com 2 July 2021
// Modified: David Harris, Vikram Krishna, Noah Limpert
//
// Purpose: Floating-point compare, min, and max.
//
// Documentation: RISC-V System on Chip Design
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwfoundation/cvw
//
// Copyright (C) 2021-26 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// OpCtrl values
//    110   min
//    101   max
//    010   equal
//    001   less than
//    011   less than or equal

module fcmp import cvw::*; #(parameter cvw_t P) (
  input  logic [P.FMTBITS-1:0]   Fmt,           // format of fp number
  input  logic [2:0]             OpCtrl,        // see above table
  input  logic                   Zfa,           // Zfa variants: fminm, fmaxm, fleq, fltq
  input  logic                   Xs, Ys,        // input signs
  input  logic [P.NE-1:0]        Xe, Ye,        // input exponents
  input  logic [P.NF:0]          Xm, Ym,        // input mantissa
  input  logic                   XZero, YZero,  // is zero
  input  logic                   XNaN, YNaN,    // is NaN
  input  logic                   XSNaN, YSNaN,  // is signaling NaN
  input  logic [P.FLEN-1:0]      X, Y,          // original inputs (before unpacker)
  output logic                   CmpNV,         // invalid flag
  output logic [P.FLEN-1:0]      CmpFpRes,      // compare floating-point result
  output logic [P.XLEN-1:0]      CmpIntRes      // compare integer result
);

  logic LTabs, LT, EQ;          // is |X| < |Y|, X < Y, X = Y
  logic [P.FLEN-1:0] NaNRes;    // NaN result
  logic NaNs;                   // sign of NaN result
  logic [P.NF-2:0] NaNm;        // payload of NaN result
  logic BothZero;               // are both inputs zero
  logic EitherNaN, EitherSNaN;  // are either input a (signaling) NaN

  assign LTabs = {1'b0, Xe, Xm} < {1'b0, Ye, Ym}; // unsigned comparison, treating FP as integers
  // X < Y: X negative and Y positive, both negative with |X| > |Y|, or both positive with |X| < |Y|
  assign LT = (Xs & ~Ys) | (Xs & Ys & ~LTabs & ~EQ) | (~Xs & ~Ys & LTabs); // signed comparison
  assign EQ = (X == Y);

  assign BothZero = XZero & YZero;
  assign EitherNaN = XNaN | YNaN;
  assign EitherSNaN = XSNaN | YSNaN;

  // flags
  //    Min/Max - if an input is a signaling NaN set invalid flag
  //    LT/LE - signaling - sets invalid if NaN input
  //    EQ - quiet - sets invalid if signaling NaN input
  always_comb begin
    casez (OpCtrl[2:0])
      3'b110: CmpNV = EitherSNaN; // min
      3'b101: CmpNV = EitherSNaN; // max
      3'b010: CmpNV = EitherSNaN; // equal
      3'b0?1: if (P.ZFA_SUPPORTED)
                CmpNV = Zfa ? EitherSNaN : EitherNaN; // fltq, fleq / flt, fle perform CompareQuietLess / CompareSignalingLess differing on when to set invalid
              else CmpNV = EitherNaN;                 // flt, fle
      3'b100: CmpNV = 1'b0;
      default: CmpNV = 1'b0; // Don't set any flags for non-compares
    endcase
  end

  // fmin/fmax of two NaNs returns a quiet NaN of the appropriate size
  // for IEEE, propagate the payload of X if it is a NaN, or else of Y
  // for RISC-V, return the canonical NaN
  if (P.IEEE754) assign {NaNs, NaNm} = XNaN ? {Xs, Xm[P.NF-2:0]} : {Ys, Ym[P.NF-2:0]};
  else           assign {NaNs, NaNm} = '0;

  // select the NaN result
  if (P.FPSIZES == 1)
    assign NaNRes = {NaNs, {P.NE{1'b1}}, 1'b1, NaNm};

  else if (P.FPSIZES == 2)
    assign NaNRes = Fmt ? {NaNs, {P.NE{1'b1}}, 1'b1, NaNm} : {{P.FLEN-P.LEN1{1'b1}}, NaNs, {P.NE1{1'b1}}, 1'b1, NaNm[P.NF-2:P.NF-P.NF1]};

  else if (P.FPSIZES == 3)
    always_comb
      case (Fmt)
        P.FMT:   NaNRes = {NaNs, {P.NE{1'b1}}, 1'b1, NaNm};
        P.FMT1:  NaNRes = {{P.FLEN-P.LEN1{1'b1}}, NaNs, {P.NE1{1'b1}}, 1'b1, NaNm[P.NF-2:P.NF-P.NF1]};
        P.FMT2:  NaNRes = {{P.FLEN-P.LEN2{1'b1}}, NaNs, {P.NE2{1'b1}}, 1'b1, NaNm[P.NF-2:P.NF-P.NF2]};
        default: NaNRes = {P.FLEN{1'bx}};
      endcase

  else if (P.FPSIZES == 4)
    always_comb
      case (Fmt)
        P.Q_FMT: NaNRes = {NaNs, {P.NE{1'b1}}, 1'b1, NaNm};
        P.D_FMT: NaNRes = {{P.FLEN-P.D_LEN{1'b1}}, NaNs, {P.D_NE{1'b1}}, 1'b1, NaNm[P.NF-2:P.NF-P.D_NF]};
        P.S_FMT: NaNRes = {{P.FLEN-P.S_LEN{1'b1}}, NaNs, {P.S_NE{1'b1}}, 1'b1, NaNm[P.NF-2:P.NF-P.S_NF]};
        P.H_FMT: NaNRes = {{P.FLEN-P.H_LEN{1'b1}}, NaNs, {P.H_NE{1'b1}}, 1'b1, NaNm[P.NF-2:P.NF-P.H_NF]};
      endcase

  // Min/Max
  //    - outputs the min/max of X and Y
  //    - -0 < 0
  //    - if both are NaN return NaNRes (canonical NaN, or quiet X if P.IEEE754)
  //    - if one is a NaN output the non-NaN
  always_comb
    if (OpCtrl[0]) // MAX
      if (Zfa & P.ZFA_SUPPORTED) // fmaxm performs IEEE 754-2019 maximum, which produces NaN if either input is NaN
        if (XNaN | YNaN) CmpFpRes = NaNRes; // either input is NaN
          else
          if (LT) CmpFpRes = Y; // X < Y
          else    CmpFpRes = X; // X > Y
      else // fmax performs IEEE754 maxNumber that produces NaN if both inputs are NaN
        if (XNaN)
          if (YNaN)   CmpFpRes = NaNRes;   // X = NaN Y = NaN
          else        CmpFpRes = Y;        // X = NaN Y != NaN
          else
          if (YNaN)   CmpFpRes = X;        // X != NaN Y = NaN
            else // X,Y != NaN
                if (LT) CmpFpRes = Y;        // X < Y
                else    CmpFpRes = X;        // X > Y
    else  // MIN
      if (Zfa & P.ZFA_SUPPORTED) // fminm performs IEEE 754-2019 minimum, which produces NaN if either input is NaN
        if (XNaN | YNaN) CmpFpRes = NaNRes; // either input is NaN
          else
          if (LT) CmpFpRes = X; // X < Y
          else    CmpFpRes = Y; // X > Y
      else // fmin performs IEEE754 minNumber that produces NaN if both inputs are NaN
        if (XNaN)
          if (YNaN)   CmpFpRes = NaNRes;   // X = NaN Y = NaN
          else        CmpFpRes = Y;        // X = NaN Y != NaN
          else
          if (YNaN)   CmpFpRes = X;        // X != NaN Y = NaN
            else // X,Y != NaN
                if (LT) CmpFpRes = X;        // X < Y
                else    CmpFpRes = Y;        // X > Y

  // LT/LE/EQ
  //    - -0 = 0
  //    - inf = inf and -inf = -inf
  //    - return 0 if comparison with NaN (unordered)
  //    - OpCtrl[1] accepts equal (feq, fle) and OpCtrl[0] accepts less than (flt, fle)
  assign CmpIntRes = {(P.XLEN-1)'(0), (((EQ | BothZero) & OpCtrl[1]) | (LT & OpCtrl[0] & ~BothZero)) & ~EitherNaN};
endmodule
