///////////////////////////////////////////
// fma_any.sv
//
// Purpose: Takes the place of src/fpu/fma/fma.sv in the ADDMUL run of pipe.sh: the results are arbitrary.  pipe_equiv.sv adds that equal inputs give equal results
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

module fma import cvw::*; #(parameter cvw_t P) (
  input  logic                          Xs, Ys, Zs,
  input  logic [P.NE-1:0]               Xe, Ye, Ze,
  input  logic [P.NF:0]                 Xm, Ym, Zm,
  input  logic                          XZero, YZero, ZZero,
  input  logic [2:0]                    OpCtrl,
  output logic                          ASticky,
  output logic [P.FMALEN-1:0]           Sm,
  output logic                          InvA, As, Ps, Ss,
  output logic [P.NE+1:0]               Se,
  output logic [$clog2(P.FMALEN+1)-1:0] SCnt
);
  logic [3*(P.NE+P.NF+3)+2:0]                    In;
  logic [P.FMALEN+P.NE+$clog2(P.FMALEN+1)+6:0]   Out;
  assign In = {Xs, Ys, Zs, Xe, Ye, Ze, Xm, Ym, Zm, XZero, YZero, ZZero, OpCtrl};
  any #($bits(Out)) anyresult(Out);
  assign {ASticky, Sm, InvA, As, Ps, Ss, Se, SCnt} = Out;
endmodule
