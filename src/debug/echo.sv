///////////////////////////////////////////
// Echo.sv
//
// Written: James E. Stine (github.com/stineje/ResetCtrl)
// Created:
// Modified:
// Purpose: Echo of the clock-domain-crossing reset/clear controller.
//          Follow the other side's phase and echo it back once the
//          local CDC has finished that phase.
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2021-25 Harvey Mudd College & Oklahoma State University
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
// Echo: follow the other side's phase, echo it once the local CDC is done
// ---------------------------------------------------------------------
module echo (
  input  logic       clock, aresetn, // aresetn: async (TRST only)
  input  logic       reset,          // synchronous
  input  logic [1:0] Phase,
  input  logic       IsoAck, ClrAck,
  output logic [1:0] EchoOut,
  output logic       Isolate, Clear
);
  logic        Done;            // local CDC has finished this phase

  // Echo Register
  always_ff @ (posedge clock, negedge aresetn) begin
    if (~aresetn)   EchoOut <= 2'b00;
    else if (reset) EchoOut <= 2'b00;
    else if (Done)  EchoOut <= Phase;
  end

  // Output Logic
  always_comb begin
    case (Phase)
      2'b00: begin                     // IDLE
        Isolate = 1'b0;
        Clear   = 1'b0;
        Done    = 1'b1;
      end

      2'b01: begin                     // ISOLATE
        Isolate = 1'b1;
        Clear   = 1'b0;
        Done    = IsoAck;
      end

      2'b11: begin                     // CLEAR
        Isolate = 1'b1;
        Clear   = 1'b1;
        Done    = ClrAck;
      end

      default: begin                   // POST_CLEAR (2'b10)
        Isolate = 1'b1;
        Clear   = 1'b0;
        Done    = 1'b1;
      end
    endcase
  end
endmodule // Echo
