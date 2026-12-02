///////////////////////////////////////////
// vreaddatamux.sv
//
// Written: eoinoconnell04@gmail.com
// Created: 28 November 2026
// Modified: 28 November 2026
//
// Purpose: vector load data alignment. The LSU's subwordread returns the loaded element right-justified;
//          this copies it into every element position of the vd beat. The byte mask sent with the beat
//          picks the copy in the element's own position, so the beat index is not needed here.
//
// Documentation: RISC-V System on Chip Design Volume 2
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2021-26 Harvey Mudd College & Oklahoma State University & Skyworks Solutions Inc.
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
//
// Licensed under the Solderpad Hardware License v 2.1 (the “License”); you may not use this file
// except in compliance with the License, or, at your option, the Apache License version 2.0. You
// may obtain a copy of the License at
//
// https://solderpad.org/licenses/SHL-2.1/
//
// Unless required by applicable law or agreed to in writing, any work distributed under the
// License is distributed on an “AS IS” BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND,
// either express or implied. See the License for the specific language governing permissions
// and limitations under the License.
////////////////////////////////////////////////////////////////////////////////////////////////

module vreaddatamux import cvw::*;  #(parameter cvw_t P) (
  input  logic [P.VPU_BLEN-1:0]   VReadDataW,    // load data from the LSU, element in the LSBs
  input  logic [2:0]              EEWW,          // log2(access bytes): 0-3 = e8-e64, log2(VPU_BLEN/8) = full beat
  output logic [P.VPU_BLEN-1:0]   VResultW       // element copied into every element position of the beat
);

  // NOTE: This is AI generated RTL. I have to work on the subword

  localparam BYTES      = P.VPU_BLEN/8;
  localparam OFFSETBITS = $clog2(BYTES);

  logic [OFFSETBITS-1:0] ElementByteW;   // selects the byte within an element: 2^EEW - 1 (all ones for a full beat)

  assign ElementByteW = ~({OFFSETBITS{1'b1}} << EEWW);

  // byte b of the beat is byte (b mod 2^EEW) of the element
  for (genvar b = 0; b < BYTES; b++) begin : bytes
    logic [OFFSETBITS-1:0] SrcByteW;
    assign SrcByteW = OFFSETBITS'(b) & ElementByteW;
    assign VResultW[b*8 +: 8] = VReadDataW[{SrcByteW, 3'b000} +: 8];
  end

endmodule
