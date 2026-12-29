///////////////////////////////////////////
// srt_stage.sv
//
// Purpose: Prove srt_step.sv for src/fpu/fdivsqrt/fdivsqrtstage4.sv with arbitrary inputs, except that it divides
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

module srt_stage (
  input logic [P.DIVb+3:0] D, WS, WC,
  input logic [P.DIVb:0]   U, UM,
  input logic [P.DIVb+1:0] C
);
  logic [P.DIVb+3:0] WSNext, WCNext;
  logic [P.DIVb:0]   UNext, UMNext;
  logic [P.DIVb+1:0] CNext;
  logic signed [3:0] q;
  fdivsqrtstage4 #(P) stage(.D, .DBar(~D), .D2(D << 1), .DBar2(~(D << 1)), .U, .UM, .WS, .WC, .C, .SqrtE(1'b0),
                            .CNext, .UNext, .UMNext, .WSNext, .WCNext);
  srt_step #(P.DIVb) s(.D, .WS, .WC, .WSNext, .WCNext, .U, .UM, .UNext, .UMNext, .C, .CNext, .udigit(stage.udigit), .q);
  always_comb begin
    cov_minus2: cover (s.Norm & s.InRange & q == -2 & s.at[3].THERM == C & UM == U - 4*s.at[3].K & U[P.DIVb]);
    cov_edge:   cover (s.Norm & s.InRange & 3*s.W > 8*s.Dx - 3 & q == 2);
  end
endmodule
