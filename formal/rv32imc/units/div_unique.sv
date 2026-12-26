///////////////////////////////////////////
// div_unique.sv
//
// Purpose: A quotient and remainder that satisfy A = Q*B + R with R < B are the ones that division gives
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// Proved here for all 32-bit values.  div_ghost.sv then assumes it for its own registers.
// The solver reads / and % as division of unsigned integers, rounded down.

module div_unique #(parameter N = 32) (
  input logic [N-1:0] A, B, Q, R
);
  logic Holds;
  assign Holds = B != 0 & (2*N)'(A) == (2*N)'(Q)*(2*N)'(B) + (2*N)'(R) & R < B;
  always_comb begin
    if (Holds) unique_result: assert (Q == A / B & R == A % B);
    cov_unique: cover (Holds & Q == 100 & R == 5 & B == 7);
  end
endmodule
