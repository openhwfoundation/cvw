///////////////////////////////////////////
// dmi_reset_ctrl_half.sv
//
// Written: James E. Stine james.stine@okstate.edu
// Created: December 1st, 2026
// Modified: Jacob Pease jacobpease@protonmail.com, December 8th 2026
//
// Purpose: One side of the clock-domain-crossing reset/clear
//          controller. One ResetCtrlHalf lives in each domain;
//          together they walk both sides through isolate, clear,
//          post-clear, and idle.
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

// Clock-domain-crossing reset controller, in four small modules.
// Put one ResetCtrlHalf in each clock domain and cross-connect them:
//
//   A.PhaseOut -> B.PhaseIn      B.PhaseOut -> A.PhaseIn
//   A.EchoOut  -> B.EchoIn       B.EchoOut  -> A.EchoIn
//
// Phase codes (Gray): IDLE 00, ISOLATE 01, CLEAR 11, POST_CLEAR 10

// ---------------------------------------------------------------------
// Top level: one side of the controller
// ---------------------------------------------------------------------
module dmi_reset_ctrl_half (
  input  logic       clock, aresetn, // aresetn: async (TRST only)
  input  logic       reset,          // synchronous
  input  logic       Start,            // request a clear sequence
  input  logic       IsoAck, ClrAck,   // from the local CDC
  input  logic [1:0] PhaseIn, EchoIn,  // from the other clock domain
  output logic       Isolate, Clear,   // to the local CDC
  output logic [1:0] PhaseOut, EchoOut // to the other clock domain
);

  logic [1:0]        PhaseSync, EchoSync;
  logic              FsmIsolate, FsmClear, EchoIsolate, EchoClear;

  // Bring the other side's signals into this clock domain
  sync2 sync_phase (clock, aresetn, reset, PhaseIn, PhaseSync);
  sync2 sync_echo  (clock, aresetn, reset, EchoIn, EchoSync);

  // Our sequence: walks both sides through the four phases
  dmi_reset_fsm fsm (clock, aresetn, reset,
    Start, EchoSync, IsoAck, ClrAck,
    PhaseOut, FsmIsolate, FsmClear
  );

  // The other side's sequence: follow it and echo it back
  echo echo (clock, aresetn, reset, PhaseSync, IsoAck, ClrAck,
    EchoOut, EchoIsolate, EchoClear
  );

  // Either sequence may isolate or clear the local CDC
  assign Isolate = FsmIsolate | EchoIsolate;
  assign Clear   = FsmClear   | EchoClear;

endmodule // ResetCtrlHalf
