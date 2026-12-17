///////////////////////////////////////////
// sync2.sv
//
// Written: James E. Stine james.stine@okstate.edu
// Created: December 1st, 2026
// Modified:
//
// Purpose: 2-bit synchronizer for the clock-domain-crossing
//          reset/clear controller: two flops, then accept a value
//          only once it has been stable for two cycles.
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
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
////////////////////////////////////////////////////////////////////////////////////////////////

// ---------------------------------------------------------------------
// 2-bit synchronizer: two flops, then accept a value only once it has
// been stable for two cycles (filters a mixed code after a reset)
// ---------------------------------------------------------------------
module sync2 (
  input  logic       clock, aresetn, // aresetn: async (TRST only)
  input  logic       reset,          // synchronous
  input  logic [1:0] In,
  output logic [1:0] Out
);
  logic [1:0]        s1, s2, prev;

  always_ff @ (posedge clock, negedge aresetn) begin
    if (~aresetn) begin
      s1   <= 2'b00;
      s2   <= 2'b00;
      prev <= 2'b00;
      Out  <= 2'b00;
    end else if (reset) begin
      s1   <= 2'b00;
      s2   <= 2'b00;
      prev <= 2'b00;
      Out  <= 2'b00;
    end else begin
      s1   <= In;      // synchronizer flop 1
      s2   <= s1;      // synchronizer flop 2
      prev <= s2;
      if (s2 == prev) Out <= s2;
    end
  end

endmodule // Sync2
