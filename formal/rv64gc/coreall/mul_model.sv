///////////////////////////////////////////
// mul_model.sv
//
// Purpose: Takes the place of src/mdu/mul.sv: keeps the operands and returns an arbitrary product for them
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// The core proof shows that A, B and F are the specified operands when the result is used.
// That the RTL product is the right one for A, B and F is proved in ../units (mul.sh).

module mul #(parameter XLEN) (
  input  logic              clk, reset,
  input  logic              StallM, FlushM,
  input  logic [XLEN-1:0]   ForwardedSrcAE, ForwardedSrcBE,
  input  logic [2:0]        Funct3E,
  output logic [XLEN*2-1:0] ProdM);

  logic [XLEN-1:0]   A, B;
  logic [2:0]        F;
  logic [XLEN*2-1:0] AnyProd;
  logic              Flushed;          // mul.sv has cleared this product; the core proof shows that none is used then

  always_ff @(posedge clk)
    if (reset | ~StallM) {A, B, F, ProdM} <= {ForwardedSrcAE, ForwardedSrcBE, Funct3E, AnyProd};
  always_ff @(posedge clk) if (reset | ~StallM) Flushed <= reset | FlushM;

  any #(XLEN*2) anyprod(AnyProd);
endmodule
