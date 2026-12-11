///////////////////////////////////////////
// vcontroller.sv
//
// Written: Rose Thompson rose.thompson@skyworksinc.com
// Created: 31 August 2026
// Modified: 31 August 2026
//
// Purpose: vector controller module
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

module vcontroller import cvw::*;  #(parameter cvw_t P) (
  input logic                         clk, reset,
  // Decode stage control signals
  input logic                         VectorStallD, VectorFlushD, // Stall, flush Decode stage
  input logic                         StallW,
  input logic [31:0]                  InstrD,                     // Instruction in Decode stage
  input logic                         VectorD,                    // This instruction is a vector
  // CSR state
  input logic [1:0]                   STATUS_FS,                  // floating-point (FS) field in status register
  input logic [1:0]                   STATUS_VS,                  // vector (VS) field in status register
  input logic [P.XLEN-1:0]            VTYPED,                     // vtype, forwarded from an older vset still in flight

  // Decode stage outputs
  output logic [4:0]                  Vs1FinalD, Vs2FinalD,       // Vector Source 1 and 2
  output logic [4:0]                  VdFinalD,                   // Vector Destination read (overwrite)
  output logic                        VMD,                        // 0 = mask enabled, 1 mask disabled
  output logic [5:0]                  Funct6D,
  output logic [2:0]                  Funct3D,
  output logic                        VWriteIntD,                 // writes integer register
  output logic                        VWriteFPD,                  // writes floating-point register
  output logic                        VRegWriteD,
  output logic [1:0]                  VALUSrcAD,
  output logic                        VALUSrcBD,
  output logic                        VALUResultSrcD,
  output logic [2:0]                  VALUSelectD,
  output logic                        VSubD,
  output logic                        VRSubD,
  output logic                        VMaxD,
  output logic                        VUnsignedD,
  output logic [2:0]                  VLaneSelectD,               // vlane result: 00 valu, 01 vmul, 10 move, 11 shift
  output logic [1:0]                  VShiftSelectD,              // vlane shift: 00 sll, 10 srl, 11 sra
  output logic [2:0]                  VFUnitD, VFOpCtrlD,         // vflane unit and op control
  output logic                        VFToIntD,                   // convert to integer
  output logic [1:0]                  VFOperandOrderD,            // vflane operand order
  output logic                        VFStaticRmD,                // VFRmD replaces frm (true for cvt)
  output logic [2:0]                  VFRmD,                      // rounding mode of vfcvt.rtz and vfncvt.rod
  output logic                        VFMoveD, VFMergeD,          // instr is vfmv/vfmerge, vfmerge
  output logic                        VScalarMoveD,               // element 0 only
  output logic                        VReductionD,                // instr is a reduction op
  output logic [2:0]                  Vs2EEWD, Vs1EEWD,           // log2(EEW) of Vs2/Vs1, 000 = 1b (mask)
  output logic [1:0]                  VMulSelectD,                // vmul result: 00 vmul, 01 vmulh, 10 vwmul
  output logic [1:0]                  VMulSignD,                  // vmul signedness: {vs1 signed, vs2 signed}
  output logic                        IllegalVPUInstrD,
  output logic [1:0]                  VMemRWD,                    // vector memory read/write: [1] = read, [0] = write
  // vset controls, sent to vconfig
  output logic                        VsetD,                      // vsetvli, vsetivli, or vsetvl
  output logic                        VsetvlD,                    // vsetvl: vtype comes from rs2 rather than an immediate
  output logic                        VsetivliD,                  // vsetivli: AVL is the uimm5 in the rs1 field
  output logic [10:0]                 VTYPEImmD,                  // zero-extended vtype immediate for vsetvli / vsetivli
  // hand shaking controls
  output logic [P.VPU_EU-1:0]     ControllerValidD,
  input logic [P.VPU_EU-1:0]      ExecutionUnitReadyD,
  output logic [P.VPU_QUEUEDEPTH-1:0] ExecutionUnitOrderD [P.VPU_EU-1:0],
  output logic                        EnqueueD,                   // micro-op enters order queue
  output logic [P.VPU_QUEUEDEPTH-1:0] OrderD,                     // order tag of micro-op
  output logic [2:0]                  MicroOpIndexD,              // current micro-op register group index
  // direct bank access for vrgather / vcompress
  input  logic                        BanksDrainedD,              // no older vrf read request left in banks
  output logic                        DirectAccessD,              // a direct micro-op (e.g. vrgather/vcompress) asks for banks
  // vd elements the micro-op writes
  output logic [2:0]                  VdEEWD,                     // log2(EEW) of vd, 000 = 1b (mask)
  output logic                        VdWideD,                    // vd is 2*SEW (widening)
  output logic                        VMaskedD,                   // v0 masks the vd write
  output logic [1:0]                  VWriteElementsD,            // 00 below vl, 01 element 0, 10 mask result, 11 whole register
  // commit of the oldest micro-op
  output logic [P.VPU_QUEUEDEPTH-1:0] HeadOrderW,                 // order tag at queue head
  input logic                         HeadCompleteW,              // head sVRF entry has all its beats
  output logic                        CommitW,                    // write head entry to VRF and dequeue
  output logic                        VPUFrontEndBusyD
);

  logic        MicroVectorD;
  logic [4:0]  Vs1D, Vs2D;               // Vector Source 1 and 2
  logic [4:0]  VdD;                      // Vector Destination read (overwrite)
  logic [3:0]  MicroOpsD;                // micro-ops in the instruction: registers in the LMUL group, 1 for fractional LMUL
  logic        MicroOpNotLastD;
  logic        VHazardStallD;             // wait for all older vector instructions to write back
  logic        EUBusyStallD;              // no eligible EU is ready for the micro-op

  logic [2:0]  VEUTypeD;                  // type of EU an instruction needs (INT, FP, LSU)
  logic [4:0]  VOpClassD;                 // execution block requirement for EU
  logic [6:0]  VLSModeD;                  // addressing modes for load/store
  logic        Vs1EnD, Vs2EnD;            // vs1/vs2 field is a vector register, not scalar or imm
  logic        DirectReadD;               // vector instr requiring direct bank access (e.g. vrgather/vcompress)
  logic        DirectStallD;              // direct access stall (wait for bank drain or direct micro-op end)

  // Micro-ops: one per vd register, from LMUL in vtype; fractional LMUL fits in one register
  // A widening vd (EEW = 2*SEW) has EMUL = 2*LMUL, so when VdWideD = 1, each VTYPED gets twice its number of micro-ops
  logic        Vs1HalfD, Vs2HalfD;        // the source is SEW wide under a 2*SEW vd: next register every other micro-op
  always_comb
    case ({VdWideD, VTYPED[2:0]})
      4'b0_001: MicroOpsD = 4'd2; // m2
      4'b0_010: MicroOpsD = 4'd4; // m4
      4'b0_011: MicroOpsD = 4'd8; // m8
      4'b1_000: MicroOpsD = 4'd2; // m1 widening
      4'b1_001: MicroOpsD = 4'd4; // m2 widening
      4'b1_010: MicroOpsD = 4'd8; // m4 widening
      default:  MicroOpsD = 4'd1; // m1, mf2, mf4, mf8 (mf2 widening fills one vd register)
    endcase

  assign Vs1HalfD = VdWideD & (Vs1EEWD != VdEEWD);  // the second check is for the (.wv) forms
  assign Vs2HalfD = VdWideD & (Vs2EEWD != VdEEWD);


  vdecoder #(P) vdecoder(.clk, .reset, .VectorStallD, .VectorFlushD,
                         .InstrD, .STATUS_FS, .STATUS_VS, .VTYPED, .Vs1D, .Vs2D, .VdD, .VMD,
                         .Funct6D, .Funct3D, .VWriteIntD, .VWriteFPD, .VRegWriteD,
                         .VEUTypeD, .VOpClassD, .VLSModeD, .VReductionD, .Vs1EnD, .Vs2EnD, .DirectReadD,
                         .VdEEWD, .Vs2EEWD, .Vs1EEWD, .VdWideD, .VMaskedD, .VWriteElementsD,
                         .VALUSrcAD, .VALUSrcBD, .VALUResultSrcD, .VALUSelectD, .VSubD, .VRSubD, .VMaxD, .VUnsignedD, .VLaneSelectD,
                         .VShiftSelectD, .VMulSelectD, .VMulSignD,
                         .VFUnitD, .VFOpCtrlD, .VFToIntD, .VFOperandOrderD, .VFStaticRmD, .VFRmD,
                         .VFMoveD, .VFMergeD, .VScalarMoveD, .IllegalVPUInstrD,
                         .VsetD, .VsetvlD, .VsetivliD, .VTYPEImmD, .VMemRWD);

  // Only dispatch a vector instruction that will actually execute.  A flushed (wrong-path) or illegal instruction in
  // Decode must not reach an EU or the order queue: its result would arrive in Writeback with a cleared order tag that
  // never matches the queue head, so the EU waits forever for writeback and VPUBackEndBusyE stalls the pipeline.
  logic        DispatchVectorD;
  assign DispatchVectorD = VectorD & ~VectorFlushD & ~IllegalVPUInstrD;

  vdispatcher #(P) vdispatcher(.clk, .reset, .VectorStallD, .VectorFlushD,
                               .VectorD(DispatchVectorD), .Vs1D, .Vs2D, .VdD, .Vs1EnD, .Vs2EnD, .VEUTypeD, .VOpClassD, .VLSModeD,
                               .DirectReadD, .BanksDrainedD, .DirectAccessD, .DirectStallD,
                               .ControllerValidD, .ExecutionUnitReadyD,
                               .MicroVectorD, .Vs1FinalD, .Vs2FinalD, .VdFinalD, .MicroOpsD, .Vs1HalfD, .Vs2HalfD,
                               .MicroOpNotLastD, .MicroOpIndexD, .VHazardD(~InstrOrderQueueEmptyD), .VHazardStallD, .EUBusyStallD);

  // The controller must track the program order of vector instruction because they may finish out-of-order.
  // A queue records the issue order.  The queue is peaked to check for the next instruction to remove from the
  // queue when an instruction completes.  It is dequeued to commit.  Since only 1 vector instruction isussed
  // at a time the only match is guaranteed to the be the next instruction in program order.

  // MicroVectorD indicates when a new micro op is created by the dispatcher.  Use this to enqueue a new instruction into
  // queue.  A counter tracks the order.  The max number of entries = pipeline depth from Decode to Writeback (4) x
  // the number of Execution Units. = 4E. The bit width is clog2(4E). Note this queue can be converted into a scoreboard
  // or active list for out-of-order completion in a future implementation.


  logic                         InstrOrderQueueFullD;
  logic                         InstrOrderQueueEmptyD;

  assign EnqueueD = MicroVectorD & ~VectorStallD & ~DirectStallD;

  queue #(P.VPU_QUEUEDEPTH, P.VPU_QUEUEDEPTH) InstrOrderQueue(.clk, .reset, .enqueue(EnqueueD), .dequeue(CommitW),
                                                  .wdata(OrderD), .rdata(HeadOrderW), .full(InstrOrderQueueFullD), .empty(InstrOrderQueueEmptyD));

  counter #(P.VPU_QUEUEDEPTH) ordercounter(clk, reset, EnqueueD, OrderD);

  genvar i;
  for (i = 0; i < P.VPU_EU; i++) assign ExecutionUnitOrderD[i] = OrderD;

  assign CommitW = HeadCompleteW & ~InstrOrderQueueEmptyD & ~StallW;

  assign VPUFrontEndBusyD = InstrOrderQueueFullD | MicroOpNotLastD | (VWriteIntD & ~VsetD & ~InstrOrderQueueEmptyD) | VHazardStallD | DirectStallD | EUBusyStallD; // *** add other terms here, ie if the dispatcher cannot an issue instruction and it stalls decoder stage


endmodule
