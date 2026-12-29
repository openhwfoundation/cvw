///////////////////////////////////////////
// idiv_pre.sv
//
// Purpose: Prove idiv_start.sv for src/fpu/fdivsqrt/fdivsqrtpreproc.sv with arbitrary inputs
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

module idiv_pre (
  input logic                 clk, IFDivStartE, XZeroE, W64E,
  input logic [P.NF:0]        Xm, Ym,
  input logic [P.NE-1:0]      Xe, Ye,
  input logic [P.FMTBITS-1:0] FmtE,
  input logic [P.NE-2:0]      Bias,
  input logic [P.LOGFLEN-1:0] Nf,
  input logic [2:0]           Funct3E,
  input logic [P.XLEN-1:0]    ForwardedSrcAE, ForwardedSrcBE
);
  logic [P.DIVb+3:0] X;
  logic [P.DURLEN-1:0] CyclesE;
  logic ISpecialCaseE;
  fdivsqrtpreproc #(P) pre(.clk, .IFDivStartE, .Xm, .Ym, .Xe, .Ye, .FmtE, .Bias, .Nf, .SqrtE(1'b0), .XZeroE, .Funct3E, .UeM(), .X, .D(),
    .ForwardedSrcAE, .ForwardedSrcBE, .IntDivE(1'b1), .W64E, .ISpecialCaseE, .CyclesE, .IntNormShiftM(), .ALTBM(), .W64M(), .AsM(), .BsM(), .BZeroM(), .AM());
  idiv_start #(P.XLEN, P.DIVb) start(.Int(1'b1), .RemOp(Funct3E[1]), .BZero(pre.BZeroE), .ALTB(pre.ALTBE), .Special(ISpecialCaseE),
    .PosA(pre.intpreproc.PosA), .PosB(pre.intpreproc.PosB), .M(pre.mE), .NormShift(pre.intpipelineregs.IntNormShiftE), .Dnorm(pre.Dnorm), .X, .Cycles(CyclesE));
  always_comb begin
    cov_long:  cover (~ISpecialCaseE & CyclesE == 9);
    cov_short: cover (~ISpecialCaseE & CyclesE == 1 & ~Funct3E[0] & ForwardedSrcAE[63] & ~W64E);
    cov_less:  cover (~pre.BZeroE & ISpecialCaseE);
  end
endmodule
