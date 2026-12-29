///////////////////////////////////////////
// srt_step.sv
//
// Purpose: What one radix-4 step of src/fpu/fdivsqrt does to the residual and to the quotient, for division
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// The inputs are the signals of one fdivsqrtstage4.  srt_stage.sv proves the assertions for that module with arbitrary inputs, and
// idiv_equiv.sv then assumes them for the four stages of the divider.
// W = WS + WC is the residual and D the divisor, both with 70 fraction bits.  Digit j of the quotient has the weight 2^(70-2j).

module srt_step #(parameter B = 70) (
  input  logic [B+3:0] D, WS, WC, WSNext, WCNext,
  input  logic [B:0]   U, UM, UNext, UMNext,
  input  logic [B+1:0] C, CNext,
  input  logic [3:0]   udigit,
  output logic signed [3:0] q,         // the digit
  output logic signed [B+8:0] qD       // q * D
);
  logic signed [B+8:0] W, WNext, Dx;
  logic signed [B+3:0] Sum, SumNext;
  logic Norm, InRange;
  assign Sum     = WS + WC;
  assign SumNext = WSNext + WCNext;
  assign W       = Sum;
  assign WNext   = SumNext;
  assign Dx      = {5'b0, D};
  assign Norm    = D[B+3:B] == 4'b0001;                   // 1 <= D < 2
  assign InRange = 3*W <= 8*Dx & -8*Dx <= 3*W;            // what the digits to come can still make good
  always_comb
    case (udigit)
      4'b1000: begin q = 4'sd2;  qD = 2*Dx;  end
      4'b0100: begin q = 4'sd1;  qD = Dx;    end
      4'b0010: begin q = -4'sd1; qD = -Dx;   end
      4'b0001: begin q = -4'sd2; qD = -2*Dx; end
      default: begin q = 4'sd0;  qD = '0;    end
    endcase

  // The digit is chosen from an estimate of W in units of 1/8, which is too low by less than 3/16
  logic signed [7:0] Est8;
  logic signed [6:0] Est;
  logic signed [B+8:0] EstW;
  assign Est8 = WS[B+3:B-4] + WC[B+3:B-4];
  assign Est  = Est8[7:1];
  assign EstW = Est;

  always_comb begin
    digit: assert (udigit inside {4'b1000, 4'b0100, 4'b0010, 4'b0001, 4'b0000});
    if (Norm & InRange) begin
      est_range: assert ((EstW <<< (B-3)) <= W & W < ((EstW <<< (B-3)) + (79'sd3 <<< (B-4))));
      sel_range: assert (12*(W - qD) <= 8*Dx & -8*Dx <= 12*(W - qD));
      thm_step:  assert (WNext == 4*(W - qD));
      thm_range: assert (3*WNext <= 8*Dx & -8*Dx <= 3*WNext);
      if (~Sum[B+3]) thm_first: assert (~q[3]);           // no negative digit while W is not negative
    end
    thm_low: assert (WSNext[1:0] == 0 & WCNext[1:0] == 0);
  end

  // The quotient so far is U, and UM is one unit of the last digit less.  C has two more ones after each digit.
  // At digit 0, U is 0 and UM is -1; that is enough because digit 0 is not negative.
  for (genvar j = 0; j < (B+2)/2; j++) begin : at
    localparam logic [B+1:0] THERM = ~({(B+2){1'b1}} >> (2*j));
    localparam logic [B:0]   K     = (B+1)'(1) << (B - 2*j);
    always_comb if (C == THERM & udigit inside {4'b1000, 4'b0100, 4'b0010, 4'b0001, 4'b0000} & (U & (4*K - 1'b1)) == 0 &
                    (j == 0 ? U == 0 & UM == K & ~q[3] : UM == U - 4*K)) begin
      thm_u: assert (UNext == U + K*(B+1)'(q) & (UNext & (K - 1'b1)) == 0);
      thm_um: assert (UMNext == UNext - K);
      thm_c: assert (CNext == ~({(B+2){1'b1}} >> (2*j + 2)));
    end
  end
endmodule
