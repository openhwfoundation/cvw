///////////////////////////////////////////
// mul_product.sv
//
// Purpose: The double-width product that src/mdu/mul.sv is proved to give
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

module mul_product #(parameter XLEN = 32) (
  input  logic [XLEN-1:0]   A, B,
  input  logic [2:0]        F,          // funct3; 1xx is not a multiplication
  output logic [2*XLEN-1:0] Product
);
  logic SignedA, SignedB;
  assign SignedA = F == 3'b001 | F == 3'b010;
  assign SignedB = F == 3'b001;
  assign Product = {{XLEN{SignedA & A[XLEN-1]}}, A} * {{XLEN{SignedB & B[XLEN-1]}}, B};
endmodule
