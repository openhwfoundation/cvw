///////////////////////////////////////////
// vwritedatamux.sv
//
// Written: eoinoconnell04@gmail.com
// Created: 28 November 2026
// Modified: 28 November 2026
//
// Purpose: vector store data alignment. Shifts the element being stored from its position in the vs3 beat
//          down to the LSBs, where the LSU's subwordwrite expects store data.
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

module vwritedatamux import cvw::*;  #(parameter cvw_t P) (
  input  logic [P.VPU_BLEN-1:0]              VS3E,          // vs3 beat from the VRF stream
  input  logic [2:0]                         EEWE,          // log2(access bytes): 0-3 = e8-e64, log2(VPU_BLEN/8) = full beat
  input  logic [$clog2(P.VPU_BLEN/8)-1:0]    BeatCountE,    // element index within the beat (0 in full-beat mode)
  output logic [P.VPU_BLEN-1:0]              VWriteDataE    // element in the LSBs
);

  localparam OFFSETBITS = $clog2(P.VPU_BLEN/8);

  logic [OFFSETBITS-1:0] ByteOffsetE;

  // byte offset of the element in the beat; always a multiple of the element size
  assign ByteOffsetE = BeatCountE << EEWE;

  // right shift by whole bytes
  assign VWriteDataE = VS3E >> {ByteOffsetE, 3'b000};

  // TODO: use a loop to do this in a more efficient way that doesn't shift the top bits when using a smaller EEW
  /*
  for (int i = 0; i < P.VPU_BLEN/8; i++) begin : byte_shift
    assign VWriteDataE[i*8 +: 8] = VS3E[(i + ByteOffsetE)*8 +: 8];
  end
  */

endmodule
