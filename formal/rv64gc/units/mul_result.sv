///////////////////////////////////////////
// mul_result.sv
//
// Purpose: The part of the product that each RV64 multiplication writes
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

module mul_result (
  input  logic [2:0]   F,               // funct3
  input  logic         W,               // MULW
  input  logic [127:0] ProdM,
  output logic [63:0]  Result
);
  assign Result = W ? {{32{ProdM[31]}}, ProdM[31:0]} : F[1:0] == 0 ? ProdM[63:0] : ProdM[127:64];
endmodule
