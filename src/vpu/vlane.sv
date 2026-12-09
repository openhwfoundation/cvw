///////////////////////////////////////////
// vlane.sv
//
// Written: eoinoconnell04@gmail.com
// Created: 30 October 2026
// Modified: 27 November 2026, angela20061015@gmail.com
//
// Purpose: vector integer execution unit lane. valu, vmul, vmerge/vmv, and vshifter.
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
////////////////////////////////////////////////////////////////////////////////////////////////

module vlane import cvw::*;  #(parameter cvw_t P) (
  input  logic              clk, reset,
  input  logic              StallM, FlushM,  // for the vmul Memory stage registers
  input  logic [P.ELEN-1:0] SrcA, SrcB,      // lane operands
  input  logic [7:0]        V0E,             // v0 mask bits of the lane's elements, element 0 in bit 0
  input  logic              VME,             // vm: 1 = vmv / unmasked, 0 = vmerge which follows v0
  input  logic [2:0]        VSEWE,           // vtype.vsew: 000 e8, 001 e16, 010 e32, 011 e64
  input  logic [2:0]        VALUSelectE,
  input  logic              VSubE,
  input  logic              VRSubE,
  input  logic              VMaxE,
  input  logic              VUnsignedE,
  input  logic [1:0]        VLaneSelectE,    // 00 = valu, 01 = vmul, 10 = move, 11 = shift
  input  logic [1:0]        VShiftSelectE,   // 00 = sll, 10 = srl, 11 = sra
  input  logic [1:0]        VMulSelectE,     // 00 = vmul, 01 = vmulh, 10 = vwmul
  input  logic [1:0]        VMulSignE,       // {SrcA signed, SrcB signed}
  input  logic [P.ELEN-1:0] SrcC,            // vmul addend: vd, or vs2 for vmadd/vnmsub
  input  logic              VMulAccE,        // multiply-accumulate
  input  logic              VMulNegE,        // subtract the product from the addend
  output logic [P.ELEN-1:0] LaneResultE,      // lane result in Execute stage
  output logic [P.ELEN-1:0] ProductM         // vmul result in Memory stage
);

  logic [P.ELEN-1:0] SumE, ShiftE, MergeE;

  valu #(P) valu(.A(SrcA), .B(SrcB), .VALUSelect(VALUSelectE), .VSub(VSubE), .VRSub(VRSubE), .VMax(VMaxE), .VUnsigned(VUnsignedE), .VALUResult(SumE));

  // vmul, vmulh*, vwmul*, vmacc/vnmsac/vmadd/vnmsub, vwmacc*. Currently widening multiplies return only the lower half of the elements
  // The product is ready in Memory stage and is selected in vieu after the M register
  vmul #(P) vmul(.clk, .reset, .StallM, .FlushM, .SrcA, .SrcB, .SEW(VSEWE), .MulSelect(VMulSelectE), .MulSign(VMulSignE),
                 .Addend(SrcC), .Acc(VMulAccE), .Neg(VMulNegE), .Product(ProductM));

  // vsll, vsrl, vsra: shift each element of vs2 (SrcB) by the matching element of SrcA (vs1, rs1 or uimm5)
  vshifter #(P) vshift(.A(SrcB), .B(SrcA), .SEW(VSEWE), .Right(VShiftSelectE[1]), .SubArith(VShiftSelectE[0]), .Y(ShiftE));

  // vmerge, vmv.v: each element of SrcA (vs1, rs1 or simm5) where selected by v0 or vm, otherwise SrcB (vs2)
  vmerge #(P) vmerge(.A(SrcA), .B(SrcB), .M(V0E), .vm(VME), .SEW(VSEWE), .Ymerge(MergeE));

  always_comb
    case (VLaneSelectE)
      2'b00:   LaneResultE = SumE;
      2'b01:   LaneResultE = '0;       // vmul, ProductM is selected in Memory stage
      2'b10:   LaneResultE = MergeE;   // vmerge, vmv
      2'b11:   LaneResultE = ShiftE;
      default: LaneResultE = SumE;
    endcase

endmodule
