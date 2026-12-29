///////////////////////////////////////////
// idiv_result.sv
//
// Purpose: The results of DIV, DIVU, REM, REMU and their W forms; idiv_sail.sv proves that they are those of the Sail model
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

module idiv_result (
  input  logic [1:0]  F,                // funct3[1:0]: remainder, unsigned
  input  logic        W,
  input  logic [63:0] A, B,
  output logic [63:0] Result
);
  logic [63:0] Ax, Bx, Quot, Rem, R;    // the W forms are done with 64-bit numbers too
  assign Ax = W ? {{32{A[31] & ~F[0]}}, A[31:0]} : A;
  assign Bx = W ? {{32{B[31] & ~F[0]}}, B[31:0]} : B;
  div_result #(64) quotient(.Signed(~F[0]), .A(Ax), .B(Bx), .Quot, .Rem);
  assign R = F[1] ? Rem : Quot;
  assign Result = W ? {{32{R[31]}}, R[31:0]} : R;
endmodule
