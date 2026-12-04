///////////////////////////////////////////
// lmulsequencer.sv
//
// Written: Rose Thompson rose.thompson@skyworksinc.com
// Created: 1 September 2026
// Modified: 1 September 2026
//
// Purpose: sequence multiple micro-op vector instructions based on lmul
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

module lmulsequencer
  (
   input logic       clk, reset,
   // Decode stage control signals
   input logic       VectorStallD, VectorFlushD, // Stall, flush Decode stage
   input logic       VectorD,        // This instruction is a vector
   input logic       VHazardD,       // an older vector instruction has not written back yet
   input logic [4:0] Vs1D, Vs2D, VdD,
   input logic       VdGroupD, Vs2GroupD, Vs1GroupD, // operand is a vector register group (one register per micro-op)
   input logic [3:0] MicroOpsD,      // micro-ops in the instruction: registers in the LMUL group, 1 for fractional LMUL
   // hand shaking controls
   input logic       AnyExecutionUnitReadyD,
   // output micro vector instruction
   output logic [4:0] Vs1FinalD, Vs2FinalD, VdFinalD,
   output logic MicroVectorD,
   output logic MicroOpNotLastD,
   output logic [2:0] MicroOpIndexD, // current micro-op register group index
   output logic VHazardStallD,       // hold the first micro-op in Decode until the hazard clears
   output logic EUBusyStallD         // hold the micro-op in Decode until an eligible EU is ready
);


  logic        IncrD;
  logic [4:0]  Vs1P1D, Vs2P1D, VdP1D;
  logic [4:0]  Vs1P1QD, Vs2P1QD, VdP1QD;
  logic [3:0]  lmulCntrD, lmulCntrP1;
  logic        lmulCntrDone, lmulCntrLoad;
  logic        IncrRegsD;            // micro-op after the first, take incremented register numbers

  typedef enum logic {STATE_BEGIN, STATE_INCR} statetype;
  statetype CurrState, NextState;

  logic        VectorStartD;         // VectorD, held off at the first micro-op while VHazardD

  assign VectorStartD  = VectorD & ~(CurrState == STATE_BEGIN & VHazardD);
  assign VHazardStallD = VectorD &  (CurrState == STATE_BEGIN & VHazardD);
  assign IncrRegsD = lmulCntrD > 1;
  assign MicroOpIndexD = 3'(lmulCntrD - 4'd1);

  assign Vs1P1D = Vs1FinalD + 5'b00001;
  flopenr #(5) Vs1IncrReg (clk, reset, IncrD, Vs1P1D, Vs1P1QD);
  // operand that is not a vector register group (scalar, immediate, mask, element 0) stays the same for every micro-op
  mux2 #(5) Vs1Mux (Vs1D, Vs1P1QD, IncrRegsD & Vs1GroupD, Vs1FinalD);

  assign Vs2P1D = Vs2FinalD + 5'b00001;
  flopenr #(5) Vs2IncrReg (clk, reset, IncrD, Vs2P1D, Vs2P1QD);
  mux2 #(5) Vs2Mux (Vs2D, Vs2P1QD, IncrRegsD & Vs2GroupD, Vs2FinalD);

  assign VdP1D = VdFinalD + 5'b00001;
  flopenr #(5) VdIncrReg  (clk, reset, IncrD, VdP1D,  VdP1QD);
  mux2 #(5) VdMux (VdD, VdP1QD, IncrRegsD & VdGroupD, VdFinalD);


  flopenl #(4) counter (clk, lmulCntrLoad | reset, IncrD, lmulCntrP1, 4'b0001, lmulCntrD);
  assign lmulCntrDone = lmulCntrD == MicroOpsD;
  assign lmulCntrP1 = lmulCntrD + 4'b0001;

  always_ff @(posedge clk)
    if(reset | VectorFlushD) CurrState <= STATE_BEGIN;
    else CurrState <= NextState;


  always_comb begin
    NextState = STATE_BEGIN;
    case(CurrState)
      STATE_BEGIN: if(VectorStartD & (MicroOpsD > 4'd1) & IncrD) NextState = STATE_INCR;
      STATE_INCR:  if(lmulCntrDone & IncrD) NextState = STATE_BEGIN; // until last micro-op dispatches
      else NextState = STATE_INCR;
      default: NextState = STATE_BEGIN;
    endcase
  end

  //assign lmulCntrLoad = CurrState == STATE_BEGIN & VectorD;
  assign lmulCntrLoad = (CurrState == STATE_INCR & lmulCntrDone & IncrD) | (MicroOpsD == 4'd1); // a single micro-op never leaves the first register
  //assign MicroOpNotLastD = AnyExecutionUnitReadyD & (CurrState == STATE_INCR);
  assign MicroOpNotLastD = (CurrState == STATE_INCR & ~lmulCntrDone) | (CurrState == STATE_BEGIN & MicroOpsD > 4'd1 & VectorStartD);
  // a micro-op dispatches, advances the sequence, and enters the order queue only when an eligible EU takes it
  assign MicroVectorD = VectorStartD & AnyExecutionUnitReadyD;
  assign IncrD        = MicroVectorD & ~VectorStallD;
  assign EUBusyStallD = VectorStartD & ~AnyExecutionUnitReadyD;

endmodule
