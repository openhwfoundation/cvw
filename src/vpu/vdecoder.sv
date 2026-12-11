///////////////////////////////////////////
// vdecoder.sv
//
// Written: Rose Thompson rose.thompson@skyworksinc.com
// Created: 26 August 2026
// Modified: 26 August 2026
//
// Purpose: vector decoder module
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

/* verilator lint_off UNUSEDPARAM */
// *** this will be useful later. Remove the lint_off when ready
module vdecoder import cvw::*, fpu_pkg::*;  #(parameter cvw_t P) (
/* verilator lint_on UNUSEDPARAM */
  input  logic        clk, reset,
  // Decode stage control signals
  input  logic        VectorStallD, VectorFlushD,          // Stall, flush Decode stage
  input  logic [31:0] InstrD,                   // lmul sequenced micro-op instruction in Decode stage
  // CSR state
  input  logic [1:0]        STATUS_FS,          // vector FP illegal when FS off
  input  logic [1:0]        STATUS_VS,
  input  logic [P.XLEN-1:0] VTYPED,             // vtype, forwarded from an older in-flight vset
  // Decode stage outputs
  output logic [4:0]  Vs1D, Vs2D,               // Vector Source 1 and 2
  output logic [4:0]  VdD,                      // Vector Destination read (overwrite)
  output logic        VMD,                      // 0 = mask enabled, 1 mask disabled
  output logic [5:0]  Funct6D,
  output logic [2:0]  Funct3D,
  output logic        VWriteIntD, VWriteFPD, VRegWriteD,
  output logic [2:0]  VEUTypeD,                 // type of EU an instruction needs (INT, FP, LSU)
  output logic [4:0]  VOpClassD,                // execution block requirement for EU, VOPCLASS_* below
  output logic [6:0]  VLSModeD,                 // addressing modes for load/store
  output logic        VReductionD,              // instr is a reduction op
  output logic        Vs1EnD, Vs2EnD,           // vs1/vs2 field is a vector register, not scalar or imm
  output logic        DirectReadD,              // vector instr requiring direct bank access (e.g. vrgather/vcompress)
  output logic [2:0]  VdEEWD, Vs2EEWD, Vs1EEWD, // log2(EEW) of Vd/Vs2/Vs1: 000 1b (mask), 011 8b ... 110 64b
  output logic        VdWideD,                  // vd is 2*SEW (widening): one micro-op per vd register
  output logic        VMaskedD,                 // v0 masks the vd write (vm=0 and v0 is not an operand)
  output logic [1:0]  VWriteElementsD,          // vd elements written: 00 below vl, 01 element 0, 10 mask result, 11 whole register
  output logic [1:0]  VALUSrcAD,
  output logic        VALUSrcBD,
  output logic        VALUResultSrcD,
  output logic [2:0]  VALUSelectD,
  output logic        VSubD,
  output logic        VRSubD,
  output logic        VMaxD,
  output logic        VUnsignedD,
  output logic [2:0]  VLaneSelectD,             // vlane result: 00 valu, 01 vmul, 10 move, 11 shift
  output logic [1:0]  VShiftSelectD,            // vlane shift: 00 sll, 10 srl, 11 sra
  output logic [2:0]  VFUnitD,                  // vflane unit
  output logic [2:0]  VFOpCtrlD,                // vflane operation control
  output logic        VFToIntD,                 // convert to integer
  output logic [1:0]  VFOperandOrderD,          // vflane operand order
  output logic        VFStaticRmD,              // VFRmD replaces frm (true for cvt)
  output logic [2:0]  VFRmD,                    // rounding mode of vfcvt.rtz and vfncvt.rod
  output logic        VFMoveD, VFMergeD,        // vfmv/vfmerge, vfmerge
  output logic        VScalarMoveD,             // vmv.s.x, vfmv.s.f, vmv.x.s, vfmv.f.s: element 0 only
  output logic [1:0]  VMulSelectD,              // vmul result: 00 vmul, 01 vmulh, 10 vwmul
  output logic [1:0]  VMulSignD,                // vmul signedness: {vs1 signed, vs2 signed}
  output logic        IllegalVPUInstrD,
  output logic        VsetD,                    // vsetvli, vsetivli, or vsetvl
  output logic        VsetvlD,                  // vsetvl: vtype comes from rs2 rather than an immediate
  output logic        VsetivliD,                // vsetivli: AVL is the uimm5 in the rs1 field
  output logic [10:0] VTYPEImmD,                 // zero-extended vtype immediate for vsetvli / vsetivli
  output logic [1:0]  VMemRWD                  // vector memory read/write: [1] = read, [0] = write
);


`define VCTRLW 7

  logic [6:0] OpD;                             // Opcode in Decode stage
  logic       OPIVVD, OPFVVD, OPMVVD, OPIVID;
  logic       OPIVXD, OPFVFD, OPMVXD, OPCFGD;

  logic [`VCTRLW-1:0] VControlsD;

  assign OpD     = InstrD[6:0];
  assign Funct3D = InstrD[14:12];
  assign Funct6D = InstrD[31:26];
  assign Vs1D    = InstrD[19:15];
  assign Vs2D    = InstrD[24:20];
  assign VdD     = InstrD[11:7];
  assign VMD     = InstrD[25];

  assign OPIVVD  = (OpD == 7'b1010111) & (Funct3D == 3'b000);
  assign OPFVVD  = (OpD == 7'b1010111) & (Funct3D == 3'b001);
  assign OPMVVD  = (OpD == 7'b1010111) & (Funct3D == 3'b010);
  assign OPIVID  = (OpD == 7'b1010111) & (Funct3D == 3'b011);
  assign OPIVXD  = (OpD == 7'b1010111) & (Funct3D == 3'b100);
  assign OPFVFD  = (OpD == 7'b1010111) & (Funct3D == 3'b101);
  assign OPMVXD  = (OpD == 7'b1010111) & (Funct3D == 3'b110);
  assign OPCFGD   = (OpD == 7'b1010111) & (Funct3D == 3'b111);

  // Vector load/store decode
  logic [2:0] NfD;                       // nf+1 fields per segment
  logic [1:0] MopD;                      // addressing mode
  logic [4:0] LSumopD;                   // unit-stride sub-opcode
  logic       MewD;                      // element width extension (mew=1 reserved)
  logic       SupportedEEWD;             // element width is defined and fits in ELEN
  logic [2:0] VLSEEWD;                   // log2(EEW) named by the width field
  logic       VLoadD, VStoreD;            // is a vector load or store instruction
  logic       VLoadStoreD;               // is vector load/store

  assign NfD     = InstrD[31:29];
  assign MewD    = InstrD[28];
  assign MopD    = InstrD[27:26];
  assign LSumopD = InstrD[24:20];
  assign VLoadD = (OpD == 7'b0000111);
  assign VStoreD = (OpD == 7'b0100111);
  assign VMemRWD = {VLoadD, VStoreD};
  assign VLoadStoreD = VLoadD | VStoreD;

  // vtype element width
  logic [2:0] SewD;                      // log2(SEW)
  assign SewD = 3'd3 + VTYPED[5:3];

  // Vls width field to element width
  always_comb begin
    VLSEEWD       = 3'd3;
    SupportedEEWD = 1'b0;
    if (~MewD) begin
      case (Funct3D)
        3'b000:  begin VLSEEWD = 3'd3; SupportedEEWD = 1'b1;            end // 8b
        3'b101:  begin VLSEEWD = 3'd4; SupportedEEWD = (P.ELEN >= 16);  end // 16b
        3'b110:  begin VLSEEWD = 3'd5; SupportedEEWD = (P.ELEN >= 32);  end // 32b
        3'b111:  begin VLSEEWD = 3'd6; SupportedEEWD = (P.ELEN >= 64);  end // 64b
        default: begin VLSEEWD = 3'd3; SupportedEEWD = 1'b0;            end
      endcase
    end
  end

  // Vls addressing modes
  localparam logic [6:0] VLSMODE_UNIT       = 7'b0000001,
                         VLSMODE_SEGMENT    = 7'b0000010,
                         VLSMODE_STRIDED    = 7'b0000100,
                         VLSMODE_INDEXED    = 7'b0001000,
                         VLSMODE_ORDERED    = 7'b0010000,
                         VLSMODE_FAULTFIRST = 7'b0100000,
                         VLSMODE_WHOLEREG   = 7'b1000000;

  logic       VLSFunctD;
  logic [6:0] VSegmentD;

  assign VSegmentD = (NfD == 3'd0) ? 7'b0000001 : VLSMODE_SEGMENT;

  always_comb begin
    VLSModeD  = 7'b0000000;
    VLSFunctD = 1'b0;
    if (VLoadStoreD & SupportedEEWD)
      case (MopD)
        2'b00: case (LSumopD)      // unit-stride
                 5'b00000: begin   // vle{8,16,32,64}.v, vse...
                             VLSFunctD = 1'b1;
                             VLSModeD  = |VSegmentD ? VSegmentD : VLSMODE_UNIT;
                           end
                 5'b01000: begin   // vl<nr>re<eew>.v, vs<nr>r.v
                             VLSFunctD = VMD & ((NfD == 3'd0) | (NfD == 3'd1) | (NfD == 3'd3) | (NfD == 3'd7)) &
                                         ((OpD == 7'b0000111) | (Funct3D == 3'b000));  // whole register stores are 8 bit
                             VLSModeD  = VLSMODE_WHOLEREG;                             // nf is a register count here
                           end
                 5'b01011:   VLSFunctD = VMD & (NfD == 3'd0) & (Funct3D == 3'b000);    // vlm.v, vsm.v
                 5'b10000: begin   // vle<eew>ff.v, loads only
                             VLSFunctD = OpD == 7'b0000111;   // loads only
                             VLSModeD  = VLSMODE_FAULTFIRST | VSegmentD;
                           end
                 default: ;
               endcase
        2'b01: begin VLSFunctD = 1'b1; VLSModeD = VLSMODE_INDEXED | VSegmentD;                   end
        2'b10: begin VLSFunctD = 1'b1; VLSModeD = VLSMODE_STRIDED | VSegmentD;                   end
        2'b11: begin VLSFunctD = 1'b1; VLSModeD = VLSMODE_INDEXED | VLSMODE_ORDERED | VSegmentD; end
        default: ;
      endcase
  end

  // vset decoding
  logic VsetvliD;

  assign VsetvliD  = OPCFGD & (InstrD[31] == 1'b0);             // vsetvli:  InstrD[31]    == 0       → vtype imm = InstrD[30:20], AVL = rs1   InstrD[19:15]
  assign VsetivliD = OPCFGD & (InstrD[31:30] == 2'b11);         // vsetivli: InstrD[31:30] == 11      → vtype imm = InstrD[29:20], AVL = uimm5 InstrD[19:15]
  assign VsetvlD   = OPCFGD & (InstrD[31:25] == 7'b1000000);    // vsetvl:   InstrD[31:25] == 1000000 → vtype rs2 = InstrD[24:20], AVL = rs1   InstrD[19:15]
  assign VTYPEImmD = VsetivliD ? {1'b0, InstrD[29:20]} : InstrD[30:20];

  // execution unit class
  localparam logic [2:0] VEUTYPE_INT = 3'b001, VEUTYPE_FP = 3'b010, VEUTYPE_MEM = 3'b100;

  // Operation classes (the execution block an instruction needs)
  localparam logic [4:0] VOPCLASS_ADD      = 5'b00000,  // add/sub incl. saturating, averaging, carry; and/or/xor; vmslt/le/gt; vredsum
                         VOPCLASS_MOVE     = 5'b00001,  // merge, move, mask logical, and/or/xor reductions, scalar and whole reg moves
                         VOPCLASS_EXT      = 5'b00010,  // vzext, vsext
                         VOPCLASS_SHIFT    = 5'b00011,  // sll, srl, sra, ssrl, ssra
                         VOPCLASS_MINMAX   = 5'b00100,  // min, max, vmseq, vmsne, min/max reductions
                         VOPCLASS_MUL      = 5'b00101,  // multiply, multiply-add, vsmul
                         VOPCLASS_DIV      = 5'b00110,  // divide, remainder
                         VOPCLASS_NARROW   = 5'b00111,  // vnsrl, vnsra, vnclip
                         VOPCLASS_SLIDE    = 5'b01000,  // slides, including vfslide1up/down
                         VOPCLASS_GATHER   = 5'b01001,  // vrgather, vrgatherei16
                         VOPCLASS_COMPRESS = 5'b01010,  // vcompress
                         VOPCLASS_MASK     = 5'b01011,  // vcpop, vfirst, vmsbf/if/of, viota, vid
                         VOPCLASS_FMA      = 5'b10000,  // FP add, sub, mul, multiply-add, sum reductions
                         VOPCLASS_FDIV     = 5'b10001,  // FP divide, sqrt
                         VOPCLASS_FCVT     = 5'b10010,  // FP conversions
                         VOPCLASS_FCMP     = 5'b10011,  // FP min, max, compares, min/max reductions
                         VOPCLASS_FMISC    = 5'b10100,  // FP sign inject, move, merge, classify, estimates
                         VOPCLASS_LOAD     = 5'b11000,  // loads
                         VOPCLASS_STORE    = 5'b11001;  // stores

`define VOPERANDW 7                           // operand controls: Reduction_VdEEW_Vs2EEW_Vs1EEW
`define VEUCTRLW (5 + `VOPERANDW)             // VOpClass, then the operand controls

  logic [7:0]           ValidFunct6D;           // members this family defines, one bit per funct6[2:0]
  logic [`VEUCTRLW-1:0] VEUControlsD;
  logic [`VEUCTRLW-1:0] VUnaryControlsD;
  logic                 VFunctD;                // OP-V encoding is defined
  logic                 VUnaryD;                // vs1 holds opcode, not a source register
  logic                 ValidUnaryD;            // VUnaryD value is valid
  logic                 VUnaryWriteIntD, VUnaryWriteFPD;  // writes rd or fd instead of Vd
  logic [7:0]           ValidCvtD;              // legality of floating-point conversions

  assign VUnaryD = (OPMVVD & ((Funct6D == 6'b010000) | (Funct6D == 6'b010010) | (Funct6D == 6'b010100))) |
                   (OPFVVD & ((Funct6D == 6'b010000) | (Funct6D == 6'b010010) | (Funct6D == 6'b010011))) |
                   (OPIVID &  (Funct6D == 6'b100111));

  // Legal instructions
  always_comb
    if (OPIVVD)
      case (Funct6D[5:3])
        3'b000:  ValidFunct6D = 8'b1111_0101;   // 7:vmax 6:vmaxu 5:vmin 4:vminu 3:- 2:vsub 1:- 0:vadd
        3'b001:  ValidFunct6D = 8'b0101_1110;   // 7:- 6:vrgatherei16 5:- 4:vrgather 3:vxor 2:vor 1:vand 0:-
        3'b010:  ValidFunct6D = 8'b1000_1111;   // 7:vmerge/vmv 6:- 5:- 4:- 3:vmsbc 2:vsbc 1:vmadc 0:vadc
        3'b011:  ValidFunct6D = 8'b0011_1111;   // 7:- 6:- 5:vmsle 4:vmsleu 3:vmslt 2:vmsltu 1:vmsne 0:vmseq
        3'b100:  ValidFunct6D = 8'b1010_1111;   // 7:vsmul 6:- 5:vsll 4:- 3:vssub 2:vssubu 1:vsadd 0:vsaddu
        3'b101:  ValidFunct6D = 8'b1111_1111;   // 7:vnclip.w 6:vnclipu.w 5:vnsra.w 4:vnsrl.w 3:vssra 2:vssrl 1:vsra 0:vsrl
        3'b110:  ValidFunct6D = 8'b0000_0011;   // 7:- 6:- 5:- 4:- 3:- 2:- 1:vwredsum 0:vwredsumu
        default: ValidFunct6D = 8'b0000_0000;
      endcase
    else if (OPIVXD)
      case (Funct6D[5:3])
        3'b000:  ValidFunct6D = 8'b1111_1101;   // 7:vmax 6:vmaxu 5:vmin 4:vminu 3:vrsub 2:vsub 1:- 0:vadd
        3'b001:  ValidFunct6D = 8'b1101_1110;   // 7:vslidedown 6:vslideup 5:- 4:vrgather 3:vxor 2:vor 1:vand 0:-
        3'b010:  ValidFunct6D = 8'b1000_1111;   // 7:vmerge/vmv 6:- 5:- 4:- 3:vmsbc 2:vsbc 1:vmadc 0:vadc
        3'b011:  ValidFunct6D = 8'b1111_1111;   // 7:vmsgt 6:vmsgtu 5:vmsle 4:vmsleu 3:vmslt 2:vmsltu 1:vmsne 0:vmseq
        3'b100:  ValidFunct6D = 8'b1010_1111;   // 7:vsmul 6:- 5:vsll 4:- 3:vssub 2:vssubu 1:vsadd 0:vsaddu
        3'b101:  ValidFunct6D = 8'b1111_1111;   // 7:vnclip.w 6:vnclipu.w 5:vnsra.w 4:vnsrl.w 3:vssra 2:vssrl 1:vsra 0:vsrl
        default: ValidFunct6D = 8'b0000_0000;
      endcase
    else if (OPIVID)
      case (Funct6D[5:3])
        3'b000:  ValidFunct6D = 8'b0000_1001;   // 7:- 6:- 5:- 4:- 3:vrsub 2:- 1:- 0:vadd
        3'b001:  ValidFunct6D = 8'b1101_1110;   // 7:vslidedown 6:vslideup 5:- 4:vrgather 3:vxor 2:vor 1:vand 0:-
        3'b010:  ValidFunct6D = 8'b1000_0011;   // 7:vmerge/vmv 6:- 5:- 4:- 3:- 2:- 1:vmadc 0:vadc
        3'b011:  ValidFunct6D = 8'b1111_0011;   // 7:vmsgt 6:vmsgtu 5:vmsle 4:vmsleu 3:- 2:- 1:vmsne 0:vmseq
        3'b100:  ValidFunct6D = 8'b1010_0011;   // 7:vmv1r/vmv2r/vm 6:- 5:vsll 4:- 3:- 2:- 1:vsadd 0:vsaddu
        3'b101:  ValidFunct6D = 8'b1111_1111;   // 7:vnclip.w 6:vnclipu.w 5:vnsra.w 4:vnsrl.w 3:vssra 2:vssrl 1:vsra 0:vsrl
        default: ValidFunct6D = 8'b0000_0000;
      endcase
    else if (OPMVVD)
      case (Funct6D[5:3])
        3'b000:  ValidFunct6D = 8'b1111_1111;   // 7:vredmax 6:vredmaxu 5:vredmin 4:vredminu 3:vredxor 2:vredor 1:vredand 0:vredsum
        3'b001:  ValidFunct6D = 8'b0000_1111;   // 7:- 6:- 5:- 4:- 3:vasub 2:vasubu 1:vaadd 0:vaaddu
        3'b010:  ValidFunct6D = 8'b1001_0101;   // 7:vcompress 6:- 5:- 4:vid/viota/vmsb 3:- 2:vsext/vzext 1:- 0:vcpop/vfirst/v
        3'b011:  ValidFunct6D = 8'b1111_1111;   // 7:vmxnor 6:vmnor 5:vmnand 4:vmorn 3:vmxor 2:vmor 1:vmand 0:vmandn
        3'b100:  ValidFunct6D = 8'b1111_1111;   // 7:vmulh 6:vmulhsu 5:vmul 4:vmulhu 3:vrem 2:vremu 1:vdiv 0:vdivu
        3'b101:  ValidFunct6D = 8'b1010_1010;   // 7:vnmsac 6:- 5:vmacc 4:- 3:vnmsub 2:- 1:vmadd 0:-
        3'b110:  ValidFunct6D = 8'b1111_1111;   // 7:vwsub.w 6:vwsubu.w 5:vwadd.w 4:vwaddu.w 3:vwsub 2:vwsubu 1:vwadd 0:vwaddu
        3'b111:  ValidFunct6D = 8'b1011_1101;   // 7:vwmaccsu 6:- 5:vwmacc 4:vwmaccu 3:vwmul 2:vwmulsu 1:- 0:vwmulu
        default: ValidFunct6D = 8'b0000_0000;
      endcase
    else if (OPMVXD)
      case (Funct6D[5:3])
        3'b001:  ValidFunct6D = 8'b1100_1111;   // 7:vslide1down 6:vslide1up 5:- 4:- 3:vasub 2:vasubu 1:vaadd 0:vaaddu
        3'b010:  ValidFunct6D = 8'b0000_0001;   // 7:- 6:- 5:- 4:- 3:- 2:- 1:- 0:vmv
        3'b100:  ValidFunct6D = 8'b1111_1111;   // 7:vmulh 6:vmulhsu 5:vmul 4:vmulhu 3:vrem 2:vremu 1:vdiv 0:vdivu
        3'b101:  ValidFunct6D = 8'b1010_1010;   // 7:vnmsac 6:- 5:vmacc 4:- 3:vnmsub 2:- 1:vmadd 0:-
        3'b110:  ValidFunct6D = 8'b1111_1111;   // 7:vwsub.w 6:vwsubu.w 5:vwadd.w 4:vwaddu.w 3:vwsub 2:vwsubu 1:vwadd 0:vwaddu
        3'b111:  ValidFunct6D = 8'b1111_1101;   // 7:vwmaccsu 6:vwmaccus 5:vwmacc 4:vwmaccu 3:vwmul 2:vwmulsu 1:- 0:vwmulu
        default: ValidFunct6D = 8'b0000_0000;
      endcase
    else if (OPFVVD)
      case (Funct6D[5:3])
        3'b000:  ValidFunct6D = 8'b1111_1111;   // 7:vfredmax 6:vfmax 5:vfredmin 4:vfmin 3:vfredosum 2:vfsub 1:vfredusum 0:vfadd
        3'b001:  ValidFunct6D = 8'b0000_0111;   // 7:- 6:- 5:- 4:- 3:- 2:vfsgnjx 1:vfsgnjn 0:vfsgnj
        3'b010:  ValidFunct6D = 8'b0000_1101;   // 7:- 6:- 5:- 4:- 3:vfclass/vfrec7 2:vfcvt/vfncvt/v 1:- 0:vfmv
        3'b011:  ValidFunct6D = 8'b0001_1011;   // 7:- 6:- 5:- 4:vmfne 3:vmflt 2:- 1:vmfle 0:vmfeq
        3'b100:  ValidFunct6D = 8'b0001_0001;   // 7:- 6:- 5:- 4:vfmul 3:- 2:- 1:- 0:vfdiv
        3'b101:  ValidFunct6D = 8'b1111_1111;   // 7:vfnmsac 6:vfmsac 5:vfnmacc 4:vfmacc 3:vfnmsub 2:vfmsub 1:vfnmadd 0:vfmadd
        3'b110:  ValidFunct6D = 8'b0101_1111;   // 7:- 6:vfwsub.w 5:- 4:vfwadd.w 3:vfwredosum 2:vfwsub 1:vfwredusum 0:vfwadd
        3'b111:  ValidFunct6D = 8'b1111_0001;   // 7:vfwnmsac 6:vfwmsac 5:vfwnmacc 4:vfwmacc 3:- 2:- 1:- 0:vfwmul
        default: ValidFunct6D = 8'b0000_0000;
      endcase
    else if (OPFVFD)
      case (Funct6D[5:3])
        3'b000:  ValidFunct6D = 8'b0101_0101;   // 7:- 6:vfmax 5:- 4:vfmin 3:- 2:vfsub 1:- 0:vfadd
        3'b001:  ValidFunct6D = 8'b1100_0111;   // 7:vfslide1down 6:vfslide1up 5:- 4:- 3:- 2:vfsgnjx 1:vfsgnjn 0:vfsgnj
        3'b010:  ValidFunct6D = 8'b1000_0001;   // 7:vfmerge/vfmv 6:- 5:- 4:- 3:- 2:- 1:- 0:vfmv
        3'b011:  ValidFunct6D = 8'b1011_1011;   // 7:vmfge 6:- 5:vmfgt 4:vmfne 3:vmflt 2:- 1:vmfle 0:vmfeq
        3'b100:  ValidFunct6D = 8'b1001_0011;   // 7:vfrsub 6:- 5:- 4:vfmul 3:- 2:- 1:vfrdiv 0:vfdiv
        3'b101:  ValidFunct6D = 8'b1111_1111;   // 7:vfnmsac 6:vfmsac 5:vfnmacc 4:vfmacc 3:vfnmsub 2:vfmsub 1:vfnmadd 0:vfmadd
        3'b110:  ValidFunct6D = 8'b0101_0101;   // 7:- 6:vfwsub.w 5:- 4:vfwadd.w 3:- 2:vfwsub 1:- 0:vfwadd
        3'b111:  ValidFunct6D = 8'b1111_0001;   // 7:vfwnmsac 6:vfwmsac 5:vfwnmacc 4:vfwmacc 3:- 2:- 1:- 0:vfwmul
        default: ValidFunct6D = 8'b0000_0000;
      endcase
    else       ValidFunct6D = 8'b0000_0000;   // funct3 = 111 is vset{i}vl{i}, decoded above

  // Control signals for EU
  // VEUControlsD = VOpClass_Reduction_VdEEW_Vs2EEW_Vs1EEW, operand order of vop vd, vs2, vs1
  // EEW relative to SEW:
  //   00 SEW, 01 2*SEW, 10 mask, 11 explicit: width field for load/store, vs1 for vzext/vsext, fixed 16 bits for vrgatherei16
  always_comb
    if      (OPIVVD)
      casez (Funct6D)
        6'b0000?0: VEUControlsD = {VOPCLASS_ADD,      `VOPERANDW'b0_00_00_00};   // vadd vsub
        6'b0001??: VEUControlsD = {VOPCLASS_MINMAX,   `VOPERANDW'b0_00_00_00};   // vmax vmaxu vmin vminu
        6'b0010??: VEUControlsD = {VOPCLASS_ADD,      `VOPERANDW'b0_00_00_00};   // vand vor vxor
        6'b001100: VEUControlsD = {VOPCLASS_GATHER,   `VOPERANDW'b0_00_00_00};   // vrgather
        6'b001110: VEUControlsD = {VOPCLASS_GATHER,   `VOPERANDW'b0_00_00_11};   // vrgatherei16
        6'b0100?0: VEUControlsD = {VOPCLASS_ADD,      `VOPERANDW'b0_00_00_00};   // vadc vsbc
        6'b0100?1: VEUControlsD = {VOPCLASS_ADD,      `VOPERANDW'b0_10_00_00};   // vmadc vmsbc
        6'b010111: VEUControlsD = {VOPCLASS_MOVE,     `VOPERANDW'b0_00_00_00};   // vmerge vmv
        6'b01100?: VEUControlsD = {VOPCLASS_MINMAX,   `VOPERANDW'b0_10_00_00};   // vmseq vmsne
        6'b01101?: VEUControlsD = {VOPCLASS_ADD,      `VOPERANDW'b0_10_00_00};   // vmslt vmsltu
        6'b0111??: VEUControlsD = {VOPCLASS_ADD,      `VOPERANDW'b0_10_00_00};   // vmsle vmsleu
        6'b1000??: VEUControlsD = {VOPCLASS_ADD,      `VOPERANDW'b0_00_00_00};   // vsadd vsaddu vssub vssubu
        6'b100101: VEUControlsD = {VOPCLASS_SHIFT,    `VOPERANDW'b0_00_00_00};   // vsll
        6'b100111: VEUControlsD = {VOPCLASS_MUL,      `VOPERANDW'b0_00_00_00};   // vsmul
        6'b1010??: VEUControlsD = {VOPCLASS_SHIFT,    `VOPERANDW'b0_00_00_00};   // vsra vsrl vssra vssrl
        6'b1011??: VEUControlsD = {VOPCLASS_NARROW,   `VOPERANDW'b0_00_01_00};   // vnclip.w vnclipu.w vnsra.w vnsrl.w
        6'b11000?: VEUControlsD = {VOPCLASS_ADD,      `VOPERANDW'b1_01_00_01};   // vwredsum vwredsumu
        default:   VEUControlsD = {VOPCLASS_ADD,      `VOPERANDW'b0_00_00_00};
      endcase
    else if (OPIVXD)
      casez (Funct6D)
        6'b0000??: VEUControlsD = {VOPCLASS_ADD,      `VOPERANDW'b0_00_00_00};   // vadd vrsub vsub
        6'b0001??: VEUControlsD = {VOPCLASS_MINMAX,   `VOPERANDW'b0_00_00_00};   // vmax vmaxu vmin vminu
        6'b0010??: VEUControlsD = {VOPCLASS_ADD,      `VOPERANDW'b0_00_00_00};   // vand vor vxor
        6'b001100: VEUControlsD = {VOPCLASS_GATHER,   `VOPERANDW'b0_00_00_00};   // vrgather
        6'b00111?: VEUControlsD = {VOPCLASS_SLIDE,    `VOPERANDW'b0_00_00_00};   // vslidedown vslideup
        6'b0100?0: VEUControlsD = {VOPCLASS_ADD,      `VOPERANDW'b0_00_00_00};   // vadc vsbc
        6'b0100?1: VEUControlsD = {VOPCLASS_ADD,      `VOPERANDW'b0_10_00_00};   // vmadc vmsbc
        6'b010111: VEUControlsD = {VOPCLASS_MOVE,     `VOPERANDW'b0_00_00_00};   // vmerge vmv
        6'b01100?: VEUControlsD = {VOPCLASS_MINMAX,   `VOPERANDW'b0_10_00_00};   // vmseq vmsne
        6'b01101?: VEUControlsD = {VOPCLASS_ADD,      `VOPERANDW'b0_10_00_00};   // vmslt vmsltu
        6'b0111??: VEUControlsD = {VOPCLASS_ADD,      `VOPERANDW'b0_10_00_00};   // vmsgt vmsgtu vmsle vmsleu
        6'b1000??: VEUControlsD = {VOPCLASS_ADD,      `VOPERANDW'b0_00_00_00};   // vsadd vsaddu vssub vssubu
        6'b100101: VEUControlsD = {VOPCLASS_SHIFT,    `VOPERANDW'b0_00_00_00};   // vsll
        6'b100111: VEUControlsD = {VOPCLASS_MUL,      `VOPERANDW'b0_00_00_00};   // vsmul
        6'b1010??: VEUControlsD = {VOPCLASS_SHIFT,    `VOPERANDW'b0_00_00_00};   // vsra vsrl vssra vssrl
        6'b1011??: VEUControlsD = {VOPCLASS_NARROW,   `VOPERANDW'b0_00_01_00};   // vnclip.w vnclipu.w vnsra.w vnsrl.w
        default:   VEUControlsD = {VOPCLASS_ADD,      `VOPERANDW'b0_00_00_00};
      endcase
    else if (OPIVID)
      casez (Funct6D)
        6'b0000??: VEUControlsD = {VOPCLASS_ADD,      `VOPERANDW'b0_00_00_00};   // vadd vrsub
        6'b0010??: VEUControlsD = {VOPCLASS_ADD,      `VOPERANDW'b0_00_00_00};   // vand vor vxor
        6'b001100: VEUControlsD = {VOPCLASS_GATHER,   `VOPERANDW'b0_00_00_00};   // vrgather
        6'b00111?: VEUControlsD = {VOPCLASS_SLIDE,    `VOPERANDW'b0_00_00_00};   // vslidedown vslideup
        6'b010000: VEUControlsD = {VOPCLASS_ADD,      `VOPERANDW'b0_00_00_00};   // vadc
        6'b010001: VEUControlsD = {VOPCLASS_ADD,      `VOPERANDW'b0_10_00_00};   // vmadc
        6'b010111: VEUControlsD = {VOPCLASS_MOVE,     `VOPERANDW'b0_00_00_00};   // vmerge vmv
        6'b01100?: VEUControlsD = {VOPCLASS_MINMAX,   `VOPERANDW'b0_10_00_00};   // vmseq vmsne
        6'b0111??: VEUControlsD = {VOPCLASS_ADD,      `VOPERANDW'b0_10_00_00};   // vmsgt vmsgtu vmsle vmsleu
        6'b10000?: VEUControlsD = {VOPCLASS_ADD,      `VOPERANDW'b0_00_00_00};   // vsadd vsaddu
        6'b100101: VEUControlsD = {VOPCLASS_SHIFT,    `VOPERANDW'b0_00_00_00};   // vsll
        6'b1010??: VEUControlsD = {VOPCLASS_SHIFT,    `VOPERANDW'b0_00_00_00};   // vsra vsrl vssra vssrl
        6'b1011??: VEUControlsD = {VOPCLASS_NARROW,   `VOPERANDW'b0_00_01_00};   // vnclip.w vnclipu.w vnsra.w vnsrl.w
        default:   VEUControlsD = {VOPCLASS_ADD,      `VOPERANDW'b0_00_00_00};   // vmv<nr>r is unary, decoded below
      endcase
    else if (OPMVVD)
      casez (Funct6D)
        6'b000000: VEUControlsD = {VOPCLASS_ADD,      `VOPERANDW'b1_00_00_00};   // vredsum
        6'b000001: VEUControlsD = {VOPCLASS_MOVE,     `VOPERANDW'b1_00_00_00};   // vredand
        6'b00001?: VEUControlsD = {VOPCLASS_MOVE,     `VOPERANDW'b1_00_00_00};   // vredor vredxor
        6'b0001??: VEUControlsD = {VOPCLASS_MINMAX,   `VOPERANDW'b1_00_00_00};   // vredmax vredmaxu vredmin vredminu
        6'b0010??: VEUControlsD = {VOPCLASS_ADD,      `VOPERANDW'b0_00_00_00};   // vaadd vaaddu vasub vasubu
        6'b010111: VEUControlsD = {VOPCLASS_COMPRESS, `VOPERANDW'b0_00_00_10};   // vcompress, vs1 is the mask
        6'b011???: VEUControlsD = {VOPCLASS_MOVE,     `VOPERANDW'b0_10_10_10};   // vmand vmandn vmnand vmnor vmor vmorn vmxnor vmxor
        6'b1000??: VEUControlsD = {VOPCLASS_DIV,      `VOPERANDW'b0_00_00_00};   // vdiv vdivu vrem vremu
        6'b1001??: VEUControlsD = {VOPCLASS_MUL,      `VOPERANDW'b0_00_00_00};   // vmul vmulh vmulhsu vmulhu
        6'b101???: VEUControlsD = {VOPCLASS_MUL,      `VOPERANDW'b0_00_00_00};   // vmacc vmadd vnmsac vnmsub
        6'b1100??: VEUControlsD = {VOPCLASS_ADD,      `VOPERANDW'b0_01_00_00};   // vwadd vwaddu vwsub vwsubu
        6'b1101??: VEUControlsD = {VOPCLASS_ADD,      `VOPERANDW'b0_01_01_00};   // vwadd.w vwaddu.w vwsub.w vwsubu.w
        6'b111???: VEUControlsD = {VOPCLASS_MUL,      `VOPERANDW'b0_01_00_00};   // vwmacc vwmaccsu vwmaccu vwmul vwmulsu vwmulu
        default:   VEUControlsD = {VOPCLASS_ADD,      `VOPERANDW'b0_00_00_00};   // vwxunary0, vxunary0, vmunary0 decoded below
      endcase
    else if (OPMVXD)
      casez (Funct6D)
        6'b0010??: VEUControlsD = {VOPCLASS_ADD,      `VOPERANDW'b0_00_00_00};   // vaadd vaaddu vasub vasubu
        6'b00111?: VEUControlsD = {VOPCLASS_SLIDE,    `VOPERANDW'b0_00_00_00};   // vslide1down vslide1up
        6'b010000: VEUControlsD = {VOPCLASS_MOVE,     `VOPERANDW'b0_00_00_00};   // vmv.s.x
        6'b1000??: VEUControlsD = {VOPCLASS_DIV,      `VOPERANDW'b0_00_00_00};   // vdiv vdivu vrem vremu
        6'b1001??: VEUControlsD = {VOPCLASS_MUL,      `VOPERANDW'b0_00_00_00};   // vmul vmulh vmulhsu vmulhu
        6'b101???: VEUControlsD = {VOPCLASS_MUL,      `VOPERANDW'b0_00_00_00};   // vmacc vmadd vnmsac vnmsub
        6'b1100??: VEUControlsD = {VOPCLASS_ADD,      `VOPERANDW'b0_01_00_00};   // vwadd vwaddu vwsub vwsubu
        6'b1101??: VEUControlsD = {VOPCLASS_ADD,      `VOPERANDW'b0_01_01_00};   // vwadd.w vwaddu.w vwsub.w vwsubu.w
        6'b111???: VEUControlsD = {VOPCLASS_MUL,      `VOPERANDW'b0_01_00_00};   // vwmacc vwmaccsu vwmaccu vwmaccus vwmul vwmulsu vwmulu
        default:   VEUControlsD = {VOPCLASS_ADD,      `VOPERANDW'b0_00_00_00};
      endcase
    else if (OPFVVD)
      casez (Funct6D)
        6'b0000?0: VEUControlsD = {VOPCLASS_FMA,      `VOPERANDW'b0_00_00_00};   // vfadd vfsub
        6'b0000?1: VEUControlsD = {VOPCLASS_FMA,      `VOPERANDW'b1_00_00_00};   // vfredosum vfredusum
        6'b0001?0: VEUControlsD = {VOPCLASS_FCMP,     `VOPERANDW'b0_00_00_00};   // vfmax vfmin
        6'b0001?1: VEUControlsD = {VOPCLASS_FCMP,     `VOPERANDW'b1_00_00_00};   // vfredmax vfredmin
        6'b0010??: VEUControlsD = {VOPCLASS_FMISC,    `VOPERANDW'b0_00_00_00};   // vfsgnj vfsgnjn vfsgnjx
        6'b011???: VEUControlsD = {VOPCLASS_FCMP,     `VOPERANDW'b0_10_00_00};   // vmfeq vmfle vmflt vmfne
        6'b100000: VEUControlsD = {VOPCLASS_FDIV,     `VOPERANDW'b0_00_00_00};   // vfdiv
        6'b100100: VEUControlsD = {VOPCLASS_FMA,      `VOPERANDW'b0_00_00_00};   // vfmul
        6'b101???: VEUControlsD = {VOPCLASS_FMA,      `VOPERANDW'b0_00_00_00};   // vfmacc vfmadd vfmsac vfmsub vfnmacc vfnmadd vfnmsac vfnmsub
        6'b1100?0: VEUControlsD = {VOPCLASS_FMA,      `VOPERANDW'b0_01_00_00};   // vfwadd vfwsub
        6'b1100?1: VEUControlsD = {VOPCLASS_FMA,      `VOPERANDW'b1_01_00_01};   // vfwredosum vfwredusum
        6'b1101?0: VEUControlsD = {VOPCLASS_FMA,      `VOPERANDW'b0_01_01_00};   // vfwadd.w vfwsub.w
        6'b111???: VEUControlsD = {VOPCLASS_FMA,      `VOPERANDW'b0_01_00_00};   // vfwmacc vfwmsac vfwmul vfwnmacc vfwnmsac
        default:   VEUControlsD = {VOPCLASS_FMA,      `VOPERANDW'b0_00_00_00};   // vwfunary0, vfunary0, vfunary1 decoded below
      endcase
    else if (OPFVFD)
      casez (Funct6D)
        6'b0000?0: VEUControlsD = {VOPCLASS_FMA,      `VOPERANDW'b0_00_00_00};   // vfadd vfsub
        6'b0001?0: VEUControlsD = {VOPCLASS_FCMP,     `VOPERANDW'b0_00_00_00};   // vfmax vfmin
        6'b0010??: VEUControlsD = {VOPCLASS_FMISC,    `VOPERANDW'b0_00_00_00};   // vfsgnj vfsgnjn vfsgnjx
        6'b00111?: VEUControlsD = {VOPCLASS_SLIDE,    `VOPERANDW'b0_00_00_00};   // vfslide1down vfslide1up
        6'b010???: VEUControlsD = {VOPCLASS_FMISC,    `VOPERANDW'b0_00_00_00};   // vfmv.s.f vfmerge vfmv.v.f
        6'b011???: VEUControlsD = {VOPCLASS_FCMP,     `VOPERANDW'b0_10_00_00};   // vmfeq vmfge vmfgt vmfle vmflt vmfne
        6'b10000?: VEUControlsD = {VOPCLASS_FDIV,     `VOPERANDW'b0_00_00_00};   // vfdiv vfrdiv
        6'b1001??: VEUControlsD = {VOPCLASS_FMA,      `VOPERANDW'b0_00_00_00};   // vfmul vfrsub
        6'b101???: VEUControlsD = {VOPCLASS_FMA,      `VOPERANDW'b0_00_00_00};   // vfmacc vfmadd vfmsac vfmsub vfnmacc vfnmadd vfnmsac vfnmsub
        6'b1100?0: VEUControlsD = {VOPCLASS_FMA,      `VOPERANDW'b0_01_00_00};   // vfwadd vfwsub
        6'b1101?0: VEUControlsD = {VOPCLASS_FMA,      `VOPERANDW'b0_01_01_00};   // vfwadd.w vfwsub.w
        6'b111???: VEUControlsD = {VOPCLASS_FMA,      `VOPERANDW'b0_01_00_00};   // vfwmacc vfwmsac vfwmul vfwnmacc vfwnmsac
        default:   VEUControlsD = {VOPCLASS_FMA,      `VOPERANDW'b0_00_00_00};
      endcase
    else           VEUControlsD = {VOPCLASS_ADD,      `VOPERANDW'b0_00_00_00};   // funct3 = 111 is vset{i}vl{i}


  // unary, vs1 is opcode region
  always_comb begin
    VUnaryControlsD = {VOPCLASS_ADD,      `VOPERANDW'b0_00_00_00};
    ValidUnaryD     = 1'b0;
    VUnaryWriteIntD = 1'b0;
    VUnaryWriteFPD  = 1'b0;
    ValidCvtD       = 8'b0000_0000;
    if (OPMVVD & (Funct6D == 6'b010000)) begin            // VWXUNARY0, all three write an integer register
      VUnaryWriteIntD = 1'b1;
      case (Vs1D)
        5'b00000: begin ValidUnaryD = 1'b1; VUnaryControlsD = {VOPCLASS_MOVE,     `VOPERANDW'b0_00_00_00}; end // vmv.x.s
        5'b10000: begin ValidUnaryD = 1'b1; VUnaryControlsD = {VOPCLASS_MASK,     `VOPERANDW'b0_00_10_00}; end // vcpop.m
        5'b10001: begin ValidUnaryD = 1'b1; VUnaryControlsD = {VOPCLASS_MASK,     `VOPERANDW'b0_00_10_00}; end // vfirst.m
        default: ;                                                                                // reserved vs1
      endcase
    end else if (OPMVVD & (Funct6D == 6'b010010)) begin   // VXUNARY0
      ValidUnaryD = (Vs1D[4:3] == 2'b00) & (Vs1D[2:1] != 2'b00) &
                    (SewD >= 3'd7 - {1'b0, Vs1D[2:1]});     // source of 8 bits or more: vf2 SEW >= 16, vf4 >= 32, vf8 >= 64
      VUnaryControlsD = {VOPCLASS_EXT,      `VOPERANDW'b0_00_11_00};                                               // vzext, vsext
    end else if (OPMVVD & (Funct6D == 6'b010100)) begin   // VMUNARY0
      case (Vs1D)
        5'b00001: begin ValidUnaryD = 1'b1; VUnaryControlsD = {VOPCLASS_MASK,     `VOPERANDW'b0_10_10_00}; end // vmsbf.m
        5'b00010: begin ValidUnaryD = 1'b1; VUnaryControlsD = {VOPCLASS_MASK,     `VOPERANDW'b0_10_10_00}; end // vmsof.m
        5'b00011: begin ValidUnaryD = 1'b1; VUnaryControlsD = {VOPCLASS_MASK,     `VOPERANDW'b0_10_10_00}; end // vmsif.m
        5'b10000: begin ValidUnaryD = 1'b1; VUnaryControlsD = {VOPCLASS_MASK,     `VOPERANDW'b0_00_10_00}; end // viota.m
        5'b10001: begin ValidUnaryD = 1'b1; VUnaryControlsD = {VOPCLASS_MASK,     `VOPERANDW'b0_00_00_00}; end // vid.v
        default: ;                                                                                // reserved vs1
      endcase
    end else if (OPFVVD & (Funct6D == 6'b010000)) begin   // VWFUNARY0
      ValidUnaryD = (Vs1D == 5'b00000);
      VUnaryWriteFPD  = 1'b1;
      VUnaryControlsD = {VOPCLASS_FMISC,    `VOPERANDW'b0_00_00_00};                                               // vfmv.f.s
    end else if (OPFVVD & (Funct6D == 6'b010010)) begin   // VFUNARY0
      case (Vs1D[4:3])
      // 7:rtz.x 6:rtz.xu 5:- 4:f.f 3:f.x 2:f.xu 1:x.f 0:xu.f
        2'b00:   begin ValidCvtD = 8'b1100_1111; VUnaryControlsD = {VOPCLASS_FCVT,     `VOPERANDW'b0_00_00_00}; end // vfcvt
        2'b01:   begin ValidCvtD = 8'b1101_1111; VUnaryControlsD = {VOPCLASS_FCVT,     `VOPERANDW'b0_01_00_00}; end // vfwcvt
        2'b10:   begin ValidCvtD = 8'b1111_1111; VUnaryControlsD = {VOPCLASS_FCVT,     `VOPERANDW'b0_00_01_00}; end // vfncvt
        default: ;                                                                                     // reserved width group
      endcase
      ValidUnaryD = ValidCvtD[Vs1D[2:0]];
    end else if (OPFVVD & (Funct6D == 6'b010011)) begin   // VFUNARY1
      case (Vs1D)
        5'b00000: begin ValidUnaryD = 1'b1; VUnaryControlsD = {VOPCLASS_FDIV,     `VOPERANDW'b0_00_00_00}; end // vfsqrt.v, on the divider
        5'b00100: begin ValidUnaryD = 1'b1; VUnaryControlsD = {VOPCLASS_FMISC,    `VOPERANDW'b0_00_00_00}; end // vfrsqrt7.v
        5'b00101: begin ValidUnaryD = 1'b1; VUnaryControlsD = {VOPCLASS_FMISC,    `VOPERANDW'b0_00_00_00}; end // vfrec7.v
        5'b10000: begin ValidUnaryD = 1'b1; VUnaryControlsD = {VOPCLASS_FMISC,    `VOPERANDW'b0_00_00_00}; end // vfclass.v
        default: ;                                                                                // reserved vs1
      endcase
    end else if (OPIVID & (Funct6D == 6'b100111)) begin   // vmv<nr>r.v, vs1 holds nr-1
      ValidUnaryD = (Vs1D == 5'd0) | (Vs1D == 5'd1) | (Vs1D == 5'd3) | (Vs1D == 5'd7);
      VUnaryControlsD = {VOPCLASS_MOVE,     `VOPERANDW'b0_00_00_00};
    end
  end

  // Width field sizes the data for unit-stride and strided, and the index (vs2) for indexed
  logic [1:0] VdEEWSelD, Vs2EEWSelD, Vs1EEWSelD;   // relative EEW codes from the tables
  logic [4:0] VLoadStoreClassD;                    // VOPCLASS_LOAD or VOPCLASS_STORE

  assign VLoadStoreClassD = (OpD == 7'b0100111) ? VOPCLASS_STORE : VOPCLASS_LOAD;

  assign {VOpClassD, VReductionD, VdEEWSelD, Vs2EEWSelD, Vs1EEWSelD} =
    VLoadStoreD ? (MopD[0]                                      ? {VLoadStoreClassD, `VOPERANDW'b0_00_11_00} :
                   (MopD == 2'b00) & (LSumopD == 5'b01011)      ? {VLoadStoreClassD, `VOPERANDW'b0_10_00_00} :
                                                                  {VLoadStoreClassD, `VOPERANDW'b0_11_00_00}) :
    VUnaryD     ? VUnaryControlsD : VEUControlsD;

  // Effective element width, log2(EEW): a mask is EEW 1 (000)
  logic [2:0] WideSewD;                            // log2(2*SEW)
  logic [2:0] VExtEEWD;                            // vzext/vsext source: vs1[2:1] = 11 SEW/2, 10 SEW/4, 01 SEW/8

  assign WideSewD = SewD + 3'd1;
  assign VExtEEWD = SewD - (3'd4 - {1'b0, Vs1D[2:1]});

  // EEW select: 00 SEW, 01 2*SEW, 10 mask, 11 explicit
  mux4 #(3) VdEEWMux (SewD, WideSewD, 3'b000, VLSEEWD,                          VdEEWSelD,  VdEEWD);   // load/store data
  mux4 #(3) Vs2EEWMux(SewD, WideSewD, 3'b000, VLoadStoreD ? VLSEEWD : VExtEEWD, Vs2EEWSelD, Vs2EEWD);  // indexed index, vzext/vsext
  mux4 #(3) Vs1EEWMux(SewD, WideSewD, 3'b000, 3'd4,                             Vs1EEWSelD, Vs1EEWD);  // vrgatherei16 index
  assign VdWideD = (VdEEWSelD == 2'b01);

  // FP format is SEW, but 2*SEW for converts between SEW integers and 2*SEW floats
  logic       VFIntConvertD;                       // converts between SEW integer and 2*SEW FP
  logic       VFHalfConvertD;                      // vfwcvt.f.f.v, vfncvt.f.f.w: the only half-precision ops in Zvfhmin
  logic [2:0] VFEEWD;                              // log2(EEW) of the FP operand
  logic       VFEEWSupportedD;                     // FP operand has a supported format

  assign VFIntConvertD   = (VOpClassD == VOPCLASS_FCVT) & (Vs1D[3] ? (Vs1D[2:1] == 2'b01) : Vs1D[4] & VFToIntD);
  assign VFHalfConvertD  = (VOpClassD == VOPCLASS_FCVT) & (Vs1D[4:3] != 2'b00) & (Vs1D[2:0] == 3'b100);
  mux2 #(3) VFEEWMux(SewD, WideSewD, VFIntConvertD, VFEEWD);
  assign VFEEWSupportedD = (VFEEWD == 3'd4) & (P.ZVFH_SUPPORTED | P.ZVFHMIN_SUPPORTED & VFHalfConvertD) |
                           (VFEEWD == 3'd5) & P.ZVE32F_SUPPORTED | (VFEEWD == 3'd6) & P.ZVE64D_SUPPORTED;  // TODO: FP side of widening

  // Legality of instruction decode
  assign VFunctD      = ValidFunct6D[Funct6D[2:0]] & (~VUnaryD | ValidUnaryD) &
                        (~(OPFVVD | OPFVFD) | (STATUS_FS != 2'b00) & VFEEWSupportedD);

  // Main vector instruction decoder
  always_comb
    if (STATUS_VS == 2'b00)                    // vector instr are illegal when VS is off
      VControlsD = `VCTRLW'b0_0_0_0_0_0_1;
    else if (VTYPED[P.XLEN-1] & ~OPCFGD)        // vtype.vill, only vset may execute
      VControlsD = `VCTRLW'b0_0_0_0_0_0_1;
    else begin
      VControlsD = `VCTRLW'b0_0_0_0_0_0_1;     // default illegal instr
      case(OpD)
      // VRegWrite_VWriteInt_VWriteFP_Vset_VALUResult_VALUSrcB_Illegal
        7'b0000111: if (VLSFunctD)                               // vector loads, address from x[rs1]
                        VControlsD = `VCTRLW'b1_0_0_0_1_0_0;
        7'b0100111: if (VLSFunctD)                               // vector stores, data is Vs3 in the Vd field
                        VControlsD = `VCTRLW'b0_0_0_0_0_1_0;
        7'b1010111: if      (VsetvliD | VsetivliD | VsetvlD)     // vsetvli, vsetivli, vsetvl
                        VControlsD = `VCTRLW'b0_1_0_1_0_0_0;
                    else if (VFunctD & VUnaryWriteIntD)          // vmv.x.s, vcpop.m, vfirst.m write rd
                        VControlsD = `VCTRLW'b0_1_0_0_0_0_0;
                    else if (VFunctD & VUnaryWriteFPD)           // vfmv.f.s writes fd
                        VControlsD = `VCTRLW'b0_0_1_0_0_0_0;
                    else if (VFunctD)                            // vector arithmetic writes vd
                        VControlsD = `VCTRLW'b1_0_0_0_0_0_0;
        default:        VControlsD = `VCTRLW'b0_0_0_0_0_0_1;
      endcase
    end

  // control bits
  logic VALUOpD;                                   // instruction uses Funct6 to select the valu operation
  logic IllegalVEncodingD;                         // not a supported vector encoding
  logic IllegalVOperandD;                          // an operand is reserved under the current vtype

  assign {VRegWriteD, VWriteIntD, VWriteFPD, VsetD, VALUResultSrcD, VALUSrcBD, IllegalVEncodingD} = VControlsD;
  assign IllegalVPUInstrD = IllegalVEncodingD | IllegalVOperandD;
  assign VALUOpD = (OPIVVD | OPIVXD | OPIVID);
  assign VSubD  = ((Funct6D == 6'b000010) | (Funct6D[5:2] == 4'b0001)) & VALUOpD;
  assign VRSubD = (Funct6D == 6'b000011) & VALUOpD;
  assign VMaxD  = (Funct6D[5:1] == 5'b00011) & VALUOpD;
  assign VUnsignedD = (Funct6D[5:2] == 4'b0001) & ~Funct6D[0] & VALUOpD;
  // VALU decoder
  always_comb begin
    VALUSelectD = 3'b000;
    if (VALUOpD)
      case (Funct6D)
        6'b000100: VALUSelectD = 3'b010; // vminu
        6'b000101: VALUSelectD = 3'b010; // vmin
        6'b000110: VALUSelectD = 3'b010; // vmaxu
        6'b000111: VALUSelectD = 3'b010; // vmax
        6'b001001: VALUSelectD = 3'b101; // vand
        6'b001010: VALUSelectD = 3'b011; // vor
        6'b001011: VALUSelectD = 3'b100; // vxor
        default:   VALUSelectD = 3'b000;
      endcase
  end

  // lane result select: 000 for alu, 001 for vmul, 010 for move, 011 for shift, 100 for slide
  always_comb begin
    case (VOpClassD)
      VOPCLASS_MUL: VLaneSelectD = 3'b001;
      VOPCLASS_MOVE: VLaneSelectD = 3'b010; //***SK: VOPCLASS_MOVE includes more than vmv.v.v/vmv.v.x. vmerge, mask logicals, vredand/or/xor, and vmvr.v
      VOPCLASS_SHIFT: VLaneSelectD = 3'b011; // vsll, vsrl, vsra, vssrl, vssra
      VOPCLASS_SLIDE: VLaneSelectD = 3'b100; // vslideup, vslidedown, vslide1up, vslide1down
      default:      VLaneSelectD = 3'b000;
    endcase
  end

  // vshifter controls
  // shift select: 00 = sll, 10 = srl, 11 = sra (01 reserved, e.g. rotate)
  logic VShiftRightD;
  assign VShiftRightD  = (Funct6D[5:2] == 4'b1010);         // vsrl, vsra, vssrl, vssra
  assign VShiftSelectD = {VShiftRightD, VShiftRightD & Funct6D[0]};  // arithmetic is the LSB of funct6

  // vmul controls
  // OPM only: vsmul (OPIVV/OPIVX) shares funct6 100111 with vmulh
  logic VMulOpD;
  assign VMulOpD     = OPMVVD | OPMVXD;
  assign VMulSelectD = {VMulOpD & (Funct6D[5:3] == 3'b111),                                  // vwmul* (and vwmacc*)
                        VMulOpD & (Funct6D[5:2] == 4'b1001) & (Funct6D[1:0] != 2'b01)};      // vmulh, vmulhu, vmulhsu

  // signedness of vs1 (or rs1) and vs2
  // vmulhu/vwmulu 00, vmulhsu/vwmulsu 10, vmulh/vwmul 11 (funct6[1:0]); low-half products ignore signedness
  // vwmaccu 00, vwmacc 01, vwmaccus 10, vwmaccsu 11 (funct6[1:0]) give {00, 11, 01, 10}
  always_comb
    if (VMulOpD & ((Funct6D[5:2] == 4'b1001) | (Funct6D[5:2] == 4'b1110)))
      VMulSignD = {Funct6D[1] & Funct6D[0], Funct6D[1]};
    else if (VMulOpD & (Funct6D[5:2] == 4'b1111))
      VMulSignD = {Funct6D[0], Funct6D[1] ^ Funct6D[0]};
    else
      VMulSignD = 2'b00;


  // FP lane decoder
  //   VFUnit: 000 FMA, 001 divide/sqrt, 010 convert, 011 compare, 100 sign injection, 101 classify, 110 rec7/rsqrt7
  //   VFOperandOrder {X, Y, Z}: 00 vs2 vs1 vd, 01 vs1 vs2 vd, 10 vs1 vd vs2, 11 vs2 vs1 vs1 (reduction)
  //   Move sign-injects its source with itself
  always_comb begin
    VFUnitD         = 3'b000;
    VFOpCtrlD       = 3'b000;
    VFToIntD        = 1'b0;
    VFOperandOrderD = VReductionD ? 2'b11 : 2'b00;
    VFMoveD         = 1'b0;
    case (VOpClassD)
      VOPCLASS_FMA: casez (Funct6D)
        6'b0000?1, 6'b1100?1: VFOpCtrlD = 3'b110;                             // vf(w)redusum vf(w)redosum
        6'b100100, 6'b111000: VFOpCtrlD = 3'b100;                             // vfmul vfwmul
        6'b100111: begin      VFOpCtrlD = 3'b111; VFOperandOrderD = 2'b01; end // vfrsub
        6'b1010??: begin                                                      // vfmadd vfnmadd vfmsub vfnmsub
          VFOpCtrlD = {1'b0, Funct6D[0], ^Funct6D[1:0]}; VFOperandOrderD = 2'b10;
        end
        6'b1?11??: begin                                                      // vf(w)macc vf(w)nmacc vf(w)msac vf(w)nmsac
          VFOpCtrlD = {1'b0, Funct6D[0], ^Funct6D[1:0]}; VFOperandOrderD = 2'b01;
        end
        default:              VFOpCtrlD = {2'b11, Funct6D[1]};                // vf(w)add vf(w)sub vfwadd.w vfwsub.w
      endcase
      VOPCLASS_FDIV: begin
        VFUnitD   = 3'b001;
        VFOpCtrlD = {2'b00, Funct6D == 6'b010011};                            // vfsqrt
        if (Funct6D == 6'b100001) VFOperandOrderD = 2'b01;                    // vfrdiv
      end
      VOPCLASS_FCVT: begin                                                    // vs1 field selects conversion type
        VFUnitD   = 3'b010;
        VFToIntD  = ~(Vs1D[2] ^ Vs1D[1]);
        VFOpCtrlD = {Vs1D[2:1] == 2'b01, (VFToIntD ? VdEEWD : Vs2EEWD) == 3'd6, Vs1D[0]};  // IntToFp Int64 Signed
      end
      VOPCLASS_FCMP: begin
        VFUnitD = 3'b011;
        casez (Funct6D)
          6'b0001??:            VFOpCtrlD = {1'b1, ~Funct6D[1], Funct6D[1]};  // vfmin vfmax vfredmin vfredmax
          6'b011000:            VFOpCtrlD = 3'b010;                           // vmfeq
          6'b011001:            VFOpCtrlD = 3'b011;                           // vmfle
          6'b011011:            VFOpCtrlD = 3'b001;                           // vmflt
          6'b011100:            VFOpCtrlD = 3'b111;                           // vmfne
          6'b011101: begin      VFOpCtrlD = 3'b001; VFOperandOrderD = 2'b01; end // vmfgt
          6'b011111: begin      VFOpCtrlD = 3'b011; VFOperandOrderD = 2'b01; end // vmfge
          default:              VFOpCtrlD = 3'b000;
        endcase
      end
      VOPCLASS_FMISC: case (Funct6D)
        6'b010011: begin                                                      // VFUNARY1
          VFUnitD   = Vs1D[4] ? 3'b101 : 3'b110;                              // vfclass, or vfrsqrt7 vfrec7
          VFOpCtrlD = {2'b00, ~Vs1D[0]};                                      // vfrsqrt7
        end
        6'b010000, 6'b010111: begin                                           // vfmv.f.s vfmv.s.f vfmv.v.f vfmerge
          VFUnitD = 3'b100;
          VFMoveD = 1'b1;
        end
        default: begin                                                        // vfsgnj vfsgnjn vfsgnjx
          VFUnitD   = 3'b100;
          VFOpCtrlD = {1'b0, Funct6D[1:0]};
        end
      endcase
      default: ;                                                              // TODO: vfslide1up/down belong in the integer EU?
    endcase
  end

  assign VFMergeD    = VFMoveD & Funct6D[0] & ~VMD;                           // vs2 in the elements whose mask bit is clear
  assign VFStaticRmD = (VOpClassD == VOPCLASS_FCVT) & ((Vs1D[2:1] == 2'b11) | (Vs1D == 5'b10101));
  assign VFRmD       = Vs1D[1] ? RM_RTZ : RM_ROD;                             // vf(w/n)cvt.rtz, or vfncvt.rod

  // Reserved operands: element width, group size and alignment, and overlap
  logic VdEnD;                                     // a vector register is used as an operand
  logic VWholeRegD;                                // vmv<nr>r.v, vl<nr>r.v, vs<nr>r.v
  logic VdNoOverlapD;                              // vd may not overlap a source, nor v0 when masked

  assign VdEnD  = VRegWriteD | (OpD == 7'b0100111);                                 // written, or store data
  assign Vs2EnD = VLoadStoreD ? MopD[0] :                                           // load/store: only the index
                  (OpD == 7'b1010111) & ~OPCFGD & ~(OPMVVD & (Funct6D == 6'b010100) & (Vs1D == 5'b10001));  // not vid.v
  assign Vs1EnD = (OPIVVD | OPMVVD | OPFVVD) & ~VUnaryD;
  assign VScalarMoveD = (OPMVXD | OPFVFD) & (Funct6D == 6'b010000) | VUnaryWriteIntD | VUnaryWriteFPD;
  assign VWholeRegD   = OPIVID & (Funct6D == 6'b100111) | VLSModeD[6];
  assign DirectReadD  = (VOpClassD == VOPCLASS_GATHER) | (VOpClassD == VOPCLASS_COMPRESS);
  assign VdNoOverlapD = (VOpClassD == VOPCLASS_GATHER) | (VOpClassD == VOPCLASS_COMPRESS) |
                        (VOpClassD == VOPCLASS_MASK) | (VOpClassD == VOPCLASS_SLIDE) & ~Funct6D[0];   // slideups

  // v0 is an operand of vadc, vsbc, vmerge, and vfmerge and not a mask
  logic V0OperandD;
  assign V0OperandD = (OPIVVD | OPIVXD | OPIVID) & ((Funct6D == 6'b010000) | (Funct6D == 6'b010010) | (Funct6D == 6'b010111)) |
                      OPFVFD & (Funct6D == 6'b010111);
  assign VMaskedD = ~VMD & ~V0OperandD;
  assign VWriteElementsD = VWholeRegD                   ? 2'b11 :
                           (VdEEWD == 3'b000)           ? 2'b10 :
                           (VReductionD | VScalarMoveD) ? 2'b01 : 2'b00;

  vreserved #(P) vreserved(.SewD, .VlmulD(VTYPED[2:0]), .VdD, .Vs2D, .Vs1D, .VdEEWD, .Vs2EEWD, .Vs1EEWD,
    .VdEnD, .Vs2EnD, .Vs1EnD, .VReductionD, .VScalarMoveD, .VWholeRegD, .NfD(VLoadStoreD ? NfD : Vs1D[2:0]),
    .VLSModeD, .VMD, .VRegWriteD, .VdNoOverlapD, .IllegalVOperandD);

  // load/store runs in LSU; arithmetic categories set by class above
  assign VEUTypeD = VLoadStoreD       ? VEUTYPE_MEM :
                    (OPFVVD | OPFVFD) ? VEUTYPE_FP : VEUTYPE_INT;

  // second operand: 00 = vs1, 01 = imm, 10 = rs1 or fs1
  always_comb
    if      (OPIVID)                           VALUSrcAD = 2'b01;
    else if (OPIVXD | OPFVFD | OPMVXD | OPCFGD) VALUSrcAD = 2'b10;
    else                                       VALUSrcAD = 2'b00;

endmodule
