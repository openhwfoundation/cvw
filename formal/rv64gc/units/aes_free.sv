///////////////////////////////////////////
// aes_free.sv
//
// Purpose: Prove which inputs of src/ieu/kmu/zknde64.sv do not matter for a select code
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

module aes_free (
  input logic [63:0] A, B1, B2,
  input logic [3:0]  round1, round2, Select
);
  logic [63:0] Result1, Result2;
  zknde64 #(P) one(.A, .B(B1), .round(round1), .ZKNSelect(Select), .ZKNDEResult(Result1));
  zknde64 #(P) two(.A, .B(B2), .round(round2), .ZKNSelect(Select), .ZKNDEResult(Result2));
  always_comb begin
    if (Select == 4'b1000)                                                                   free_im:    assert (Result1 == Result2);    // aes64im: B, round
    if (Select == 4'b0010 & round1 == round2)                                                free_ks1i:  assert (Result1 == Result2);    // aes64ks1i: B
    if (Select inside {4'b0000, 4'b0100, 4'b0001, 4'b0101, 4'b0011} & B1 == B2)              free_round: assert (Result1 == Result2);    // the others: round
    cov_differ: cover (Select == 4'b0010 & round1 != round2 & Result1 != Result2);
  end
endmodule
