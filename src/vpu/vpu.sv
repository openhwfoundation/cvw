///////////////////////////////////////////
// vpu.sv
//
// Written: Rose Thompson rose.thompson@skyworksinc.com
// Modified: 8/24/2026
//
// Purpose: Vector Processing Unit
//
// Documentation: RISC-V System on Chip Design Vol. 2
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2021-26 Harvey Mudd College & Oklahoma State University & Skyworks Solutions Inc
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

module vpu import cvw::*;  #(parameter cvw_t P) (
  input logic                       clk,
  input logic                       reset,
  // Hazards
  input logic                       VectorStallD, VectorStallE, StallM, StallW,             // stall signals (from HZU)
  input logic                       VectorFlushD, VectorFlushE, VectorFlushM, FlushW, // flush signals (from HZU)
  input logic                       StallE, FlushE, FlushM,                     // scalar pipeline, carries vset (from HZU)
  output logic                      VPUFrontEndBusyD,                           // Stall the decode stage (To HZU)
  output logic                      VPUBackEndBusyE,


  // TODO ***
  // Add CSRs between priv and VPU

  // Decode stage
  input logic [31:0]                InstrD,                                     // instruction (from IFU)
  input logic [P.XLEN-1:0]          PCD,                                        // Decode stage instruction address

  input logic                       VectorD,                                    // This instruction is a vector
  // Execute state
  input logic [P.XLEN-1:0]          ForwardedSrcAE, ForwardedSrcBE,             // Integer/FP input for convert, move (from IEU)
  input logic [P.XLEN-1:0]          R1D, R2D,                                   // Scalar rs1/rs2 read in Decode
  input logic [P.FLEN-1:0]          FRD1D,                                      // Scalar fs1 read in Decode (from FPU)
  output logic                      VReadFPD,                                   // .vf instruction reads fs1 (to FPU)
  output logic                      VWriteIntE,                                 // vset writes vl to rd (to IEU)
  // Memory stage
  // TODO *** Cannot use decoded control from IEU because the there are overlapping vector instructions?
  output logic [1:0]                VMemRWE, VMemRWM,                           // Memory read/write (to LSU): [1] = read, [0] = write
  output logic [2:0]                VSizeM,
  output logic [P.VLEN-1:0]         VWriteDataM,                                // Data to be written to memory (to LSU)
  output logic [P.XLEN-1:0]         VEUAdrE, VEUAdrM,                           // Address to be written to memory (to LSU)
  input logic [P.VLEN-1:0]          VReadDataM,                                // Read data (from LSU)
  output logic [P.XLEN-1:0]         VIntResM,                                   // vl for rd (to IEU)
  output logic                      IllegalVPUInstrD,                           // Is the instruction an illegal fpu instruction (to IFU)
  // Writeback stage
  output logic [P.XLEN-1:0]         VIEUFPResultFinalW,                         // Int or FP result for X or F regs
  // CSR state
  input logic [1:0]                 STATUS_FS,                                  // floating-point (FS) field in status register
  input logic [1:0]                 STATUS_VS,                                  // vector (VS) field in status register
  input logic [P.XLEN-1:0]          VTYPE_REGW,                                 // vtype
  input logic [P.XLEN-1:0]          VL_REGW,                                    // vl
  input logic [2:0]                 FRM_REGW,                                   // rounding mode
  // CSR updates from vset
  output logic                      WriteVLVTYPEM,                              // vset writes vl and vtype
  output logic [P.XLEN-1:0]         NewVLM,
  output logic [7:0]                NewVTYPEM,
  output logic                      NewVILLM,
  output logic                      ClearVSTARTM                                // vector instruction resets vstart
);

  // vector floating point datapath parameters FP extracted from P
  `include "vfpu-parameter-defs.vh"

  logic [4:0] Vs1FinalD, Vs2FinalD;               // Vector Source 1 and 2
  logic [4:0] VdFinalD;                      // Vector Destination read (overwrite)
  logic       VMD;                            // 0 = mask enabled; 1 mask disabled
  logic [5:0] Funct6D;
  logic [2:0] Funct3D;
  logic       VWriteIntD;                     // writes integer register
  logic       VWriteFPD;                      // writes floating-point register *** wire to FPU
  logic       VRegWriteD;
  logic [1:0] VALUSrcAD;
  logic       VALUSrcBD;
  logic       VALUResultSrcD;
  logic [2:0] VALUSelectD;
  logic       VSubD;
  logic       VRSubD;
  logic       VMaxD;
  logic       VUnsignedD;
  logic [2:0] VLaneSelectD;                   // vlane result select
  logic [1:0] VShiftSelectD;                  // vlane shift: 00 sll, 10 srl, 11 sra
  logic [2:0] VFUnitD, VFOpCtrlD;             // vflane unit and operation control *** wire to vfeu
  logic       VFToIntD;                       // convert to integer
  logic [1:0] VFOperandOrderD;                // vflane operand order
  logic       VFStaticRmD;                    // VFRmD replaces frm (true for cvt)
  logic [2:0] VFRmD;                          // rounding mode of vfcvt.rtz and vfncvt.rod
  logic       VFMoveD, VFMergeD;              // vfmv/vfmerge, vfmerge
  logic       VScalarMoveD;                   // element 0 only (vmv.s.x, vfmv.s.f, vmv.x.s, vfmv.f.s)
  logic       VReductionD;                    // reduction
  logic [2:0] Vs2EEWD, Vs1EEWD;               // log2(EEW) of vs2 and vs1, 000 = mask
  logic [1:0] VMulSelectD;                    // vmul result: 00 low, 01 high (vmulh*), 10 widening (vwmul*)
  logic [1:0] VMulSignD;                      // vmul signedness: {vs1 signed, vs2 signed}
  logic        VsetD;                         // vsetvli, vsetivli, or vsetvl
  logic        VsetvlD;                       // vsetvl (vtype from rs2)
  logic        VsetivliD;                     // vsetivli (AVL from the uimm5)
  logic [10:0] VTYPEImmD;                     // vtype immediate
  logic [1:0]  VMemRWD;                       // vector memory read/write: [1] = read, [0] = write
  logic [P.XLEN-1:0] VTYPED;                  // vtype seen by Decode, forwarded from an older vset
  logic [P.XLEN-1:0] VLD;                     // vl seen by Decode, forwarded from an older vset
  logic [P.VLEN-1:0] v0D;

  logic [P.XLEN-1:0] VIEUResultToScalarW [P.VPU_INT_EU-1:0];

  //logic       IllegalVPUInstrD;

  logic [P.VPU_EU-1:0] ControllerValidD;
  logic [P.VPU_EU-1:0] ExecutionUnitReadyD;
  logic [P.VPU_EU-1:0] ExecutionUnitResultValidW;
  logic [P.VPU_QUEUEDEPTH-1:0] ExecutionUnitOrderW [P.VPU_EU-1:0];
  logic [P.VPU_QUEUEDEPTH-1:0] ExecutionUnitOrderD [P.VPU_EU-1:0];

  localparam BEATBITLEN = $clog2((P.VLEN/P.ELEN) + 1);
  logic [P.VPU_BLEN-1:0] VRD1D [P.VPU_BANKS-1:0], VRD2D [P.VPU_BANKS-1:0], VRD3D [P.VPU_BANKS-1:0]; // beat from each VRF bank
  logic [P.VPU_BLEN-1:0] EUVRD1D [P.VPU_EU-1:0], EUVRD2D [P.VPU_EU-1:0], EUVRD3D [P.VPU_EU-1:0];      // beat of each EU's request

  logic            VRegWriteW, RegWriteW;
  logic [P.VPU_QUEUEDEPTH-1:0] HeadOrderW;
  logic            HeadCompleteW, HeadVRegWriteW, CommitW;
  logic [4:0]      HeadVdW;
  logic [P.VLEN-1:0] HeadDataW;
  genvar i;

  logic [P.VPU_EU-1:0] VIEURegWriteW, VIEUVRegWriteW;
  logic [4:0]              VIEUVdFinalW [P.VPU_EU-1:0];
  logic [P.VPU_EU-1:0]     VIEUBeatValidW;
  logic [BEATBITLEN-1:0]   VIEUBeatW [P.VPU_EU-1:0];
  logic [P.VPU_INT_BLEN-1:0] VIEUResultW [P.VPU_EU-1:0];
  logic [P.VPU_INT_BLEN/8-1:0] VIEUByteMaskW [P.VPU_EU-1:0];
  logic                        EnqueueD;
  logic [P.VPU_QUEUEDEPTH-1:0] OrderD;
  logic [P.VPU_BANKS-1:0]      OldVdValid;                 // bank's vd beat fills an sVRF entry; keeps inactive elements (needed for chaining)
  logic [P.VPU_QUEUEDEPTH-1:0] OldVdOrder [P.VPU_BANKS-1:0];
  logic [P.VPU_BLEN/8-1:0]     ActiveBankMask [P.VPU_BANKS-1:0]; // active bytes aligned with bank's old vd beat
  logic [P.VLEN/8-1:0]         ActiveByteMaskD;            // bytes of vd that the micro-op writes
  logic [2:0]                  MicroOpIndexD;
  logic [2:0]                  VdEEWD;
  logic                        VdWideD;                    // vd is 2*SEW (widening)
  logic                        VWideHalfD;                 // widening micro-op that takes the high half of its sources
  logic                        VMaskedD;
  logic [1:0]                  VWriteElementsD;
  logic                        BanksDrainedD, DirectAccessD; // direct bank access for vrgather / vcompress
  logic [4:0]                  DirectVs1D, DirectVs2D;

  // divide into control and data path

  // decoder inputs
  // InstrD and VectorD
  // outputs the controls and a valid for this specific vector instruction

  // some of the comments shall move to the hazard unit when implemented.
  // the controller directs this vector instruction to a vector Execution Unit (EU) and reads the VRF.
  // If all the EUs are currently operating on an instruction and cannot take a new instruction, then
  // the controller waits by asserting VPUFrontEndBusyD.
  // VPUFrontEndBusyD is used by the hazard unit to stall the front end.
  // When transitioning from scalar to vector instructions, if the scalar takes a long time such as div or load miss,
  // the VPU must be delayed to ensure inorder commit.  VectorStallE, StallM, and StallW need to post pone the progress of
  // vector instruction progress under this condiction.


  vcontroller #(P) vcontroller(.clk, .reset, .VectorStallD, .VectorFlushD, .StallW,
                               .InstrD, .VectorD, .STATUS_FS, .STATUS_VS, .VTYPED, .Vs1FinalD, .Vs2FinalD, .VdFinalD,
                               .VMD, .Funct6D, .Funct3D, .VWriteIntD, .VWriteFPD, .VRegWriteD, .VALUSrcAD, .VALUSrcBD,
                               .VALUResultSrcD, .VALUSelectD, .VSubD, .VRSubD, .VMaxD, .VUnsignedD, .VLaneSelectD, .VShiftSelectD, .VMulSelectD, .VMulSignD,
                               .VFUnitD, .VFOpCtrlD, .VFToIntD, .VFOperandOrderD, .VFStaticRmD, .VFRmD,
                               .VFMoveD, .VFMergeD, .VScalarMoveD, .VReductionD, .Vs2EEWD, .Vs1EEWD,
                               .IllegalVPUInstrD, .VMemRWD, .VsetD, .VsetvlD, .VsetivliD, .VTYPEImmD,
                               .ControllerValidD, .ExecutionUnitReadyD,
                               .ExecutionUnitOrderD, .EnqueueD, .OrderD, .MicroOpIndexD, .BanksDrainedD, .DirectAccessD, .VdEEWD, .VdWideD, .VMaskedD, .VWriteElementsD,
                               .HeadOrderW, .HeadCompleteW, .CommitW,
                               .VPUFrontEndBusyD);



  // *** BLEN should be ELEN * max lanes across EU types when the other EUs are added
  // *** byte enables are all ones until masking is added
  for (i = P.VPU_INT_EU; i < P.VPU_EU; i++) assign VIEUByteMaskW[i] = '1;

  // Old vd streams from VRF banks and fills micro-op's sVRF entry before its result beats arrive
  vactivemask #(P.VLEN) vactivemask(.VLD(VLD[$clog2(P.VLEN):0]), .VdEEWD, .MicroOpIndexD, .VMaskedD, .VWriteElementsD, .v0D,
                                   .ActiveByteMaskD);

  // bank i reads old vd i cycles after dispatch, so its slice of the active mask waits i cycles
  for (i = 0; i < P.VPU_BANKS; i++) begin : activedelay
    logic [P.VPU_BLEN/8-1:0] Delay [i:0];
    assign Delay[0] = ActiveByteMaskD[i*P.VPU_BLEN/8 +: P.VPU_BLEN/8];
    for (genvar j = 1; j <= i; j++) flopenr #(P.VPU_BLEN/8) delayreg(clk, reset, ~VectorStallE, Delay[j-1], Delay[j]);
    assign ActiveBankMask[i] = Delay[i];
  end

  svrf #(P.VLEN, P.VPU_INT_BLEN, P.VPU_EU, P.VPU_QUEUEDEPTH, BEATBITLEN) svrf(.clk, .reset,
                              .BeatValidW(VIEUBeatValidW), .LastBeatW(ExecutionUnitResultValidW), .VRegWriteW(VIEUVRegWriteW),
                              .OrderW(ExecutionUnitOrderW), .BeatW(VIEUBeatW), .ResultBeatW(VIEUResultW), .ByteMaskW(VIEUByteMaskW),
                              .VdW(VIEUVdFinalW), .OldVdValidW(OldVdValid), .OldVdOrderW(OldVdOrder), .OldVdDataW(VRD3D),
                              .ActiveByteMaskW(ActiveBankMask),
                              .HeadOrderW, .CommitW, .HeadCompleteW, .HeadVRegWriteW, .HeadVdW, .HeadDataW);

  assign VRegWriteW = CommitW & HeadVRegWriteW;

  // *** registers come from the gather / compress EU when it is added
  assign DirectVs1D = '0;
  assign DirectVs2D = '0;

  vregfile #(P) vregfile(.clk, .reset, .VectorStallE,
                              .Vs1D(Vs1FinalD), .Vs2D(Vs2FinalD), .VdD(VdFinalD), .OldVdD(EnqueueD), .OrderD, .EUD(ControllerValidD),
                              .DirectAccessD, .DirectVs1D, .DirectVs2D, .BanksDrainedD,
                              .VRD1(VRD1D), .VRD2(VRD2D), .VRD3(VRD3D), .EUVRD1(EUVRD1D), .EUVRD2(EUVRD2D), .EUVRD3(EUVRD3D),
                              .OldVdValid, .OldVdOrder, .V0(v0D),
                              .VRegWriteW, .VdW(HeadVdW), .DataW(HeadDataW), .ByteMaskW('1));


  // a widening micro-op writes one vd register from half a source register
  // odd micro-ops take the higher half and even micro-ops take the lower half
  assign VWideHalfD = VdWideD & MicroOpIndexD[0];

  for(i = 0; i < P.VPU_INT_EU; i++) begin : vieu
    vieu #(P) vieu(.clk, .reset, .VectorStallE, .StallM, .StallW, .VectorFlushE, .VectorFlushM, .FlushW,
                   .ExecutionUnitResultValidW(ExecutionUnitResultValidW[i]),
                   .InstrD, .PCD, .ExecutionUnitOrderD(ExecutionUnitOrderD[i]), .ExecutionUnitOrderW(ExecutionUnitOrderW[i]),
                   .ControllerValidD(ControllerValidD[i]), .ExecutionUnitReadyD(ExecutionUnitReadyD[i]), .VMD, .Funct3D, .Funct6D,
                   .VdFinalD, .RegWriteD(VWriteIntD), .VRegWriteD, .VALUSrcAD, .VALUResultSrcD, .VSEWD(VTYPED[5:3]), .VALUSelectD, .VSubD, .VRSubD, .VMaxD, .VUnsignedD,
                   .VLaneSelectD, .VShiftSelectD, .VMulSelectD, .VMulSignD, .VdWideD, .VWideHalfD, .VLD(VLD[$clog2(P.VLEN):0]),
                   .VRD1D(EUVRD1D[i]), .VRD2D(EUVRD2D[i]), .VRD3D(EUVRD3D[i]), .v0D, .R1D, .VIEUResultToScalarW(VIEUResultToScalarW[i]),
                   .VIEUResultW(VIEUResultW[i]), .VIEURegWriteW(VIEURegWriteW[i]), .VIEUVRegWriteW(VIEUVRegWriteW[i]), .VIEUByteMaskW(VIEUByteMaskW[i]),
                   .VIEUBeatValidW(VIEUBeatValidW[i]), .VIEUBeatW(VIEUBeatW[i]), .VIEUVdFinalW(VIEUVdFinalW[i]));
  end

  // vector load/store interface: exactly one (P.VPU_LSU_EU == 1), at EU index P.VPU_INT_EU
  // *** should take the vs3 stream, keeping simple for now
  for(i = 0; i < P.VPU_LSU_EU; i++) begin : vlsuif
    vlsuif #(P) vlsuif(.clk, .reset, .VectorStallE, .StallM, .StallW, .VectorFlushE, .VectorFlushM, .FlushW,
                       .R1D, .VWidthD(InstrD[14:12]), .VdFinalD,
                       .ValidD(ControllerValidD[i+P.VPU_INT_EU]), .ReadyD(ExecutionUnitReadyD[i+P.VPU_INT_EU]),
                       .ExecutionUnitOrderD(ExecutionUnitOrderD[i+P.VPU_INT_EU]),
                       .ExecutionUnitOrderW(ExecutionUnitOrderW[i+P.VPU_INT_EU]),
                       .BeatValidW(VIEUBeatValidW[i+P.VPU_INT_EU]), .LastBeatW(ExecutionUnitResultValidW[i+P.VPU_INT_EU]),
                       .BeatW(VIEUBeatW[i+P.VPU_INT_EU]), .VResultW(VIEUResultW[i+P.VPU_INT_EU]),
                       .VdW(VIEUVdFinalW[i+P.VPU_INT_EU]), .VRegWriteW(VIEUVRegWriteW[i+P.VPU_INT_EU]),
                       .VMemRWD, .Vs3D(P.VLEN'(VRD3D[0])), .VMemRWE, .VMemRWM, .VWriteDataM, .VEUAdrE, .VEUAdrM, .VSizeM, .VReadDataM);

    //assign VIEUResultToScalarW[i+P.VPU_INT_EU] = '0;
    assign VIEURegWriteW[i+P.VPU_INT_EU] = '0;
  end

  for(i = 0; i < P.VPU_FP_EU; i++) begin : vfeu
    localparam EU = i + P.VPU_INT_EU + P.VPU_LSU_EU;
    vfeu #(P, FP) vfeu(.clk, .reset, .VectorStallE, .StallM, .StallW, .VectorFlushE, .VectorFlushM, .FlushW,
                       .ControllerValidD(ControllerValidD[EU]), .ExecutionUnitReadyD(ExecutionUnitReadyD[EU]),
                       .ExecutionUnitResultValidW(ExecutionUnitResultValidW[EU]),
                       .ExecutionUnitOrderD(ExecutionUnitOrderD[EU]), .ExecutionUnitOrderW(ExecutionUnitOrderW[EU]),
                       .VMD, .VALUSrcAD, .VFUnitD, .VFOpCtrlD, .VFToIntD, .VFOperandOrderD, .VFStaticRmD, .VFRmD,
                       .VFMoveD, .VFMergeD, .VScalarMoveD, .VReductionD, .VdEEWD, .Vs2EEWD, .Vs1EEWD,
                       .MicroOpD(MicroOpIndexD), .VLD, .FrmD(FRM_REGW), .VdFinalD, .VRegWriteD,
                       .VRD1D, .VRD2D, .VRD3D, .v0D, .FRD1D,
                       .VFEUResultW(VIEUResultW[EU]),
                       .VFEUBeatValidW(VIEUBeatValidW[EU]), .VFEUBeatW(VIEUBeatW[EU]),
                       .VFEUVRegWriteW(VIEUVRegWriteW[EU]), .VFEUVdFinalW(VIEUVdFinalW[EU]));
    assign VIEURegWriteW[EU] = '0;  // *** don't write scalar reg yet so tied to 0
  end

  // .vf reads fs1 in Decode; the FPU stalls it until an older write to fs1 reaches the register file
  assign VReadFPD = (InstrD[6:0] == 7'b1010111) & (InstrD[14:12] == 3'b101);



  or_rows #(P.VPU_INT_EU, P.XLEN) VIEUFPResultAOMux(.a(VIEUResultToScalarW), .y(VIEUFPResultFinalW));
  //or_rows #(P.VPU_INT_EU, 5) RdAOMux(.a(VIEURegWriteW), .y(VRdFinalW));
  assign RegWriteW = | VIEURegWriteW;


  assign VPUBackEndBusyE = (~&ExecutionUnitReadyD) & ~VPUFrontEndBusyD;

  // vset runs in the scalar pipeline; vconfig computes vl and vtype in Execute and forwards vtype to Decode
  // vmv.x.s, vcpop.m, vfirst.m write rd: once the VPU has drained, the result is computed in Decode and carried down the
  // scalar pipeline to rd like vl from vset.  vmv.x.s reads element 0 of vs2 and sign-extends it from SEW; SEW > XLEN
  // keeps the low XLEN bits.  *** vcpop.m and vfirst.m need their own result; only vmv.x.s is computed here
  logic              VUnaryWriteIntD, VUnaryWriteIntE, VUnaryWriteIntM, VsetWriteIntE;
  logic [63:0]       Element0D;
  logic [P.XLEN-1:0] VUnaryResE, VUnaryResM;

  assign VUnaryWriteIntD = VWriteIntD & ~VsetD & ~IllegalVPUInstrD;

  always_comb
    case (VTYPED[4:3])
      2'b00:   Element0D = {{56{VRD2D[0][7]}},  VRD2D[0][7:0]};
      2'b01:   Element0D = {{48{VRD2D[0][15]}}, VRD2D[0][15:0]};
      2'b10:   Element0D = {{32{VRD2D[0][31]}}, VRD2D[0][31:0]};
      default: Element0D = 64'(signed'(VRD2D[0][P.ELEN-1:0]));
    endcase

  flopenrc #(1+P.XLEN) VUnaryEReg(clk, reset, FlushE, ~StallE, {VUnaryWriteIntD, Element0D[P.XLEN-1:0]}, {VUnaryWriteIntE, VUnaryResE});
  flopenrc #(1+P.XLEN) VUnaryMReg(clk, reset, FlushM, ~StallM, {VUnaryWriteIntE, VUnaryResE},             {VUnaryWriteIntM, VUnaryResM});

  vconfig #(P) vconfig(.clk, .reset, .StallE, .FlushE, .StallM, .FlushM,
                       .VsetD, .VsetvlD, .VsetivliD, .VTYPEImmD, .Rs1D(InstrD[19:15]), .RdD(InstrD[11:7]), .VTYPED, .VLD,
                       .ForwardedSrcAE, .ForwardedSrcBE, .VWriteIntE(VsetWriteIntE), .VTYPE_REGW, .VL_REGW,
                       .WriteVLVTYPEM, .NewVLM, .NewVTYPEM, .NewVILLM);

  assign VWriteIntE = VsetWriteIntE | VUnaryWriteIntE;
  mux2 #(P.XLEN) vintresmux(NewVLM, VUnaryResM, VUnaryWriteIntM, VIntResM);

  // TODO: every vector instruction resets vstart; only vset, which reaches the scalar Memory stage, does so for now
  assign ClearVSTARTM = WriteVLVTYPEM;

endmodule
