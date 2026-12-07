///////////////////////////////////////////
// vgather.sv
//
// Written: Sophie Khuu skhuu@g.hmc.edu
// Created: 22 Nov 2026
//
// Purpose: RISC-V Vector Gather Unit
//
// Documentation: RISC-V System on Chip Design Volume 2
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2021-26 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

module vgather import cvw::*; #(parameter cvw_t P) (
  input  logic                      clk, reset,
  input  logic                      Stall,
  input  logic                      Flush,
  input  logic                      DirectRead, // gather is running and beat is valid
  input  logic [BEATBITLEN-1:0]     Beat,         // beat number from vieufsm (vs1 beat that holds element k)
  input  logic [1:0]                SEW,
  input  logic [2:0]                Funct3,       // 000 = .vv, 100 = .vx, 011 = .vi
  input  logic [P.XLEN-1:0]         SrcA,           // scalar source A (rs1) = index for .vx
  input  logic [4:0]                Imm,          // uimm5 = the index for .vi
  input  logic [BLEN-1:0]           VSrcA,        // vs1 beat number Beat (indices)
  input  logic [BLEN-1:0]           VSrcB,        // the vs2 beat read from bank DirectBankM
  output logic                      HoldBeat,     // tells vieufsm to stay on this beat, it has more elements
  output logic [BEATBITLEN-1:0]     DirectBankM,  // to Decode: the vs2 bank to read directly
  output logic [BLEN-1:0]           VGatherResult,   // vd[k], copied into every element of the beat
  output logic [BEATBITLEN-1:0]     VGatherBeat,     // vd beat that holds element k
  output logic [BLEN/8-1:0]         VGatherByteMask  // bytes of element k
);

  localparam BEATBITLEN = $clog2(P.VLEN/P.ELEN) + 1;
  localparam BLEN    = P.VPU_INT_BLEN;
  localparam BEATS   = P.VLEN / BLEN;
  localparam BYTES   = BLEN / 8;
  localparam OFFBITS = $clog2(BLEN/8); // bits of a byte offset within one beat

  // first pass (reads vs1[k] and calculates where vs2[i] is)
  logic [OFFBITS-1:0]               KPos, KPosNext;   // k iterates from 0 to the last element in the beat
  logic [OFFBITS-1:0]               LastKPos;         // KPos of the last element in the beat
  logic                             ValidE;           // KPos is valid this cycle (not the extra beat)
  logic [P.ELEN-1:0]                Vs1Index;         // vs1[k]
  logic [P.ELEN-1:0]                Index;            // i = vs1[k], rs1, or uimm5
  logic [BEATBITLEN-1:0]            DirectBankE;      // vs2 bank that holds element i
  logic [OFFBITS-1:0]               PositionE;        // where element i is in that bank
  logic                             OutOfRangeE;
  // one cycle later (Decode reads vs2 bank DirectBankM)
  logic [OFFBITS-1:0]               PositionM, KPosM;
  logic [BEATBITLEN-1:0]            KBeatM;
  logic                             OutOfRangeM, ValidM;
  // second pass (picks vs2[i] from beat and writes to vd)
  logic [OFFBITS-1:0]               Position2, KPos2;
  logic [BEATBITLEN-1:0]            KBeat2;
  logic                             OutOfRange2, Valid2;
  logic [P.ELEN-1:0]                Element;         // vs2[i]
  logic [P.ELEN-1:0]                GatherEl;        // vs2[i] or 0 if i >= VLMAX

// fsm only counts beats, so KPos counts the elements inside the beat
// and HoldBeat keeps the fsm on this beat until KPos reaches the last element
// fsm runs one extra beat (2 cycles) for the last two elements to complete their second pass
  always_comb
    if (Beat < BEATBITLEN'(BEATS))
      case (SEW)
        2'b00:   LastKPos = OFFBITS'(BLEN/8 - 1);
        2'b01:   LastKPos = OFFBITS'(BLEN/16 - 1);
        2'b10:   LastKPos = OFFBITS'(BLEN/32 - 1);
        default: LastKPos = OFFBITS'(BLEN/64 - 1);
      endcase
    else         LastKPos = OFFBITS'(1);

  assign HoldBeat = DirectRead & (KPos != LastKPos);

  always_comb // KPos counts 0, 1, 2, ... goes back to 0 after last element in the beat
    if (KPos == LastKPos) KPosNext = '0;
    else          KPosNext = KPos + 1;

  flopenrc #(OFFBITS) kposreg(clk, reset, Flush | ~DirectRead, ~Stall, KPosNext, KPos); // KPos is cleared to 0 when no gather running

  assign ValidE = DirectRead & (Beat < BEATBITLEN'(BEATS));

// vs1[k]: pick element KPos out of the vs1 beat
  velementmux #(P) indexmux(.Beat(VSrcA), .ElementNumber(KPos), .SEW, .Element(Vs1Index));

  // .vv uses index from vs1[k], .vx and .vi use the same index (SrcA or uimm5) for every element
  always_comb
    case (Funct3)
      3'b100:  Index = P.ELEN'(SrcA);        // vrgather.vx
      3'b011:  Index = P.ELEN'(Imm);       // vrgather.vi
      default: Index = Vs1Index;       // vrgather.vv
    endcase

  // divide = shift right
  always_comb // DirectBank = i / (elements per beat)
    case (SEW)
      2'b00:   DirectBankE = BEATBITLEN'(Index >> $clog2(BLEN/8));
      2'b01:   DirectBankE = BEATBITLEN'(Index >> $clog2(BLEN/16));
      2'b10:   DirectBankE = BEATBITLEN'(Index >> $clog2(BLEN/32));
      default: DirectBankE = BEATBITLEN'(Index >> $clog2(BLEN/64));
    endcase

  always_comb // Position = i mod (elements per beat), mod = keep the bottom bits
    case (SEW)
      2'b00:   PositionE = OFFBITS'(Index[$clog2(BLEN/8)-1:0]);
      2'b01:   PositionE = OFFBITS'(Index[$clog2(BLEN/16)-1:0]);
      2'b10:   PositionE = OFFBITS'(Index[$clog2(BLEN/32)-1:0]);
      default: PositionE = OFFBITS'(Index[$clog2(BLEN/64)-1:0]);
    endcase

  always_comb // i >= VLMAX gives 0
    case (SEW)
      2'b00:   OutOfRangeE = |(Index >> $clog2(P.VLEN/8));    // VLMAX = VLEN/8
      2'b01:   OutOfRangeE = |(Index >> $clog2(P.VLEN/16));
      2'b10:   OutOfRangeE = |(Index >> $clog2(P.VLEN/32));
      default: OutOfRangeE = |(Index >> $clog2(P.VLEN/64));
    endcase

// DirectBankM goes back to Decode to read vs2, everything else waits one more cycle until that vs2 beat is VSrcB
  flopenrc #(BEATBITLEN+2*OFFBITS+BEATBITLEN+2) mreg(clk, reset, Flush, ~Stall,
    {DirectBankE, PositionE, KPos,  Beat,   OutOfRangeE, ValidE},
    {DirectBankM, PositionM, KPosM, KBeatM, OutOfRangeM, ValidM});
  flopenrc #(2*OFFBITS+BEATBITLEN+2) secondpassreg(clk, reset, Flush, ~Stall,
    {PositionM, KPosM, KBeatM, OutOfRangeM, ValidM},
    {Position2, KPos2, KBeat2, OutOfRange2, Valid2});

// vs2[i]: picks element Position out of the vs2 beat
  velementmux #(P) elementmux(.Beat(VSrcB), .ElementNumber(Position2), .SEW, .Element(Element));

  always_comb
    if (OutOfRange2) GatherEl = '0;     //i too big
    else             GatherEl = Element;    //otherwise answer is vs2[i]

// copies the element into every element of the beat, then byte mask writes only element k
  always_comb
    case (SEW)
      2'b00:   VGatherResult = {(BLEN/8){GatherEl[7:0]}};
      2'b01:   VGatherResult = {(BLEN/16){GatherEl[15:0]}};
      2'b10:   VGatherResult = {(BLEN/32){GatherEl[31:0]}};
      default: VGatherResult = {(BLEN/64){GatherEl}};
    endcase

  assign VGatherBeat = KBeat2;  //which vd beat

  always_comb
    if (Valid2) VGatherByteMask = ~({BYTES{1'b1}} << (1 << SEW)) << (KPos2 << SEW); //build mask thats 1 on bytes of el. k and 0 everywhere else
    else        VGatherByteMask = '0;

endmodule
