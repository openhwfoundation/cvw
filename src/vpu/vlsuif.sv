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
  input logic [2:0]                   MicroOpIndexD,                  // register of the micro-op within the vd group

  input logic                         ValidD,                         // valid signal from the controller that there is a new operation
  output logic                        ReadyD,                         // ready signal from VLSUIF to controller that it can accept a new operation
  output logic                        VLSUStallE,                     // element mode holds the beat: stall the VRF stream and the other EUs
  input logic [P.VPU_QUEUEDEPTH-1:0]  ExecutionUnitOrderD,            // program-order tag assigned by the controller

  // result to the sVRF: one beat per instruction for now
  output logic [P.VPU_QUEUEDEPTH-1:0] ExecutionUnitOrderW,            // sVRF entry (order tag) of the result
  output logic                        BeatValidW,                     // result beat is valid
  output logic                        LastBeatW,                      // last beat: the sVRF entry is complete
  output logic [$clog2((P.VLEN/P.ELEN) + 1)-1:0] BeatW,               // beat number of the result
  output logic [P.VPU_BLEN-1:0]       VResultW,                       // result beat (load data)
  output logic [P.VPU_BLEN/8-1:0]     VByteMaskW,                     // bytes of the beat the load writes
  output logic [4:0]                  VdW,                            // destination vector register
  output logic                        VRegWriteW,                     // write the vregfile at commit (loads only)

  input logic [1:0]                   VMemRWD,                        // vector memory read/write: [1] = read, [0] = write
  input logic [P.VLEN/8-1:0]          ActiveByteMaskD,                // bytes of vd the micro-op accesses (vl, v0 mask, micro-op index)

  // datapath from vregfile
  input logic [P.VPU_BLEN-1:0]        VRD3D,                          // store data (vs3): the beat of this EU's request, one per cycle

  // to/from the LSU
  output logic [1:0]                  VMemRWE, VMemRWM,               // Memory read/write (to LSU): [1] = read, [0] = write
  output logic [P.VPU_BLEN-1:0]       VWriteDataM,                    // Data to be written to memory (to LSU), one beat
  output logic [P.XLEN-1:0]           VEUAdrE,                        // Memory address (to LSU)
  output logic [P.XLEN-1:0]           VEUAdrM,                        // Memory address (to LSU)
  output logic [2:0]                  VSizeM,                         // Memory size (to LSU), values 0-6 cover 1, 2, 4, 8, 16, 32, 64 bytes; 7 is reserved
  input logic [P.VPU_BLEN-1:0]        VReadDataM                      // Read data (from LSU), one beat
);

  logic [1:0]                   VMemRWInstrE;
  logic [4:0]                   VdE, VdM;
  logic [P.VPU_BLEN-1:0]        VS3E, VWriteDataE;                // vs3 beat, store element moved to the LSBs
  logic [P.VPU_QUEUEDEPTH-1:0]  OrderE, OrderM;

  // beat sequencer (vlsufsm)
  localparam BEATBITLEN = $clog2((P.VLEN/P.ELEN) + 1);
  localparam OFFSETBITS = $clog2(P.VPU_BLEN/8);                          // byte within a beat
  logic                         FSMReadyD, CaptureD, BeatIncrD;
  logic [BEATBITLEN-1:0]        BeatD,BeatE, BeatM;
  logic [OFFSETBITS-1:0]        BeatCountE, BeatCountM, BeatCountW; // element within the beat
  logic                         ExecutionUnitResultValidE, BeatValidE;
  logic                         ElementModeE;
  logic [2:0]                   EEWD, EEWE;
  // instantiate the vector instruction execution unit FSM to sequence the beats of the instruction
  // one beat per VRF bank (VPU_BANKS beats per register), one cycle per element in element mode
  // the VLSUIF runs on the hazard unit's stall alone, so its own element-mode stall does not hold it
  vlsufsm #(P, BEATBITLEN) vlsufsm(.clk, .reset, .VectorFlushE, .LocalStallE(VectorStallE),
                       .ControllerValidD(ValidD), .ElementModeE, .EEWE, .ExecutionUnitReadyD(FSMReadyD), .CaptureD,
                       .BeatD, .BeatE, .BeatCountE, .BeatIncrD, .ElementStallE(VLSUStallE), .ExecutionUnitResultValidE, .BeatValidE);

  // take one beat from the stream each time Execute moves to a new beat; not cleared by flush.
  // The VRF holds the stream while Execute stalls and while an element-mode beat lasts (VLSUStallE), so the next beat
  // waits in its bank until this one is done.
  // *** no buffer: element mode stalls the whole VPU; a vs3 buffer would let the other EUs keep going
  flopenr #(P.VPU_BLEN) VRD3EReg(clk, reset, ~VectorStallE & (CaptureD | BeatIncrD), VRD3D, VS3E);

  // log2(element bytes) from the width field: 000 = e8, 101 = e16, 110 = e32, 111 = e64
  always_comb
    case (VWidthD)
      3'b101:  EEWD = 3'd1;
      3'b110:  EEWD = 3'd2;
      3'b111:  EEWD = 3'd3;
      default: EEWD = 3'd0;
    endcase
  flopenrc #(3) eewereg(clk, reset, VectorFlushE, ~VectorStallE & CaptureD, EEWD, EEWE);

  // active bytes of the micro-op, held for all of its beats; each beat takes the slice of its VRF bank
  logic [P.VLEN/8-1:0]     ActiveByteMaskE;
  logic [P.VPU_BLEN/8-1:0] VByteMaskE;
  flopenrc #(P.VLEN/8) activebytemaskereg(clk, reset, VectorFlushE, ~VectorStallE & CaptureD, ActiveByteMaskD, ActiveByteMaskE);
  assign VByteMaskE = ActiveByteMaskE[BeatE*(P.VPU_BLEN/8) +: P.VPU_BLEN/8];

  // a fully active beat is one BLEN access and an empty beat is one cycle with no access;
  // a partly active beat (the beat holding vl) accesses one element per cycle.
  // The base need only be element-aligned, so without misaligned support in the LSU a beat that is not aligned to the
  // beat size also goes one (aligned) element per cycle.
  // *** TODO: hold UnitStride from the decoded mop; strided and indexed are always element mode
  logic UnitStrideE, FullBeatE, EmptyBeatE, ElementActiveE, BeatMisalignedE;
  logic [OFFSETBITS-1:0] ByteOffsetE;
  logic [P.XLEN-1:0] BeatAdrE;                                    // address of the beat in Execute
  assign UnitStrideE  = 1'b1;
  assign FullBeatE    = &VByteMaskE;
  assign EmptyBeatE   = ~|VByteMaskE;
  assign BeatMisalignedE = ~(P.ZICCLSM_SUPPORTED & P.DCACHE_SUPPORTED) & |BeatAdrE[OFFSETBITS-1:0];
  assign ElementModeE = ~UnitStrideE | ~(FullBeatE | EmptyBeatE) | (FullBeatE & BeatMisalignedE);
  assign ByteOffsetE  = BeatCountE << EEWE;                       // element's first byte in the beat
  assign ElementActiveE = VByteMaskE[ByteOffsetE];

  // access size: the element in element mode, otherwise the full beat (with BeatCountE = 0, nothing is shifted)
  logic [2:0] VSizeE, VSizeW;
  assign VSizeE = ElementModeE ? EEWE : 3'($clog2(P.VPU_BLEN/8));
  flopenrc #(3) vsizemreg(clk, reset, VectorFlushM, ~StallM, VSizeE, VSizeM);
  flopenrc #(3) vsizewreg(clk, reset, FlushW, ~StallW, VSizeM, VSizeW);
  assign ReadyD = FSMReadyD;

  // store data: the element moves to the LSBs, where the LSU's subwordwrite expects it
  vwritedatamux #(P) vwritedatamux(.VS3E, .EEWE(VSizeE), .BeatCountE, .VWriteDataE);

  // memory read/write control and destination register travel with the instruction to writeback.
  // The Execute registers load only when the FSM captures a new instruction and hold it for all of its beats.
  // VMemRWInstrE is the held instruction; VMemRWE requests an access only in the cycles of a valid beat
  // that has active bytes: never for an empty beat, and in element mode only for an active element.
  flopenrc #(2) vmemrwereg(clk, reset, VectorFlushE, ~VectorStallE & CaptureD, VMemRWD, VMemRWInstrE);
  assign VMemRWE = VMemRWInstrE & {2{BeatValidE & ~EmptyBeatE & (~ElementModeE | ElementActiveE)}};
  flopenrc #(2) vmemrwmreg(clk, reset, VectorFlushM, ~StallM, VMemRWE, VMemRWM);

  // every beat reaches the sVRF, even one with no access: the entry completes only on a valid last beat,
  // and the bytes of inactive elements are dropped there by the active byte mask
  logic BeatValidM, BeatValidHeldW, VLoadE, VLoadM, VLoadW;
  assign VLoadE = VMemRWInstrE[1];
  flopenrc #(1) beatvalidmreg(clk, reset, VectorFlushM, ~StallM, BeatValidE, BeatValidM);
  flopenrc #(1) beatvalidwreg(clk, reset, FlushW, ~StallW, BeatValidM, BeatValidHeldW);
  flopenrc #(1) vloadmreg(clk, reset, VectorFlushM, ~StallM, VLoadE, VLoadM);
  flopenrc #(1) vloadwreg(clk, reset, FlushW, ~StallW, VLoadM, VLoadW);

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
  assign BeatValidW = BeatValidHeldW & ~StallW;
  assign LastBeatW  = LastBeatHeldW & ~StallW;
  // beat number travels with each beat to the sVRF
  flopenrc #(BEATBITLEN) beatmreg(clk, reset, VectorFlushM, ~StallM, BeatE, BeatM);
  flopenrc #(BEATBITLEN) beatwreg(clk, reset, FlushW, ~StallW, BeatM, BeatW);
  // element within the beat travels with it to place the load data's byte mask
  flopenrc #(OFFSETBITS) beatcountmreg(clk, reset, VectorFlushM, ~StallM, BeatCountE, BeatCountM);
  flopenrc #(OFFSETBITS) beatcountwreg(clk, reset, FlushW, ~StallW, BeatCountM, BeatCountW);
  assign VRegWriteW = VLoadW;

  // address accumulator: the scalar E stage is flushed for vector instructions, so rs1 is carried from Decode here.
  // The first micro-op of an instruction loads rs1; every beat Execute finishes, empty ones included, steps it by
  // VPU_BLEN/8, so the next micro-op of a register group carries on where the last one ended (unit-stride).
  // An element-mode beat adds the element's offset within the beat.
  // Not cleared by VectorFlushE, which also puts a bubble in Execute between micro-ops; a flushed instruction
  // restarts at its first micro-op, which loads rs1 again.
  // *** constant stride steps by rs2 per element; indexed keeps rs1 and adds vs2
  logic              FirstMicroOpD, LoadAdrD;
  logic [P.XLEN-1:0] BeatAdrNextE;
  assign FirstMicroOpD = MicroOpIndexD == 3'd0;
  assign LoadAdrD      = CaptureD & FirstMicroOpD;
  assign BeatAdrNextE  = LoadAdrD ? R1D : BeatAdrE + P.XLEN'(P.VPU_BLEN/8);
  flopenr #(P.XLEN) beatadrreg(clk, reset, ~VectorStallE & (LoadAdrD | BeatIncrD), BeatAdrNextE, BeatAdrE);
  assign VEUAdrE = BeatAdrE + P.XLEN'(ByteOffsetE);
  flopenrc #(P.XLEN) adrreg(clk, reset, VectorFlushM, ~StallM, VEUAdrE, VEUAdrM);

  // write data flop (E -> M): one VRF bank beat
  flopenrc #(P.VPU_BLEN) vwritemreg(clk, reset, VectorFlushM, ~StallM, VWriteDataE, VWriteDataM);

  // read data flop (M -> W): one beat of load data, the element right-justified in element mode
  logic [P.VPU_BLEN-1:0] VReadDataW;
  flopenrc #(P.VPU_BLEN) vreaddatawreg(clk, reset, FlushW, ~StallW, VReadDataM, VReadDataW);

  // copy the element into every element position; the byte mask keeps the copy in its own position
  vreaddatamux #(P) vreaddatamux(.VReadDataW, .EEWW(VSizeW), .VResultW);

  // 2^size low bytes (all of them for a full beat), moved to the element
  logic [P.VPU_BLEN/8-1:0] ElementMaskW;
  assign ElementMaskW = ~({(P.VPU_BLEN/8){1'b1}} << (1 << VSizeW));
  assign VByteMaskW   = ElementMaskW << (BeatCountW << VSizeW);


endmodule
