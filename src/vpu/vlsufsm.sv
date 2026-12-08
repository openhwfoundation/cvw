///////////////////////////////////////////
// vlsufsm.sv
//
// Written: Rose Thompson rose@rosethompson.net
// Created: 10 Sept 2026
// Modified: 10 Sept 2026
//
// Purpose: Sequences beats of a vector load/store instruction (copied from vieufsm)
//
// Documentation: RISC-V System on Chip Design
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2021-23 Harvey Mudd College & Oklahoma State University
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

module vlsufsm import cvw::*;  #(parameter     cvw_t P,
                                 parameter int BEATBITLEN)
  (
   input logic                   clk,
   input logic                   reset,
   input logic                   LocalStallE,
   input logic                   VectorFlushE,
   input logic                   ControllerValidD,
   input logic                   ElementModeE,               // beat is partly active: access one element per cycle
   input logic [2:0]             EEWE,                       // log2(element bytes)
   output logic                  ExecutionUnitReadyD,
   output logic                  CaptureD,                   // EU takes the micro-op in Decode
   output logic [BEATBITLEN-1:0] BeatD, BeatE,
   output logic [$clog2(P.VPU_BLEN/8)-1:0] BeatCountE,       // element within the beat, 0 outside element mode
   output logic                  BeatIncrD,                  // Execute moves to the next beat
   output logic                  ElementStallE,              // partway through an element-mode beat: the rest of the VPU waits
   output logic                  ExecutionUnitResultValidE,
   output logic                  BeatValidE
   );

  localparam OFFSETBITS = $clog2(P.VPU_BLEN/8);

  logic BeatResetD, ElementResetD, ElementIncrD;

  logic                  BeatNotValidE;
  logic                  DoneE, ReadyE;
  logic                  LastElementE, BeatDoneE;

  // full and empty beats take one cycle; a partly active beat takes one cycle per element
  // *** skip beats past vl

  flopenr #(1) validreg(clk, CaptureD, BeatResetD, '1, BeatNotValidE); // SR flop with set priority
  assign BeatValidE = ~BeatNotValidE;
  flopenr #(1) readyreg(clk, CaptureD, BeatResetD, '1, ReadyE); // SR flop with reset priority
  assign CaptureD = ControllerValidD & ExecutionUnitReadyD;

  assign BeatResetD = (ExecutionUnitReadyD & ~LocalStallE) | reset;

  flopenr #(BEATBITLEN) beatreg(clk, BeatResetD, ~LocalStallE, BeatD, BeatE);
  assign BeatD = BeatResetD ? '0 : BeatE + BeatIncrD;

  // element counter restarts at every beat, so it is 0 for full and empty beats (no data shift)
  assign LastElementE  = BeatCountE == OFFSETBITS'((P.VPU_BLEN/8 >> EEWE) - 1);
  assign BeatDoneE     = ~ElementModeE | LastElementE;
  assign ElementResetD = BeatResetD | BeatIncrD;
  assign ElementStallE = BeatValidE & ElementModeE & ~LastElementE;
  assign ElementIncrD  = ElementStallE & ~LocalStallE;
  counter #(OFFSETBITS) elementcounter(clk, ElementResetD, ElementIncrD, BeatCountE);

  assign BeatIncrD = BeatValidE & ~LocalStallE & BeatDoneE;
  assign DoneE = (BeatE == BEATBITLEN'(P.VPU_BANKS - 1)) & BeatDoneE;  // one VRF bank per beat
  assign ExecutionUnitReadyD = (DoneE & ExecutionUnitResultValidE) | ReadyE;
  assign ExecutionUnitResultValidE = DoneE & BeatValidE;

endmodule
