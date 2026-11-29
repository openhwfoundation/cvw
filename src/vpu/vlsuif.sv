///////////////////////////////////////////
// vlsuif.sv
//
// Written: eoinoconnell04@gmail.com
// Created: 3 November 2026
// Modified: 3 November 2026
//
// Purpose: vector load/store unit interface. Currently a stub that ties off its outputs.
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

module vlsuif import cvw::*;  #(parameter cvw_t P)
  (
  input logic                         clk,
  input logic                         reset,
  input logic                         VectorStallE, StallM, StallW,   // stall signals (from HZU)
  input logic                         VectorFlushE, VectorFlushM, FlushW, // flush signals (from HZU)
  input logic [P.XLEN-1:0]            R1D,                            // rs1 base address, read in Decode
  input logic [2:0]                   VWidthD,                        // width field InstrD[14:12]: element size

  input logic [4:0]                   VdFinalD,

  input logic                         ValidD,                         // valid signal from the controller that there is a new operation
  output logic                        ReadyD,                         // ready signal from VLSUIF to controller that it can accept a new operation
  input logic [P.VPU_QUEUEDEPTH-1:0]  ExecutionUnitOrderD,            // program-order tag assigned by the controller

  // result to the sVRF: one beat per instruction for now
  output logic [P.VPU_QUEUEDEPTH-1:0] ExecutionUnitOrderW,            // sVRF entry (order tag) of the result
  output logic                        BeatValidW,                     // result beat is valid
  output logic                        LastBeatW,                      // last beat: the sVRF entry is complete
  output logic [$clog2((P.VLEN/P.ELEN) + 1)-1:0] BeatW,               // beat number of the result
  output logic [P.VPU_INT_BLEN-1:0]   VResultW,                       // result beat (load data)
  output logic [4:0]                  VdW,                            // destination vector register
  output logic                        VRegWriteW,                     // write the vregfile at commit (loads only)

  input logic [1:0]                   VMemRWD,                        // vector memory read/write: [1] = read, [0] = write

  // datapath from vregfile
  input logic [P.VPU_BLEN-1:0]        VRD3D [P.VPU_BANKS-1:0],        // store data (vs3), one beat per VRF bank

  // to/from the LSU
  output logic [1:0]                  VMemRWE, VMemRWM,               // Memory read/write (to LSU): [1] = read, [0] = write
  output logic [P.VPU_BLEN-1:0]       VWriteDataM,                    // Data to be written to memory (to LSU), one beat
  output logic [P.XLEN-1:0]           VEUAdrE,                        // Memory address (to LSU)
  output logic [P.XLEN-1:0]           VEUAdrM,                        // Memory address (to LSU)
  output logic [2:0]                  VSizeM,                         // Memory size (to LSU), values 0-6 cover 1, 2, 4, 8, 16, 32, 64 bytes; 7 is reserved
  input logic [P.VPU_BLEN-1:0]        VReadDataM                      // Read data (from LSU), one beat
);

  logic [1:0]                   VMemRWInstrE, VMemRWW;
  logic [4:0]                   VdE, VdM;
  logic [P.VPU_BLEN-1:0]        VWriteDataE;                      // store data beat
  logic [P.VPU_QUEUEDEPTH-1:0]  OrderE, OrderM;

  // beat sequencer (vlsufsm)
  localparam BEATBITLEN = $clog2((P.VLEN/P.ELEN) + 1);
  localparam BEATSELBITS = (P.VPU_BANKS > 1) ? $clog2(P.VPU_BANKS) : 1;  // selects the VRF bank of a beat
  logic                         FSMReadyD, CaptureD;
  logic [BEATSELBITS-1:0]       ReadBankD;                        // bank holding the beat Execute takes next
  logic [BEATBITLEN-1:0]        BeatE, BeatM;
  logic                         ExecutionUnitResultValidE, BeatValidE;
  // instantiate the vector instruction execution unit FSM to sequence the beats of the instruction
  // one beat per VRF bank (VPU_BANKS beats per register)
  vlsufsm #(P, BEATBITLEN) vlsufsm(.clk, .reset, .VectorFlushE, .LocalStallE(VectorStallE),
                       .ControllerValidD(ValidD), .ExecutionUnitReadyD(FSMReadyD), .CaptureD,
                       .BeatE, .ExecutionUnitResultValidE, .BeatValidE);

  // take one beat per cycle from the stream
  // not cleared by flush
  // stream holds while Execute stalls
  assign ReadBankD = CaptureD ? '0 : BeatE[BEATSELBITS-1:0] + 1'b1;
  //flopenr #(P.VPU_INT_BLEN) VRD1EReg(clk, reset, ~VectorStallE, VRD1D[ReadBankD], VRD1E);
  //flopenr #(P.VPU_INT_BLEN) VRD2EReg(clk, reset, ~VectorStallE, VRD2D[ReadBankD], VRD2E);
  flopenr #(P.VPU_BLEN) VRD3EReg(clk, reset, ~VectorStallE, VRD3D[ReadBankD], VWriteDataE);

  // log2(element bytes) from the width field: 000 = e8, 101 = e16, 110 = e32, 111 = e64
  // *** TODO: only element 0 (one LLEN access) is transferred for now
  logic UnitStrideD;
  assign UnitStrideD = 1'b1;
  logic [2:0] VSizeD, VSizeE;
  always_comb
    if (UnitStrideD) VSizeD = 3'($clog2(P.VPU_BLEN/8)); // unit stride is only full bank width for now
    else
      case (VWidthD)
        3'b101:  VSizeD = 3'd1;
        3'b110:  VSizeD = 3'd2;
        3'b111:  VSizeD = 3'd3;
        default: VSizeD = 3'd0;
      endcase
  flopenrc #(3) vsizeereg(clk, reset, VectorFlushE, ~VectorStallE & CaptureD, VSizeD, VSizeE);
  flopenrc #(3) vsizemreg(clk, reset, VectorFlushM, ~StallM, VSizeE, VSizeM);
  assign ReadyD = FSMReadyD;

  // memory read/write control and destination register travel with the instruction to writeback.
  // The Execute registers load only when the FSM captures a new instruction and hold it for all of its beats.
  // VMemRWInstrE is the held instruction; VMemRWE requests an access only in the cycles of a valid beat.
  flopenrc #(2) vmemrwereg(clk, reset, VectorFlushE, ~VectorStallE & CaptureD, VMemRWD, VMemRWInstrE);
  assign VMemRWE = VMemRWInstrE & {2{BeatValidE}};
  flopenrc #(2) vmemrwmreg(clk, reset, VectorFlushM, ~StallM, VMemRWE, VMemRWM);
  flopenrc #(2) vmemrwwreg(clk, reset, FlushW, ~StallW, VMemRWM, VMemRWW);

  flopenrc #(5) vdereg(clk, reset, VectorFlushE, ~VectorStallE & CaptureD, VdFinalD, VdE);
  flopenrc #(5) vdmreg(clk, reset, VectorFlushM, ~StallM, VdE, VdM);
  flopenrc #(5) vdwreg(clk, reset, FlushW, ~StallW, VdM, VdW);

  // order tag travels with the instruction and selects its sVRF entry
  flopenrc #(P.VPU_QUEUEDEPTH) ordereg(clk, reset, VectorFlushE, ~VectorStallE & CaptureD, ExecutionUnitOrderD, OrderE);
  flopenrc #(P.VPU_QUEUEDEPTH) ordermreg(clk, reset, VectorFlushM, ~StallM, OrderE, OrderM);
  flopenrc #(P.VPU_QUEUEDEPTH) orderwreg(clk, reset, FlushW, ~StallW, OrderM, ExecutionUnitOrderW);

  // both loads and stores occupy an order-queue entry, so both must complete their sVRF entry to commit;
  // only loads write the vregfile.  LastBeatW marks the final beat, which completes the sVRF entry.
  // The beat is valid only in the cycle Writeback advances, as in the VIEU: held through a StallW, it would still be
  // valid in the cycle the head commits and set the sVRF entry's complete bit again, so the next instruction to reuse
  // that entry would commit its stale contents at once and lose its own result.
  logic LastBeatM, LastBeatHeldW;
  flopenrc #(1) lastbeatmreg(clk, reset, VectorFlushM, ~StallM, ExecutionUnitResultValidE, LastBeatM);
  flopenrc #(1) lastbeatwreg(clk, reset, FlushW, ~StallW, LastBeatM, LastBeatHeldW);
  assign BeatValidW = |VMemRWW & ~StallW;
  assign LastBeatW  = LastBeatHeldW & ~StallW;
  // beat number travels with each beat to the sVRF
  flopenrc #(BEATBITLEN) beatmreg(clk, reset, VectorFlushM, ~StallM, BeatE, BeatM);
  flopenrc #(BEATBITLEN) beatwreg(clk, reset, FlushW, ~StallW, BeatM, BeatW);
  assign VRegWriteW = VMemRWW[1];

  // address flops: the scalar E stage is flushed for vector instructions, so carry rs1 from Decode here
  // unit-stride: each beat accesses the next VPU_BLEN/8 bytes after the base
  // *** TODO: LMUL > 1 micro-ops all get the same rs1, so micro-op k also needs an offset of k*VLEN/8
  logic [P.XLEN-1:0] VEUBaseAdrE;
  flopenrc #(P.XLEN) adrereg(clk, reset, VectorFlushE, ~VectorStallE & CaptureD, R1D, VEUBaseAdrE);
  assign VEUAdrE = VEUBaseAdrE + (P.XLEN'(BeatE) << $clog2(P.VPU_BLEN/8));
  flopenrc #(P.XLEN) adrreg(clk, reset, VectorFlushM, ~StallM, VEUAdrE, VEUAdrM);

  // write data flop (E -> M): one VRF bank beat
  flopenrc #(P.VPU_BLEN) vwritemreg(clk, reset, VectorFlushM, ~StallM, VWriteDataE, VWriteDataM);

  // read data flop (M -> W): the low beat of the load data
  flopenrc #(P.VPU_INT_BLEN) vreaddatawreg(clk, reset, FlushW, ~StallW, VReadDataM[P.VPU_INT_BLEN-1:0], VResultW);


endmodule
