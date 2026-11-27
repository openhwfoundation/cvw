///////////////////////////////////////////
// vmerge.sv
//
// Written: Angela Zheng angela20061015@gmail.com
// Created: 27 Nov 2026
// Modified: 27 Nov 2026
//
// Purpose: RISC-V Vector Merge and Move Unit: vmerge and vmv.v with subword parallelism
//
// Documentation: RISC-V System on Chip Design Volume 2
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2021-26 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
//
////////////////////////////////////////////////////////////////////////////////////////////////

module vmerge import cvw::*; #(parameter cvw_t P) (
  input  logic [P.ELEN-1:0]   A,                  // vs1 data, rs1, or simm5
  input  logic [P.ELEN-1:0]   B,                  // vs2 data
  input  logic [7:0]          M,                  // v0 mask bits of the elements, element 0 in bit 0
  input  logic                vm,                 // vm = 1: vmv, every element takes A
  input  logic [2:0]          SEW,
  output logic [P.ELEN-1:0]   Y
);

  // *** written for ELEN = 64
  // *** .vxm/.vim and vmv.v.x/.v.i are correct only at SEW = ELEN until rs1/simm5 are replicated to every element

  logic [7:0] S;        // select bit of each element
  logic [7:0] ByteSel;  // select bit of the element each byte belongs to

  // Mask expander
  assign S = M | {8{vm}};

  always_comb
    case (SEW)
      3'b000:  ByteSel = S;                                                        // 8 elements
      3'b001:  ByteSel = {{2{S[3]}}, {2{S[2]}}, {2{S[1]}}, {2{S[0]}}};             // 4 elements
      3'b010:  ByteSel = {{4{S[1]}}, {4{S[0]}}};                                   // 2 elements
      default: ByteSel = {8{S[0]}};                                                // 64 (1xx is reserved)
    endcase

  // Merge stage of byte muxes, gathered into the result
  mux2 #(8) mergemux0(B[7:0],   A[7:0],   ByteSel[0], Y[7:0]);
  mux2 #(8) mergemux1(B[15:8],  A[15:8],  ByteSel[1], Y[15:8]);
  mux2 #(8) mergemux2(B[23:16], A[23:16], ByteSel[2], Y[23:16]);
  mux2 #(8) mergemux3(B[31:24], A[31:24], ByteSel[3], Y[31:24]);
  mux2 #(8) mergemux4(B[39:32], A[39:32], ByteSel[4], Y[39:32]);
  mux2 #(8) mergemux5(B[47:40], A[47:40], ByteSel[5], Y[47:40]);
  mux2 #(8) mergemux6(B[55:48], A[55:48], ByteSel[6], Y[55:48]);
  mux2 #(8) mergemux7(B[63:56], A[63:56], ByteSel[7], Y[63:56]);

endmodule
