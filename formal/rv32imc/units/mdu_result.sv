///////////////////////////////////////////
// mdu_result.sv
//
// Purpose: The results of the RV32M instructions, as functions of their operands
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// mdu.sh proves that src/mdu/mul.sv and src/mdu/div.sv give these values, and sail.sh that Sail's MUL, DIV and REM do.

module div_result #(parameter N = 32) (
  input  logic         Signed,
  input  logic [N-1:0] A, B,
  output logic [N-1:0] Quot, Rem
);
  // Divide the absolute values, then give the quotient the sign of A*B and the remainder the sign of A.
  // -2^31 / -1 needs no case of its own: the absolute quotient 2^31 is the right bit pattern.
  logic         NegA, NegB;
  logic [N-1:0] AbsA, AbsB, AbsQ, AbsR;
  assign NegA = Signed & A[N-1];
  assign NegB = Signed & B[N-1];
  assign AbsA = NegA ? -A : A;
  assign AbsB = NegB ? -B : B;
  assign AbsQ = AbsA / AbsB;
  assign AbsR = AbsA % AbsB;
  assign Quot = B == 0 ? '1 : (NegA ^ NegB) ? -AbsQ : AbsQ;
  assign Rem  = B == 0 ? A  : NegA ? -AbsR : AbsR;
endmodule

module mdu_result #(parameter N = 32) (
  input  logic [2:0]   F,              // funct3
  input  logic [N-1:0] A, B,
  output logic [N-1:0] Result
);
  logic [2*N-1:0] Product;
  logic [N-1:0]   Quot, Rem;
  mul_product #(N) product(.A, .B, .F, .Product);
  div_result #(N) quotient(.Signed(~F[0]), .A, .B, .Quot, .Rem);
  assign Result = F[2] ? (F[1] ? Rem : Quot) : (F[1:0] == 0) ? Product[N-1:0] : Product[2*N-1:N];
endmodule
