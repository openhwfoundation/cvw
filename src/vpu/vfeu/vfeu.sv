///////////////////////////////////////////
// vfeu.sv
//
// Written: Georgia Tai ytai@g.hmc.edu
// Created: 11 October 2026
// Modified: 11 November 2026
//
// Purpose: Vector floating-point execution unit.
//
// Documentation: TODO: RISC-V System on Chip Design Volume 2
////
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2021-26 Harvey Mudd College & Skyworks Solutions Inc.
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
//
////////////////////////////////////////////////////////////////////////////////////////////////

module vfeu import cvw::*, fpu_pkg::*;  #(parameter cvw_t P, parameter fpu_t FP) (
  input  logic                         clk, reset,
  // Hazards
  input  logic                         VectorStallE, StallM, StallW,
  input  logic                         VectorFlushE, VectorFlushM, FlushW,
  // Flow control
  input  logic                         ControllerValidD,         // controller has a micro-op for vfeu
  output logic                         ExecutionUnitReadyD,      // vfeu takes a micro-op this cycle
  output logic                         ExecutionUnitResultValidW, // last beat of the micro-op (to sVRF)
  input  logic [P.VPU_QUEUEDEPTH-1:0]  ExecutionUnitOrderD,      // sVRF entry of the micro-op
  output logic [P.VPU_QUEUEDEPTH-1:0]  ExecutionUnitOrderW,      // sVRF entry the result writes
  // Control from the controller
  input  logic                         VMD,                      // 0 = mask enabled, 1 mask disabled
  input  logic [1:0]                   VALUSrcAD,                // 10: fs1 replaces vs1
  input  logic [2:0]                   VFUnitD, VFOpCtrlD,       // vflane unit and operation control
  input  logic                         VFToIntD,                 // convert to integer
  input  logic [1:0]                   VFOperandOrderD,          // vflane operand order
  input  logic                         VFStaticRmD,              // VFRmD replaces frm (true for cvt)
  input  logic [2:0]                   VFRmD,                    // rounding mode of vfcvt.rtz and vfncvt.rod
  input  logic                         VFMoveD, VFMergeD,        // vfmv/vfmerge, vfmerge
  input  logic                         VScalarMoveD,             // element 0 only
  input  logic                         VReductionD,              // reduction: serial in lane 0, vd and vs1 are element 0
  input  logic [2:0]                   VdEEWD, Vs2EEWD, Vs1EEWD, // log2(EEW), 000 = mask
  input  logic [2:0]                   MicroOpD,                 // register of the group
  input  logic [P.XLEN-1:0]            VLD,                      // vl
  input  logic [2:0]                   FrmD,                     // frm
  input  logic [4:0]                   VdFinalD,                 // vd register of the micro-op
  input  logic                         VRegWriteD,               // writes vd, TODO: cleared on all but the last reduction micro-op
  // Operands
  input  logic [P.VPU_BLEN-1:0]        VRD1D [P.VPU_BANKS-1:0],  // vs1, bank b arrives b cycles after capture
  input  logic [P.VPU_BLEN-1:0]        VRD2D [P.VPU_BANKS-1:0],  // vs2
  input  logic [P.VPU_BLEN-1:0]        VRD3D [P.VPU_BANKS-1:0],  // old vd
  input  logic [P.VLEN-1:0]            v0D,                      // mask v0
  input  logic [P.FLEN-1:0]            FRD1D,                    // fs1 for .vf
  // Results
  output logic [P.VPU_INT_BLEN-1:0]    VFEUResultW,              // result bank (to sVRF)
  output logic                         VFEUBeatValidW,           // result bank is valid
  output logic [$clog2((P.VLEN/P.ELEN) + 1)-1:0] VFEUBeatW,      // bank number of result
  output logic [4:0]                   VFEUSetFflagsM,           // fflags of the micro-op, as its last beat enters W
  output logic                         VFEUVRegWriteW,           // writes vd
  output logic [4:0]                   VFEUVdFinalW              // vd register of the result
);

  localparam LOGLANES = $clog2(P.VPU_FP_LANES);
  localparam LOGVLEN  = $clog2(P.VLEN);
  localparam BEATW    = $clog2(P.VLEN/16);                     // beat index width (16-bit reduction has most beats)
  localparam SVRFBEATW = $clog2((P.VLEN/P.ELEN) + 1);          // sVRF bank number width
  localparam LOGBLEN  = $clog2(P.VPU_INT_BLEN);                // sVRF bank width, TODO: fix to BLEN across EU types

  logic                       CaptureD;
  logic [P.VPU_BANKS-1:0]     CaptureBankD;                    // VRF bank b of the captured micro-op is at the read ports
  logic                       FsmReadyD;                       // vieufsm is ready, before the E stall
  logic                       LocalStallE;
  logic                       BubbleM;                         // E holds its beat while M moves on
  logic                       DivBusyE;                        // a lane is dividing, so E holds
  logic                       DivStartE, DivStartedE;          // the lanes start one divide per beat

  logic [BEATW-1:0]           BeatE;                           // beat of the micro-op
  logic [BEATW-1:0]           BeatM;
  logic [BEATW-1:0]           LastBeatD, LastBeatE;            // index of the last beat
  logic                       ExecutionUnitResultValidE, ExecutionUnitResultValidM;
  logic                       BeatValidE, BeatValidM, BeatValidW;
  logic                       ResultValidW;                    // last beat in W
  logic                       BeatDoneE, BeatDoneM;            // beat leaves E or M
  logic [2:0]                 BeatEEWD, BeatEEWE, BeatEEWM;    // EEW that sets the elements in a micro-op
  logic [LOGVLEN-1:0]         ElementBaseE;                    // element of lane 0 in the register
  logic [LOGVLEN-1:0]         GroupBaseE;                      // first element of the register in the group
  logic [LOGVLEN-1:0]         MaskBeatM, VdBeatM;              // beat position in vd
  logic [SVRFBEATW-1:0]       VdBankM, BankW;                  // sVRF bank the beat writes
  logic [P.VPU_FP_BLEN-1:0]   VRD1SelectedE, VRD2SelectedE, VRD3SelectedE; // elements of the beat

  // Lane controls from the decoder
  logic [2:0]                 VFUnitE, VFOpCtrlE;
  logic                       VFToIntE;
  logic [1:0]                 VFOperandOrderE;
  logic [2:0]                 FrmFinalD, FrmFinalE;            // frm or rounding mode of rtz/rod converts
  logic [1:0]                 VALUSrcAE;
  logic                       VFMoveE, VFMergeE, VScalarMoveE;
  logic                       FmaOpE, DivOpE, CvtOpE, CmpOpE, SgnOpE, ClassOpE, RecOpE;
  logic                       SignExtE;                        // signed integer source of cvt
  logic                       VReductionE, VReductionM;
  logic                       ReductionStartedE;               // an element of the reduction has been through E
  logic                       VME;

  logic [2:0]                 VdEEWE, Vs2EEWE, Vs1EEWE, VdEEWM;
  logic [2:0]                 MicroOpE, MicroOpM;
  logic [4:0]                 VdFinalE, VdFinalM;
  logic                       VRegWriteE, VRegWriteM;
  logic [P.VPU_QUEUEDEPTH-1:0] ExecutionUnitOrderE, ExecutionUnitOrderM;

  logic [P.VLEN-1:0]          VRD1E, VRD2E, VRD3E, v0E;
  logic [P.FLEN-1:0]          FRD1E;
  logic [P.XLEN-1:0]          VLE;
  logic [P.VPU_FP_LANES-1:0]  ActiveE, ActiveM;                // element is in the body and unmasked

  logic [15:0]                ScalarHE;                        // fs1 as half, canonical NaN if not NaN-boxed
  logic [31:0]                ScalarSE;                        // fs1 as single, canonical NaN if not NaN-boxed
  logic [P.ELEN-1:0]          ScalarDE, ScalarE;

  logic [P.VPU_FP_BLEN-1:0]   BeatResultM;
  logic [4:0]                 LaneFlagsM [P.VPU_FP_LANES-1:0];
  logic [4:0]                 BeatFlagsM, FlagsNextM, FlagsW;  // flags of this beat, of the micro-op so far
  logic [P.VPU_FP_LANES-1:0]  LaneDivBusyE;
  logic [P.VLEN-1:0]          OldVdM;
  logic [P.VLEN-1:0]          VdResultM [7:0];                 // beat demuxed to its place in vd, indexed by log2(VdEEW)
  logic [P.VLEN-1:0]          VdWriteEnableM [7:0];            // bits of vd the beat writes
  logic [P.VLEN-1:0]          OldResultM, ResultNextM, ResultW;

  genvar                      i, j, e, b;

  // Local hazard unit
  assign LocalStallE = VectorStallE | DivBusyE | StallM;
  assign BubbleM     = LocalStallE & ~StallM;

  // Beat sequencing: one element per lane, so the beat count depends on EEW
  // TODO: vieufsm is ready during a stall, so vfeu guards it until a shared EU FSM
  vieufsm #(BEATW) vieufsm(.clk, .reset, .VectorFlushE, .LocalStallE, .ControllerValidD(ControllerValidD & ~LocalStallE),
    .LastBeatE, .ExecutionUnitReadyD(FsmReadyD), .CaptureD, .BeatE, .ExecutionUnitResultValidE, .BeatValidE);
  assign ExecutionUnitReadyD = FsmReadyD & ~LocalStallE;
  assign BeatDoneE           = BeatValidE & ~LocalStallE;

  // The wider of vd and vs2 sets EEW width in a micro-op
  // Reduction runs serially in lane 0
  assign BeatEEWD  = (VdEEWD > Vs2EEWD & ~VReductionD) ? VdEEWD : Vs2EEWD;
  assign LastBeatD = {BEATW{1'b1}} >> (BeatEEWD - 3'd4 + (VReductionD ? 3'd0 : 3'(LOGLANES)));

  // Frm, or the static rounding mode of the rtz and rod converts
  mux2 #(3) frmmux(FrmD, VFRmD, VFStaticRmD, FrmFinalD);

  // Operands stream from the VRF one bank per cycle; a beat uses at most one bank, so beats never pass the stream
  assign CaptureBankD[0] = CaptureD;
  for (b = 0; b < P.VPU_BANKS; b++) begin : operandbanks
    if (b > 0) flopenr #(1) capturebankreg(clk, reset, ~VectorStallE, CaptureBankD[b-1], CaptureBankD[b]);
    flopenr #(P.VPU_BLEN) VRD1EReg(clk, reset, CaptureBankD[b] & ~VectorStallE, VRD1D[b], VRD1E[b*P.VPU_BLEN +: P.VPU_BLEN]);
    flopenr #(P.VPU_BLEN) VRD2EReg(clk, reset, CaptureBankD[b] & ~VectorStallE, VRD2D[b], VRD2E[b*P.VPU_BLEN +: P.VPU_BLEN]);
    flopenr #(P.VPU_BLEN) VRD3EReg(clk, reset, CaptureBankD[b] & ~VectorStallE, VRD3D[b], VRD3E[b*P.VPU_BLEN +: P.VPU_BLEN]);
  end
  flopenrc #(P.VLEN) v0EReg  (clk, reset, VectorFlushE, CaptureD, v0D,   v0E);
  flopenrc #(P.FLEN) FRD1EReg(clk, reset, VectorFlushE, CaptureD, FRD1D, FRD1E);
  flopenrc #(P.XLEN) VLEReg  (clk, reset, VectorFlushE, CaptureD, VLD,   VLE);

  flopenrc #(40+BEATW+P.VPU_QUEUEDEPTH) ControlRegE(clk, reset, VectorFlushE, CaptureD,
    {VFUnitD, VFOpCtrlD, VFToIntD, VFOperandOrderD, FrmFinalD, VALUSrcAD, VFMoveD, VFMergeD, VScalarMoveD, VReductionD, VMD,
     VdEEWD, Vs2EEWD, Vs1EEWD, BeatEEWD, MicroOpD, VdFinalD, VRegWriteD, LastBeatD, ExecutionUnitOrderD},
    {VFUnitE, VFOpCtrlE, VFToIntE, VFOperandOrderE, FrmFinalE, VALUSrcAE, VFMoveE, VFMergeE, VScalarMoveE, VReductionE, VME,
     VdEEWE, Vs2EEWE, Vs1EEWE, BeatEEWE, MicroOpE, VdFinalE, VRegWriteE, LastBeatE, ExecutionUnitOrderE});

  assign {RecOpE, ClassOpE, SgnOpE, CmpOpE, CvtOpE, DivOpE, FmaOpE} = 7'b0000001 << VFUnitE;
  assign SignExtE = CvtOpE & VFOpCtrlE[2] & VFOpCtrlE[0];

  // .vf, fs1 is NaN-box checked against its EEW
  assign ScalarHE = &FRD1E[P.FLEN-1:16] ? FRD1E[15:0] : 16'h7E00;

  if (P.FLEN > 32) begin : sboxed
    assign ScalarSE = &FRD1E[P.FLEN-1:32] ? FRD1E[31:0] : 32'h7FC00000;
  end else begin : sonly
    assign ScalarSE = FRD1E[31:0];
  end

  if (P.ELEN == 64 & P.FLEN > 64) begin : dboxed
    assign ScalarDE = &FRD1E[P.FLEN-1:64] ? FRD1E[63:0] : 64'h7FF8000000000000;
  end else if (P.ELEN == 64 & P.FLEN == 64) begin : donly
    assign ScalarDE = FRD1E[63:0];
  end else begin : nod                                         // no 64-bit elements
    assign ScalarDE = '0;
  end

  // Vs1EEWE: 100 half, 101 single, 110 double
  mux3 #(P.ELEN) scalarmux(P.ELEN'(ScalarHE), P.ELEN'(ScalarSE), ScalarDE, Vs1EEWE[1:0], ScalarE);

  // lane i takes element[ElementBaseE + i] of each register
  assign ElementBaseE = VReductionE ? LOGVLEN'(BeatE) : LOGVLEN'(BeatE) << LOGLANES;
  assign GroupBaseE   = LOGVLEN'(MicroOpE) << (5'(LOGVLEN) - 5'(BeatEEWE));

  // Divide starts once per beat, so a lane that finishes early should not restart
  assign DivStartE = BeatValidE & ~DivStartedE;
  flopenr #(1) DivStartedEReg(clk, reset, ~StallM, LocalStallE & BeatValidE, DivStartedE);

  // First active element of a reduction
  flopenr #(1) ReductionStartedEReg(clk, reset | (CaptureD & MicroOpD == '0), BeatDoneE & ActiveE[0], 1'b1, ReductionStartedE);

  // Elements of the beat, each register shifts lane 0's element to bit 0
  assign VRD1SelectedE = P.VPU_FP_BLEN'(VRD1E >> (VReductionE ? '0 : ElementBaseE << Vs1EEWE));  // a reduction reads vs1[0]
  assign VRD2SelectedE = P.VPU_FP_BLEN'(VRD2E >> (ElementBaseE << Vs2EEWE));
  assign VRD3SelectedE = P.VPU_FP_BLEN'(VRD3E >> (ElementBaseE << VdEEWE));

  for (i = 0; i < P.VPU_FP_LANES; i++) begin : lane
    logic [LOGVLEN-1:0] ElementE, GroupElementE;
    logic [P.ELEN-1:0]  VRD1ElemE, VRD2ElemE, VRD3ElemE, VSrcAE, VSrcBE;
    logic               MaskBitE, ScalarSelE;
    logic [4:0]         VfFlgM;

    assign ElementE      = ElementBaseE + LOGVLEN'(i);
    assign GroupElementE = GroupBaseE + ElementE;

    // Lane i's element (log2(EEW) 011, 100, 101, 110 = 8, 16, 32, 64 bits)
    mux4 #(P.ELEN) vrd1mux(P.ELEN'(VRD1SelectedE[i*8 +: 8]),
                           P.ELEN'(VRD1SelectedE[i*16 +: 16]),
                           P.ELEN'(VRD1SelectedE[i*32 +: 32]),
                           VRD1SelectedE[i*P.ELEN +: P.ELEN], Vs1EEWE[1:0] + 2'd1, VRD1ElemE);
    // vs2 is sign-extended from EEW for a signed integer convert (fcvt only sign-extends 32/64-bit integers)
    mux4 #(P.ELEN) vrd2mux(P.ELEN'(signed'({SignExtE & VRD2SelectedE[i*8+7],   VRD2SelectedE[i*8 +: 8]})),
                           P.ELEN'(signed'({SignExtE & VRD2SelectedE[i*16+15], VRD2SelectedE[i*16 +: 16]})),
                           P.ELEN'(signed'({SignExtE & VRD2SelectedE[i*32+31], VRD2SelectedE[i*32 +: 32]})),
                           VRD2SelectedE[i*P.ELEN +: P.ELEN], Vs2EEWE[1:0] + 2'd1, VRD2ElemE);
    mux4 #(P.ELEN) vrd3mux(P.ELEN'(VRD3SelectedE[i*8 +: 8]),
                           P.ELEN'(VRD3SelectedE[i*16 +: 16]),
                           P.ELEN'(VRD3SelectedE[i*32 +: 32]),
                           VRD3SelectedE[i*P.ELEN +: P.ELEN], VdEEWE[1:0] + 2'd1, VRD3ElemE);

    // Active: within vl, unmasked (and in lane 0 for a reduction)
    // vfmerge is every body element
    // TODO: vstart
    assign MaskBitE   = v0E[GroupElementE];
    assign ActiveE[i] = BeatValidE & (P.XLEN'(GroupElementE) < VLE) & (1'(i == 0) | ~VReductionE) &
                        ~(VScalarMoveE & GroupElementE != '0) & (VME | VFMergeE | MaskBitE);

    // Moves copy fs1 or vs2 through lane as fsgnj(x, x) = x
    // TODO: vfmv.f.s
    assign ScalarSelE = VALUSrcAE[1] & (~VFMergeE | MaskBitE);
    mux3 #(P.ELEN) vsrcamux(VRD1ElemE, VRD2ElemE, ScalarE, {ScalarSelE, VFMoveE}, VSrcAE);
    mux2 #(P.ELEN) vsrcbmux(VRD2ElemE, VSrcAE, VFMoveE, VSrcBE);

    // TODO: switch lane format to the decoder's log2(EEW)
    vflane #(P, FP) vflane(.clk, .reset, .StallM, .FlushE(1'b0), .FlushM(VectorFlushM | BubbleM),
      .Vs2E(VSrcBE), .Vs1E(VSrcAE), .VdE(VRD3ElemE),
      .Vs2EEWE(Vs2EEWE - 3'd3), .Vs1EEWE(Vs1EEWE - 3'd3), .VdEEWE(VdEEWE - 3'd3), .OperandOrderE(VFOperandOrderE),
      .FmaOpE, .DivOpE, .CvtOpE, .CmpOpE, .SgnOpE, .ClassOpE, .RecOpE, .OpCtrlE(VFOpCtrlE), .ToIntE(VFToIntE),
      .VReductionE(VReductionE & ActiveE[i]), .VReductionStartE(VReductionE & ~ReductionStartedE), .FrmE(FrmFinalE),
      .FPUActiveE(ActiveE[i]), .FDivStartE(DivStartE), .FDivBusyE(LaneDivBusyE[i]), .FDivDoneE(),
      .VfResM(BeatResultM[i*P.ELEN +: P.ELEN]), .VfFlgM(VfFlgM));

    // only active elements set flags
    assign LaneFlagsM[i] = VfFlgM & {5{ActiveM[i]}};
  end

  assign DivBusyE = |LaneDivBusyE;

  flopenrc #(1) BeatValidMReg(clk, reset, VectorFlushM, ~StallM, BeatDoneE, BeatValidM);
  flopenrc #(P.VPU_FP_LANES) ActiveMReg(clk, reset, VectorFlushM, ~StallM, ActiveE, ActiveM);

  flopenrc #(17+BEATW+P.VPU_QUEUEDEPTH) ControlRegM(clk, reset, VectorFlushM, ~StallM,
    {VdFinalE, VRegWriteE, ExecutionUnitOrderE, BeatE, ExecutionUnitResultValidE, VdEEWE, BeatEEWE, MicroOpE, VReductionE},
    {VdFinalM, VRegWriteM, ExecutionUnitOrderM, BeatM, ExecutionUnitResultValidM, VdEEWM, BeatEEWM, MicroOpM, VReductionM});

  // Only bank 0 of old vd is in VRD3E by now, since sVRF keeps old vd of inactive bytes and a mask result is in bank 0
  // A reduction starts from vs1, so with every element masked it writes vs1[0]
  flopenr #(P.VLEN) OldVdMReg(clk, reset, BeatDoneE & (BeatE == '0), VReductionE ? VRD1E : VRD3E, OldVdM);

  // Assemble lane results in vd
  // Reduction result is element 0 and inactive elements keep old vd
  // TODO: special cases instructions
  assign MaskBeatM   = (LOGVLEN'(MicroOpM) << (5'(LOGVLEN) - 5'(BeatEEWM) - 5'(LOGLANES))) + LOGVLEN'(BeatM);
  assign VdBeatM     = VReductionM ? '0 : ((VdEEWM == 3'b000) ? MaskBeatM : LOGVLEN'(BeatM));

  // Each lane result goes to the vd bits of its element, for every log2(EEW) code e (000 mask, 011 8b ... 110 64b)
  for (e = 0; e < 8; e++) begin : lanedemux
    localparam EW = (e == 0) ? 1 : 2**e;                     // element width in bits
    for (j = 0; j < P.VLEN; j++) begin : bitpos
      localparam LANE = (j / EW) % P.VPU_FP_LANES;
      localparam BEAT = (j / EW) / P.VPU_FP_LANES;
      if (e == 0 | (e >= 3 & EW <= P.ELEN)) begin : used
        assign VdResultM[e][j]      = BeatResultM[LANE*P.ELEN + j%EW];
        assign VdWriteEnableM[e][j] = ActiveM[LANE] & (VdBeatM == LOGVLEN'(BEAT));
      end else begin : unused
        assign VdResultM[e][j]      = 1'b0;
        assign VdWriteEnableM[e][j] = 1'b0;
      end
    end
  end

  assign BeatDoneM = BeatValidM & ~StallM;

  // TODO: shrink ResultW and lane demux to sVRF BLEN, now that svrf loads old vd
  mux2 #(P.VLEN) oldresultmux(ResultW, OldVdM, BeatM == '0, OldResultM);
  assign ResultNextM = (VdResultM[VdEEWM] & VdWriteEnableM[VdEEWM]) | (OldResultM & ~VdWriteEnableM[VdEEWM]);
  flopenr #(P.VLEN) ResultWReg(clk, reset, BeatDoneM, ResultNextM, ResultW);

  // Beat writes its bank of ResultW; the sVRF keeps old vd in banks no beat writes
  assign VdBankM = SVRFBEATW'((VdBeatM << (3'(LOGLANES) + VdEEWM)) >> LOGBLEN);  // mask vd: log2(EEW) 000 is one bit

  // fflags
  or_rows #(P.VPU_FP_LANES, 5) flagsor(LaneFlagsM, BeatFlagsM);
  assign FlagsNextM = BeatFlagsM | (FlagsW & {5{BeatM != '0}});
  flopenr #(5) FlagsWReg(clk, reset, BeatDoneM, FlagsNextM, FlagsW);
  // TODO: set fflags once with the instruction's last micro-op, not with each micro-op
  assign VFEUSetFflagsM = FlagsNextM & {5{BeatDoneM & ExecutionUnitResultValidM & ~FlushW}};

  flopenrc #(8+SVRFBEATW+P.VPU_QUEUEDEPTH) ControlRegW(clk, reset, FlushW, ~StallW,
    {VdFinalM, VRegWriteM, VdBankM, BeatDoneM, BeatDoneM & ExecutionUnitResultValidM, ExecutionUnitOrderM},
    {VFEUVdFinalW, VFEUVRegWriteW, BankW, BeatValidW, ResultValidW, ExecutionUnitOrderW});

  // write sVRF once, stalled beat should not write again after its entry commits
  assign VFEUBeatValidW            = BeatValidW & ~StallW;
  assign ExecutionUnitResultValidW = ResultValidW & ~StallW;
  assign VFEUBeatW                 = BankW;
  assign VFEUResultW               = ResultW[int'(BankW)*P.VPU_INT_BLEN +: P.VPU_INT_BLEN];

endmodule
