///////////////////////////////////////////
// vmerge.sv
//
// Written: Angela Zheng angela20061015@gmail.com
// Created: 27 Nov 2026
// Modified: 1 Dec 2026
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
  input  logic [P.ELEN/8-1:0] M,                  // v0 mask bits of the elements, element 0 in bit 0
  input  logic                vm,                 // vm = 1: vmv, every element takes A
  input  logic [2:0]          SEW,
  output logic [P.ELEN-1:0]   Ymerge
);

  // vmerge writes each element of vd from vs1 where the element's mask bit in v0 is 1, and from vs2 where it is 0.
  // vmv copies vs1 to every element of vd.  vmv shares vmerge's encoding with vm = 1, so this unit executes it as a
  // merge whose select is always 1.
  //
  // The unit handles one ELEN-wide lane of SEW = 8, 16, 32 or 64 elements in two steps:
  // 1. The mask expander ORs each element's mask bit with vm, then gives every byte the select bit of the element it
  // belongs to.
  // 2. Each byte of output Ymerge takes the byte of A where its select bit is 1 and the byte of B where it is 0.

  // *** Add to shared config file ELEN_BYTES = P.ELEN/8
  localparam BYTES = P.ELEN/8;

  logic [BYTES-1:0] S;        // select bit of each element
  logic [BYTES-1:0] ByteSel;  // select bit of the element each byte belongs to

  // Mask expander
  assign S = M | {BYTES{vm}};

  genvar i;
  for (i = 0; i < BYTES; i++) begin : bytemux
    always_comb
      case (SEW)
        3'b000:  ByteSel[i] = S[i];     // SEW 8: 1 byte per element
        3'b001:  ByteSel[i] = S[i/2];   // SEW 16: 2 bytes per element
        3'b010:  ByteSel[i] = S[i/4];   // SEW 32: 4 bytes per element
        default: ByteSel[i] = S[i/8];   // SEW 64: 8 bytes per element (1xx is reserved)
      endcase
    mux2 #(8) mergemux(B[8*i +: 8], A[8*i +: 8], ByteSel[i], Ymerge[8*i +: 8]);
  end

endmodule
