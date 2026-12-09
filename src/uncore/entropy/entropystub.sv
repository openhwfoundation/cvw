///////////////////////////////////////////
// entropystub.sv
//
// Written: Sisi Wang siswang@hmc.edu 20 Nov 2026
// Modified:
//
// Purpose: A stub entropy source for simulation
//
// Documentation: RISC-V System on Chip Design
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwfoundation/cvw
//
// Copyright (C) 2021-26 Harvey Mudd College & Oklahoma State University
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
///////////////////////////////////////////

//  fake entropy source for simulation:
//  every few clock cycles it offers the next number from a counter as a 16-bit "entropy" word

module entropystub (
    input  logic        clk, reset,
    input  logic        ESReady,         // seed slot can accept a word
    output logic        ESValid,         // a word is on offer
    output logic [15:0] ESBits,          // the word
    output logic        ESBist, ESDead   // never asserted by the stub(
);
    localparam logic [2:0] GAP = 3'd4;
    logic [15:0] word;
    logic [2:0] count;

    assign ESValid = (count == 3'd0);
    assign ESBits  = word;
    assign ESBist  = 1'b0;
    assign ESDead  = 1'b0;

    always_ff @(posedge clk)
        if (reset)                  begin word <= '0;           count <= GAP; end
        else if (ESValid & ESReady) begin word <= word + 16'd1; count <= GAP; end  // word taken: next word, restart gap
        else if (count != 3'd0)           count <= count - 3'd1;                   // gap counts down; then hold until taken

endmodule
