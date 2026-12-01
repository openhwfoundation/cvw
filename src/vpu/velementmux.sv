///////////////////////////////////////////
// velementmux.sv
//
// Written: Sophie Khuu skhuu@g.hmc.edu
// Created: 29 Nov 2026
//
// Purpose: RISC-V Vector Element Mux for Gather and Compress
//
// Documentation: RISC-V System on Chip Design Volume 2
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2021-26 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

module velementmux import cvw::*; #(parameter cvw_t P) (
  input  logic [BLEN-1:0]           Beat,
  input  logic [OFFBITS-1:0]        ElementNumber,        // element num in a beat
  input  logic [1:0]                SEW,
  output logic [P.ELEN-1:0]         Element
);

  localparam BLEN    = P.VPU_INT_BLEN;
  localparam OFFBITS = $clog2(BLEN/8);          // bits of a byte offset within one beat

  logic [OFFBITS-1:0]               ByteOffset;  // byte in beat where the element starts
  logic [63:0]                      Select64;
  logic [31:0]                      Select32;
  logic [15:0]                      Select16;
  logic [7:0]                       Select8;

  always_comb // byte offset = element number*bytes per element
    case (SEW)
      2'b00:   ByteOffset = ElementNumber;
      2'b01:   ByteOffset = ElementNumber << 1; // *2 for sew 16
      2'b10:   ByteOffset = ElementNumber << 2; // *4 for sew 32
      default: ByteOffset = ElementNumber << 3; // *8 for sew 64
    endcase

// four layers of 2:1 muxes where each keeps the half that holds the element for a 128-bit beat (picked by one bit of the byte offset)
  mux2 #(64) mux64(Beat[63:0], Beat[127:64], ByteOffset[3], Select64);
  mux2 #(32) mux32(Select64[31:0], Select64[63:32], ByteOffset[2], Select32);
  mux2 #(16) mux16(Select32[15:0], Select32[31:16], ByteOffset[1], Select16);
  mux2 #(8)  mux8 (Select16[7:0],  Select16[15:8],  ByteOffset[0], Select8);

// SEW picks which layer holds the element
  mux4 #(P.ELEN) sewmux(P.ELEN'(Select8), P.ELEN'(Select16), P.ELEN'(Select32), Select64, SEW, Element);

endmodule
