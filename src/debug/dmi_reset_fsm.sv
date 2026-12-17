///////////////////////////////////////////
// dmi_reset_fsm.sv
//
// Written: James E. Stine james.stine@okstate.edu,
//          Jacob Pease jacobpease@protonmail.com
// Created: December 9th, 2026
// Modified:
//
// Purpose: FSM for synchronizing resets across the DMI CDC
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

// Phase codes (Gray): IDLE 00, ISOLATE 01, CLEAR 11, POST_CLEAR 10


// ---------------------------------------------------------------------
// Sequence FSM: Phase = state, sent to the other side
// ---------------------------------------------------------------------
module dmi_reset_fsm (
  input  logic       clock, aresetn, // aresetn: async (TRST only)
  input  logic       reset,          // synchronous
  input  logic       Start,
  input  logic [1:0] Echo,
  input  logic       IsoAck, ClrAck,
  output logic [1:0] Phase,
  output logic       Isolate, Clear
);
   // Gray-coded states: only one bit changes per step
   typedef enum logic [1:0] {
     IDLE       = 2'b00,
     ISOLATE    = 2'b01,
     CLEAR      = 2'b11,
     POST_CLEAR = 2'b10
   } statetype;

  statetype state, nextState;

  // State Register (a reset starts a clear sequence)
  always_ff @ (posedge clock, negedge aresetn) begin
    if (~aresetn)   state <= ISOLATE;
    else if (reset) state <= ISOLATE;
    else            state <= nextState;
  end

  // The state itself is sent to the other side
  assign Phase = state;

  // Next State Logic
  always_comb begin
    case (state)
      IDLE: begin
        if (Start && Echo == IDLE) nextState = ISOLATE;
        else                       nextState = IDLE;
        Isolate   = (Echo != IDLE);   // until the other side is done
        Clear     = 1'b0;
      end

      ISOLATE: begin
        if (Echo == ISOLATE && IsoAck) nextState = CLEAR;
        else                           nextState = ISOLATE;
        Isolate   = 1'b1;
        Clear     = 1'b0;
      end

      CLEAR: begin
        if (Echo == CLEAR && ClrAck) nextState = POST_CLEAR;
        else                         nextState = CLEAR;
        Isolate   = 1'b1;
        Clear     = 1'b1;
      end

      POST_CLEAR: begin
        if (Echo == POST_CLEAR) nextState = IDLE;
        else                    nextState = POST_CLEAR;
        Isolate   = 1'b1;
        Clear     = 1'b0;
      end

      default: begin
        nextState = IDLE;
        Isolate   = 1'bx;
        Clear     = 1'bx;
      end
    endcase
  end

endmodule // ResetFSM
