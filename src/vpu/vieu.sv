///////////////////////////////////////////
// vieu.sv
//
// Written: Rose Thompson rose.thompson@skyworksinc.com
// Created: 2 September 2026
// Modified: 2 September 2026
//
// Purpose: vector integer execution unit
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

module vieu import cvw::*;  #(parameter cvw_t P)
  (
  input logic                         clk,
  input logic                         reset,
  // Hazards
  input logic                         VectorStallE, StallM, StallW,         // stall signals (from HZU)
  input logic                         VectorFlushE, VectorFlushM, FlushW,   // flush signals (from HZU)
  // pass PC and the instruction through the specific execution unit. The VPU executes multiple
  // instructions currently so it cannot use the scalar pipeline to track the instruction progress.
  input logic [31:0]                  InstrD,
  input logic [P.XLEN-1:0]            PCD,                            // Decode stage instruction address
  // flow control
  input logic                         ControllerValidD,
  output logic                        ExecutionUnitReadyD,
  output logic                        ExecutionUnitResultValidW,
  output logic [P.VPU_QUEUEDEPTH-1:0] ExecutionUnitOrderW,
  input logic [P.VPU_QUEUEDEPTH-1:0]  ExecutionUnitOrderD,
   // control from the controller
  input logic                         VMD,                            // 0 = mask enabled, 1 mask disabled
  input logic [5:0]                   Funct6D,
  input logic [2:0]                   Funct3D,
  input logic [4:0]                   VdFinalD,
  input logic                         RegWriteD,
  input logic                         VRegWriteD,
  input logic [1:0]                   VALUSrcAD,
  input logic                         VALUResultSrcD,
  input logic [2:0]                   VSEWD,                          // vtype.vsew: 000 e8, 001 e16, 010 e32, 011 e64
  input logic [2:0]                   VALUSelectD,
  input logic                         VSubD,
  input logic                         VRSubD,
  input logic                         VMaxD,
  input logic                         VUnsignedD,
  input logic [2:0]                   VLaneSelectD,                   // vlane result: 00 valu, 01 vmul, 10 move, 11 shift
  input logic [1:0]                   VShiftSelectD,                  // vlane shift: 00 sll, 10 srl, 11 sra
  input logic [1:0]                   VMulSelectD,                    // vmul result: 00 vmul, 01 vmulh, 10 vwmul
  input logic [1:0]                   VMulSignD,                      // vmul signedness: {vs1 signed, vs2 signed}
  input logic                         VdWideD,                        // vd is 2*SEW (widening)
  input logic                         VWideHalfD,                     // widening micro-op on the high half of its sources
  input logic [$clog2(P.VLEN):0]      VLD,
   // datapath from the VRF: the beat of this EU's request, one per cycle
  // *** banks are shared by int and float EUs and vieu should take one bank per beat while VPU_BLEN = VPU_INT_BLEN
  input logic [P.VPU_BLEN-1:0]        VRD1D, VRD2D,
  input logic [P.VPU_BLEN-1:0]        VRD3D,                          // vd as an operand (vmacc, vslideup)
  input logic [P.VLEN-1:0]            v0D,                            // v0 as an operand (vmerge, vadc), whole register
   //
  // from/to the scalar core
  input logic [P.XLEN-1:0]            R1D,                            // Scalar rs1 read in Decode (from IEU)
  output logic [P.XLEN-1:0]           VIEUResultToScalarW,            // Int or FP result for
  output logic [P.VPU_INT_BLEN-1:0]   VIEUResultW,                    // result beat (to sVRF)
  // control output
  output logic                        VIEURegWriteW, VIEUVRegWriteW,
  output logic                        VIEUBeatValidW,                 // result beat is valid
  output logic [P.VPU_INT_BLEN/8-1:0] VIEUByteMaskW,
  output logic [$clog2((P.VLEN/P.ELEN) + 1)-1:0] VIEUBeatW,           // beat number of result
  output logic [4:0]                  VIEUVdFinalW
);
  // might have to bring back notconsummedW and the localStall back when later making svrf entries less than EU number

  localparam BEATBITLEN = $clog2((P.VLEN/P.ELEN) + 1);
  //localparam VLBITLEN = $clog2(P.VLEN);

  logic       VME;
  logic [5:0] Funct6E;
  logic [2:0] Funct3E;
  logic       RegWriteE;
  logic       VRegWriteE;
  logic [1:0] VALUSrcAE;
  logic       VALUResultSrcE;
  logic [2:0] VSEWE;
  logic [2:0] VALUSelectE;
  logic       VSubE;
  logic       VRSubE;
  logic       VMaxE;
  logic       VUnsignedE;
  logic [2:0] VLaneSelectE;
  logic [1:0] VShiftSelectE;
  logic [1:0] VMulSelectE;
  logic [1:0] VMulSignE;
  logic       VdWideE, VWideHalfE;
  logic [$clog2(P.VLEN):0] VLE;
  logic [P.VPU_INT_BLEN-1:0] VSlideResultE, VEUResultE;
  logic [BEATBITLEN-1:0] VSlideBeatE, VdBeatE;  // vd beat the result goes to
  logic [P.VPU_INT_BLEN/8-1:0] VSlideByteMaskE, ByteMaskE, ByteMaskM;


  logic       RegWriteM;
  logic       VRegWriteM;
  logic       VALUResultSrcM;

  logic       VALUResultSrcW;

  logic [BEATBITLEN-1:0] BeatE, BeatM;
  logic                  CaptureD;
  logic                  ExecutionUnitResultValidE, ExecutionUnitResultValidM;
  logic [P.VPU_QUEUEDEPTH-1:0] ExecutionUnitOrderE, ExecutionUnitOrderM;

  logic [P.XLEN-1:0]         R1E;                 // scalar rs1 captured with the micro-op
  logic [P.VPU_INT_BLEN-1:0] VRD1E, VRD2E, VRD3E; // operand beat in Execute
  logic [P.VLEN-1:0]         v0E;                 // v0 from the first element of the current beat
  logic [P.VLEN-1:0]         V0NextE;             // v0 from the first element of the next beat
  logic [P.VLEN-1:0]         V0LoadD;             // v0 of a new micro-op, or v0E shifted to the next beat
  logic                      BeatValidE, BeatValidM;

  logic [P.VPU_INT_BLEN-1:0] VImmE;
  logic [8*P.VPU_INT_LANES-1:0] LaneV0E;          // v0 bits of each lane's elements, 8 per lane

  logic [P.VPU_INT_BLEN-1:0] VSrcAE, VSrcBE, VSrcCE;
  logic [P.VPU_INT_BLEN-1:0] VALUResultE, VALUResultM;
  logic [P.VPU_INT_BLEN-1:0] VLaneResultM, VProductM;   // registered lane result and vmul result
  logic                      VMulE, VMulM;              // the result comes from vmul
  logic                      VMulAccE, VMulNegE, VMaddE; // multiply-accumulate controls
  logic                      VWideHoldE;                // keep the source beat for the next vd beat (widening)
  logic                      VWideSrcHalfE;             // half of the source beat that feeds this vd beat
  logic [P.VPU_INT_BLEN-1:0] VRD3DelayE;                // vd beat of the previous cycle
  logic [P.VPU_INT_BLEN-1:0] VAddendE;                  // vd beat aligned with the beat being computed
  logic [P.VPU_INT_BLEN-1:0] R1BcastE;                  // scalar rs1 in every element
  logic [P.VPU_INT_BLEN-1:0] VLaneSrcAE, VLaneSrcBE;    // lane operands, spread for widening
  logic [P.VPU_INT_BLEN-1:0] VMulSrcBE;                 // lane SrcB: vs2, or vd for vmadd/vnmsub

  logic [4:0]                VdFinalE, VdFinalM;


  logic [31:0]               InstrE, InstrM, InstrW;
  logic [P.XLEN-1:0]         PCE, PCM, PCW;


  logic                      ResultValidW, BeatValidW;



  // simm5 from the vs1 field, sign-extended to ELEN; shifts (vsll, vsrl, vsra, vssrl, vssra) take a uimm5
  // *** make SEW-dependent when lanes support SEW < ELEN
  // *** vslideup/vslidedown/vrgather.vi need zero-extended uimm5
  logic VUImmE;
  assign VUImmE = (VLaneSelectE == 3'b011);
  assign VImmE = {P.VPU_INT_LANES{{(P.ELEN-5){InstrE[19] & ~VUImmE}}, InstrE[19:15]}};

  // slidedown and the odd widening micro-op run one extra beat past the last
  vieufsm #(BEATBITLEN) vieufsm(.clk, .reset, .VectorFlushE, .LocalStallE(VectorStallE),
                       .ControllerValidD, .LastBeatE(BEATBITLEN'(P.VPU_INT_MAX_BEATS - 1) + BEATBITLEN'(VLaneSelectE[2] & Funct6E[0] | VWideHalfE)),
                       .ExecutionUnitReadyD, .CaptureD, .BeatE, .ExecutionUnitResultValidE, .BeatValidE);

  flopenrc #(P.XLEN) R1EReg  (clk, reset, VectorFlushE, ~VectorStallE & CaptureD, R1D,   R1E);
  flopenrc #($clog2(P.VLEN)+1) VEReg(clk, reset, VectorFlushE, ~VectorStallE & CaptureD, VLD, VLE);

  // v0 is vector register 0, which holds the mask, with bit i being the mask bit of element i, one bit per element at any
  // SEW.  Most instructions use it only to decide which elements to write.
  // vmerge (and vadc, vmadc, vsbc, vmsbc) instead use it as an operand that changes the result of every element.
  // vmerge picks vs1 or vs2, so the lanes need the mask bits of their own elements here in Execute.
  // v0 is loaded with the micro-op and shifts right by one beat of elements (BLEN/SEW bits) after each beat,
  // so the mask bit of the current beat's first element is always v0E[0] (vmerge, vadc, vmadc, vsbc, vmsbc)
  // *** currently supports LMUL = 1 only
  always_comb
    case (VSEWE)
      3'b000:  V0NextE = v0E >> (P.VPU_INT_BLEN/8);
      3'b001:  V0NextE = v0E >> (P.VPU_INT_BLEN/16);
      3'b010:  V0NextE = v0E >> (P.VPU_INT_BLEN/32);
      default: V0NextE = v0E >> (P.VPU_INT_BLEN/64);   // 64 (1xx is reserved)
    endcase
  mux2 #(P.VLEN) v0mux(V0NextE, v0D, CaptureD, V0LoadD);
  flopenrc #(P.VLEN) v0EReg  (clk, reset, VectorFlushE, ~VectorStallE & (CaptureD | BeatValidE), V0LoadD, v0E);

  // take one beat per cycle from the stream
  // not cleared by flush
  // stream holds while Execute stalls
  // a widening source beat feeds two vd beats, so it is held for a second cycle (see Widening below)
  flopenr #(P.VPU_INT_BLEN) VRD1EReg(clk, reset, ~VectorStallE & ~VWideHoldE, VRD1D, VRD1E);
  flopenr #(P.VPU_INT_BLEN) VRD2EReg(clk, reset, ~VectorStallE & ~VWideHoldE, VRD2D, VRD2E);
  flopenr #(P.VPU_INT_BLEN) VRD3EReg(clk, reset, ~VectorStallE, VRD3D, VRD3E);
  flopenr #(P.VPU_INT_BLEN) VRD3DelayEReg(clk, reset, ~VectorStallE, VRD3E, VRD3DelayE);

  // unlike the integer controller and datapath, the controller must be pipelined inside the vieu, because the
  // controll is routed to different EUs.

  flopenrc #(41+P.VPU_QUEUEDEPTH) contrlregE
    (clk, reset, VectorFlushE, ~VectorStallE & CaptureD,
     {VMD, ExecutionUnitOrderD, VdFinalD, Funct6D, Funct3D, RegWriteD, VRegWriteD, VALUSrcAD, VALUResultSrcD,
      VSEWD, VALUSelectD, VSubD, VRSubD, VMaxD, VUnsignedD, VLaneSelectD, VShiftSelectD, VMulSelectD, VMulSignD, VdWideD, VWideHalfD},
     {VME, ExecutionUnitOrderE, VdFinalE, Funct6E, Funct3E, RegWriteE, VRegWriteE, VALUSrcAE, VALUResultSrcE,
      VSEWE, VALUSelectE, VSubE, VRSubE, VMaxE, VUnsignedE, VLaneSelectE, VShiftSelectE, VMulSelectE, VMulSignE, VdWideE, VWideHalfE});

  flopenrc #(P.XLEN) pcereg(clk, reset, VectorFlushE, ~VectorStallE & CaptureD, PCD, PCE);
  flopenrc #(32) instrereg(clk, reset, VectorFlushE, ~VectorStallE & CaptureD, InstrD, InstrE);

  // .vx: rs1 (truncated or sign-extended to SEW) in every element
  always_comb
    case (VSEWE)
      3'b000:  R1BcastE = {(P.VPU_INT_BLEN/8){R1E[7:0]}};
      3'b001:  R1BcastE = {(P.VPU_INT_BLEN/16){R1E[15:0]}};
      3'b010:  R1BcastE = {(P.VPU_INT_BLEN/32){R1E[31:0]}};
      default: R1BcastE = {(P.VPU_INT_BLEN/64){64'($signed(R1E))}};   // 64 (1xx is reserved)
    endcase

  mux3 #(P.VPU_INT_BLEN) vscramux(VRD1E, VImmE, R1BcastE, VALUSrcAE, VSrcAE);

  genvar l;
  for (l = 0; l < P.VPU_INT_LANES; l++) begin : lanev0
    always_comb
      case (VSEWE)
        3'b000:  LaneV0E[8*l +: 8] = v0E[8*l +: 8];
        3'b001:  LaneV0E[8*l +: 8] = {4'b0, v0E[4*l +: 4]};
        3'b010:  LaneV0E[8*l +: 8] = {6'b0, v0E[2*l +: 2]};
        default: LaneV0E[8*l +: 8] = {7'b0, v0E[l]};      // 64 (1xx is reserved)
      endcase
  end

  assign VSrcBE = VRD2E;

  // multiply-accumulate (VLaneSelectE = 001 only for OPM multiplies)
  // funct6 101xxx: [0] = 1, [2] = 1 vmacc/vnmsac (vd + vs1*vs2), [2] = 0 vmadd/vnmsub (vs2 + vs1*vd), [1] = negate
  // funct6 1111xx: vwmacc*, vd + vs1*vs2 at 2*SEW
  assign VMulAccE  = (VLaneSelectE == 3'b001) & ((Funct6E[5:3] == 3'b101) & Funct6E[0] | (Funct6E[5:2] == 4'b1111));
  assign VMulNegE  = (VLaneSelectE == 3'b001) & (Funct6E[5:3] == 3'b101) & Funct6E[1];
  assign VMaddE    = (VLaneSelectE == 3'b001) & (Funct6E[5:3] == 3'b101) & ~Funct6E[2];
  assign VMulSrcBE = VMaddE ? VRD3E : VRD2E;
  assign VSrcCE    = VMaddE ? VRD2E : VAddendE;

  // Widening (vd is 2*SEW)
  // *** written for 2 beats per register (VPU_INT_MAX_BEATS = 2)
  // A source register fills two vd registers, so the sequencer sends two micro-ops per source register: the even
  // micro-op takes the low half (source beat 0) and the odd one the high half (source beat 1).  Each vd beat comes from
  // half a source beat, the odd micro-op's source beat arrives one cycle after the micro-op starts, so it runs one
  // extra beat, writing vd beat j in beat j+1.  Its vd beats (the vwmacc addend) arrive on the usual schedule,
  // so they come from VRD3DelayE.
  // Each lane takes ELEN/2 bits, whose 2*SEW products are the lane's ELEN bits of the vd beat.
  assign VWideHoldE    = VdWideE & (BeatE == BEATBITLEN'(VWideHalfE)) & ~CaptureD;   // first vd beat of the micro-op
  assign VWideSrcHalfE = BeatE[0] ^ VWideHalfE;
  assign VAddendE      = VWideHalfE ? VRD3DelayE : VRD3E;

  always_comb begin
    VLaneSrcAE = VSrcAE;
    VLaneSrcBE = VMulSrcBE;
    if (VdWideE)
      for (int l = 0; l < P.VPU_INT_LANES; l++) begin
        VLaneSrcAE[P.ELEN*l +: P.ELEN] = {{(P.ELEN/2){1'b0}}, VSrcAE[P.VPU_INT_BLEN/2*VWideSrcHalfE + P.ELEN/2*l +: P.ELEN/2]};
        VLaneSrcBE[P.ELEN*l +: P.ELEN] = {{(P.ELEN/2){1'b0}}, VMulSrcBE[P.VPU_INT_BLEN/2*VWideSrcHalfE + P.ELEN/2*l +: P.ELEN/2]};
      end
  end

  vlane #(P) vlane[P.VPU_INT_LANES-1:0] (.clk, .reset, .StallM, .FlushM(VectorFlushM), .SrcA(VLaneSrcAE), .SrcB(VLaneSrcBE), .SrcC(VSrcCE), .V0E(LaneV0E), .VME, .VSEWE, .VALUSelectE, .VSubE, .VRSubE, .VMaxE, .VUnsignedE,
                                         .VLaneSelectE(VLaneSelectE[1:0]), .VShiftSelectE, .VMulSelectE, .VMulSignE, .VMulAccE, .VMulNegE, .LaneResultE(VALUResultE), .ProductM(VProductM));
  vslide #(P) vslide(.clk, .reset, .NextBeat(BeatValidE & ~VectorStallE), .VSrcB(VSrcBE), .SrcA(R1E), .Imm(InstrE[19:15]), .Funct3(Funct3E), .Down(Funct6E[0]),
                                          .SEW(VSEWE[1:0]), .Vl(VLE), .Beat(BeatE), .VSlideResult(VSlideResultE), .VSlideBeat(VSlideBeatE), .VSlideByteMask(VSlideByteMaskE));
  mux2 #(P.VPU_INT_BLEN) veuresultumux(VALUResultE, VSlideResultE, VLaneSelectE[2], VEUResultE);
  // the odd widening micro-op writes vd beat BeatE-1, and nothing in its first beat
  logic [BEATBITLEN-1:0]       VLaneBeatE;
  logic [P.VPU_INT_BLEN/8-1:0] VLaneByteMaskE;
  assign VLaneBeatE     = BeatE - BEATBITLEN'(VWideHalfE);
  assign VLaneByteMaskE = {(P.VPU_INT_BLEN/8){~(VWideHalfE & (BeatE == '0))}};
  mux2 #(BEATBITLEN) vdbeatmux(VLaneBeatE, VSlideBeatE, VLaneSelectE[2], VdBeatE);
  mux2 #(P.VPU_INT_BLEN/8) bytemaskmux(VLaneByteMaskE, VSlideByteMaskE, VLaneSelectE[2], ByteMaskE);

  flopenrc #(P.VPU_INT_BLEN) VALUResultMReg(clk, reset, VectorFlushM, ~StallM, VEUResultE, VLaneResultM); // *** may need an enable
  flopenrc #(P.VPU_INT_BLEN/8) ByteMaskMReg(clk, reset, VectorFlushM, ~StallM, ByteMaskE, ByteMaskM);

  assign VMulE = (VLaneSelectE == 3'b001);

  flopenrc #(11+BEATBITLEN+P.VPU_QUEUEDEPTH) contrlregM
    (clk, reset, VectorFlushM, ~StallM,
     {VdFinalE, RegWriteE, VRegWriteE, VALUResultSrcE, VdBeatE, ExecutionUnitResultValidE, BeatValidE, ExecutionUnitOrderE, VMulE},
     {VdFinalM, RegWriteM, VRegWriteM, VALUResultSrcM, BeatM, ExecutionUnitResultValidM, BeatValidM, ExecutionUnitOrderM, VMulM});

  assign VALUResultM = VMulM ? VProductM : VLaneResultM;

  flopenrc #(P.XLEN) pcmreg(clk, reset, VectorFlushM, ~StallM, PCE, PCM);
  flopenrc #(32) instrmreg(clk, reset, VectorFlushM, ~StallM, InstrE, InstrM);

  flopenrc #(P.VPU_INT_BLEN) VALUResultWReg(clk, reset, FlushW, ~StallW, VALUResultM, VIEUResultW);
  flopenrc #(P.VPU_INT_BLEN/8) ByteMaskWReg(clk, reset, FlushW, ~StallW, ByteMaskM, VIEUByteMaskW);

  flopenrc #(P.XLEN) pcwreg(clk, reset, FlushW, ~StallW, PCM, PCW);
  flopenrc #(32) instrwreg(clk, reset, FlushW, ~StallW, InstrM, InstrW);

  flopenrc #(10+BEATBITLEN+P.VPU_QUEUEDEPTH) contrlregW
    (clk, reset, FlushW, ~StallW,
     {VdFinalM, RegWriteM, VRegWriteM, VALUResultSrcM, BeatM, ExecutionUnitResultValidM, BeatValidM, ExecutionUnitOrderM},
     {VIEUVdFinalW, VIEURegWriteW, VIEUVRegWriteW, VALUResultSrcW, VIEUBeatW, ResultValidW, BeatValidW, ExecutionUnitOrderW});

  // write sVRF once: a stalled beat must not write again after its entry commits
  assign VIEUBeatValidW = BeatValidW & ~StallW;
  assign ExecutionUnitResultValidW = ResultValidW & ~StallW;

  assign VIEUResultToScalarW = '0;    // *** fill with the correct result

endmodule
