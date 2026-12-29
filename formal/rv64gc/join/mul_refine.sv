///////////////////////////////////////////
// mul_refine.sv
//
// Purpose: proof that mul.sv does nothing that mul_model.sv of the core proof does not allow
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// mul_only is the core's mul_model.sv under another name.  Its new product is free, and the harness chooses the one that the RTL loads.
// So the theorem says that the RTL gives a new product only when the model may.  That it is the right product is step4_thm of ../units.

module mul_refine (
  input logic        clk, reset, StallM, FlushM,
  input logic [63:0] A, B,
  input logic [2:0]  F
);
  logic [127:0] ProdM, ModelProdM, ProdQ, Next;
  mul      #(64) dut  (.clk, .reset, .StallM, .FlushM, .ForwardedSrcAE(A), .ForwardedSrcBE(B), .Funct3E(F), .ProdM);
  mul_only #(64) model(.clk, .reset, .StallM, .FlushM, .ForwardedSrcAE(A), .ForwardedSrcBE(B), .Funct3E(F), .ProdM(ModelProdM));

  logic         Started = 1'b0, Held = 1'b0;
  always_ff @(posedge clk) begin
    Started <= Started | reset;
    Held    <= StallM & ~reset & ProdM != 0;
    ProdQ   <= ProdM;
  end
  assign Next = reset | FlushM ? '0 : dut.PP1E + dut.PP2E + dut.PP3E + dut.PP4E;
  always_comb begin
    first_reset:  assume (reset | Started);
    pick_product: assume (model.AnyProd == Next);
    if (Started) thm_product: assert (ProdM == ModelProdM);
    cov_waits: cover (Started & Held & ~reset & StallM & ProdM == ProdQ & A * B != ProdM[63:0]);    // a product waits while E has another one
  end
endmodule
