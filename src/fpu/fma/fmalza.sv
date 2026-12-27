///////////////////////////////////////////
// fmalza.sv
//
// Written:  Katherine Parry me@KatherineParry.com, David Harris David_Harris@hmc.edu 23 June 2021
// Modified:
//
// Purpose: FMA leading zero anticipator.
//
// Documentation: RISC-V System on Chip Design
//    See also [Schmookler & Nowka, Leading zero anticipation and detection, IEEE Sym. Computer Arithmetic, 2001]
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwfoundation/cvw
//
// Copyright (C) 2021-26 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

module fmalza #(WIDTH, NF) (
  input  logic [WIDTH-1:0]           A,   // addend
  input  logic [2*NF+1:0]            Pm,  // product
  input  logic                       sub, // subtraction
  output logic [$clog2(WIDTH+1)-1:0] SCnt // normalization shift count for the positive result
);

  logic [WIDTH:1]                     F;              // most significant bit of F indicates leading digit; column 0 is never needed
  logic [WIDTH-1:0]                   B;              // zero-extended product with same size as aligned A
  logic [WIDTH-1:0]                   P, G, K;        // propagate, generate, kill for each column
  logic [WIDTH-1:1]                   Pp1, Gm1, Km1;  // propagate from the column above, generate/kill from the column below

  assign B = {{(NF+2){1'b0}}, Pm, 2'b0};              // Zero extend product

  assign P = A ^ B;
  assign G = A & B;
  assign K = ~A & ~B;

  assign Pp1 = {sub, P[WIDTH-1:2]};                   // P_i+1, with the subtract flag above the most significant bit
  assign Gm1 = G[WIDTH-2:0];                          // G_i-1
  assign Km1 = K[WIDTH-2:0];                          // K_i-1

  // Apply function to determine Leading pattern
  //      - note: Schmookler01 uses the numbering system where 0 is the most significant bit
  assign F[WIDTH]     = ~sub & P[WIDTH-1];
  assign F[WIDTH-1:1] = (Pp1 & (G[WIDTH-1:1] & ~Km1 | K[WIDTH-1:1] & ~Gm1)) | (~Pp1 & (K[WIDTH-1:1] & ~Km1 | G[WIDTH-1:1] & ~Gm1));

  lzc #(WIDTH) lzc (.num(F), .ZeroCnt(SCnt));
endmodule
