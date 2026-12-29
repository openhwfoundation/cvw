///////////////////////////////////////////
// fround_spec.sv
//
// Purpose: fround and froundnx from their definition, in exact integer arithmetic.  Takes the place of the Sail text in single_equiv.sv
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// This is a transcription: Sail calls softfloat for these instructions.  The value is M * 2^-K; it is rounded to the integer N, and N is
// written as a floating-point number again.  src/fpu/fround.sv works with masks on the fraction instead.

module round_int #(parameter W, NE, NF) (
  input  logic [W-1:0] A,
  input  logic [2:0]   Frm,
  output logic [W-1:0] R,
  output logic         Invalid, Inexact
);
  localparam BIAS = 2**(NE-1) - 1;
  logic          Sign, Up;
  logic [NE-1:0] Exp;
  logic [NF-1:0] Frac;
  logic [NF+1:0] M, N, Rem, Half;
  int            E, K, Top;

  assign {Sign, Exp, Frac} = A;
  always_comb begin
    M = {1'b0, Exp != 0, Frac};
    E = Exp == 0 ? 1 - BIAS : int'(Exp) - BIAS;
    K = NF - E;                                   // fraction bits below the units place
    // more than NF+2 of them: below one quarter, which rounds as one quarter does
    if (K > NF + 2) begin K = 2; M = {{(NF+1){1'b0}}, M != 0}; end
    Rem  = K <= 0 ? '0 : M & ~({(NF+2){1'b1}} << K);
    Half = K <= 0 ? '0 : {{(NF+1){1'b0}}, 1'b1} << (K - 1);
    N    = K <= 0 ? '0 : M >> K;
    case (Frm)
      3'b000:  Up = Rem > Half | (Rem == Half & Rem != 0 & N[0]);
      3'b010:  Up = Sign & Rem != 0;
      3'b011:  Up = ~Sign & Rem != 0;
      3'b100:  Up = Rem >= Half & Rem != 0;
      default: Up = 1'b0;
    endcase
    N = N + {{(NF+1){1'b0}}, Up};
    Top = 0;
    for (int i = 0; i <= NF; i++) if (N[i]) Top = i;
    {Invalid, Inexact} = '0;
    if (Exp == '1 & Frac != 0) begin
      R = {1'b0, {(NE+1){1'b1}}, {(NF-1){1'b0}}};
      Invalid = ~Frac[NF-1];
    end else if (K <= 0) R = A;                   // already an integer, or infinity
    else begin
      Inexact = Rem != 0;
      if (N == 0) R = {Sign, {(W-1){1'b0}}};
      else        R = {Sign, NE'(Top + BIAS), NF'(N << (NF - Top))};
    end
  end
endmodule

module sail_state (
  input  logic Active, input logic [31:0] Instr, input logic [2:0] Frm, input logic [63:0] A, B, X, Mem,
  output logic Ok, FdWe, XdWe, StWe, output logic [63:0] FdVal, XdVal, StVal, output logic [4:0] Flags
);
  logic [63:0] RD;
  logic [31:0] RS;
  logic [15:0] RH;
  logic [2:0]  Rm, NV, NX;
  assign Rm = Instr[14:12] == 3'b111 ? Frm : Instr[14:12];
  round_int #(64, 11, 52) d(.A,                                                .Frm(Rm), .R(RD), .Invalid(NV[1]), .Inexact(NX[1]));
  round_int #(32, 8, 23)  s(.A(A[63:32] == '1 ? A[31:0] : 32'h7fc00000),        .Frm(Rm), .R(RS), .Invalid(NV[0]), .Inexact(NX[0]));
  round_int #(16, 5, 10)  h(.A(A[63:16] == '1 ? A[15:0] : 16'h7e00),            .Frm(Rm), .R(RH), .Invalid(NV[2]), .Inexact(NX[2]));
  // fround.fmt is 01000 fmt 00100 and froundnx.fmt is 01000 fmt 00101
  assign Ok = Instr[6:0] == 7'b1010011 & Instr[31:27] == 5'b01000 & Instr[24:21] == 4'b0010 & Instr[26:25] != 2'b11 & Rm < 3'd5;
  assign {FdWe, XdWe, StWe, XdVal, StVal} = {Ok, 1'b0, 1'b0, 64'b0, 64'b0};
  assign FdVal = Instr[26:25] == 2'b01 ? RD : Instr[26:25] == 2'b00 ? {32'hffffffff, RS} : {48'hffffffffffff, RH};
  assign Flags = {NV[Instr[26:25]], 3'b0, NX[Instr[26:25]] & Instr[20]};
endmodule
