///////////////////////////////////////////
// vserial.sv
//
// Written: Sophie Khuu skhuu@g.hmc.edu
// Created: 29 Nov 2026
//
// Purpose: RISC-V Serially Processed Vector Units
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

module vserial import cvw::*; #(parameter cvw_t P) (
  input  logic                      clk, reset,
  input  logic                      StallE, FlushE,
  input  logic                      BeatValidE,
  input  logic                      VSerialE,
  input  logic [1:0]                VSerialSelectE,     // 00 = slide and 01 = gather
  input  logic [BEATBITLEN-1:0]     BeatE,
  input  logic [1:0]                SEWE,
  input  logic [5:0]                Funct6E,
  input  logic [2:0]                Funct3E,
  input  logic [4:0]                ImmE,
  input  logic [P.XLEN-1:0]         R1E,
  input  logic [$clog2(P.VLEN):0]   VlE,
  input  logic [4:0]                Vs1E, Vs2E, //vs1 and vs2 reg numbers
  input  logic [BLEN-1:0]           VSrcAE,
  input  logic [BLEN-1:0]           VSrcBE,
  output logic                      ExtraBeatE,       // run one beat past the last (for slidedown and gather)
  output logic                      HoldBeatE,        // stays on this beat (for gather)
  output logic [4:0]                DirectVs1E, DirectVs2E, // the registers the banks read directly (0 when not direct reading)
  output logic [BANKBITS-1:0]       DirectVs1BankE, DirectVs2BankE, // banks the EU reads directly (0 when not direct reading)
  output logic [BLEN-1:0]           VSerialResultE,
  output logic [BEATBITLEN-1:0]     VSerialBeatE,
  output logic [BLEN/8-1:0]         VSerialByteMaskE
);

  localparam BEATBITLEN = $clog2(P.VLEN/P.ELEN) + 1;
  localparam BLEN = P.VPU_INT_BLEN;
  localparam BANKBITS = $clog2(P.VPU_BANKS);

  logic                             SlideE, GatherE;
  logic                             GatherHoldE;
  logic                             DirectReadE;      // gather running and beat valid, so read banks directly
  logic [BEATBITLEN-1:0]            DirectBankM;      // vs2 bank gather reads
  logic [BLEN-1:0]                  VSlideResultE, VGatherResultE;
  logic [BEATBITLEN-1:0]            VSlideBeatE, VGatherBeatE;
  logic [BLEN/8-1:0]                VSlideByteMaskE, VGatherByteMaskE;

  assign SlideE  = VSerialE & (VSerialSelectE == 2'b00);
  assign GatherE = VSerialE & (VSerialSelectE == 2'b01);

  vslide #(P) vslide(.clk, .reset, .NextBeat(BeatValidE & ~StallE), .VSrcB(VSrcBE), .SrcA(R1E), .Imm(ImmE), .Funct3(Funct3E), .Down(Funct6E[0]),
                     .SEW(SEWE), .Vl(VlE), .Beat(BeatE), .VSlideResult(VSlideResultE), .VSlideBeat(VSlideBeatE), .VSlideByteMask(VSlideByteMaskE));

  vgather #(P) vgather(.clk, .reset, .Stall(StallE), .Flush(FlushE), .DirectRead(DirectReadE), .Beat(BeatE), .SEW(SEWE), .Funct3(Funct3E), .SrcA(R1E), .Imm(ImmE),
                       .VSrcA(VSrcAE), .VSrcB(VSrcBE), .HoldBeat(GatherHoldE), .DirectBankM,
                       .VGatherResult(VGatherResultE), .VGatherBeat(VGatherBeatE), .VGatherByteMask(VGatherByteMaskE));

// slidedown needs one beat past last vs2 beat, gather needs for second pass
  assign ExtraBeatE = (SlideE & Funct6E[0]) | GatherE;
  assign HoldBeatE  = GatherHoldE;

  assign DirectReadE = GatherE & BeatValidE; // banks read vs1 and vs2 directly while gather has a valid beat
  assign DirectVs1E  = {5{DirectReadE}} & Vs1E;
  assign DirectVs2E  = {5{DirectReadE}} & Vs2E;

// for vs1 bank: decode reads one cycle ahead, so the next beat once this beat's last element is read
// vs2 bank: the bank gather picks
  assign DirectVs1BankE = {BANKBITS{DirectReadE}} & BANKBITS'(BeatE + BEATBITLEN'(~GatherHoldE));
  assign DirectVs2BankE = {BANKBITS{DirectReadE}} & BANKBITS'(DirectBankM);

//picks serial unit's result, will become mux4 w/ full VSerialSelectE once compress and mask scan added
  mux2 #(BLEN)       resultmux(VSlideResultE, VGatherResultE, VSerialSelectE[0], VSerialResultE);
  mux2 #(BEATBITLEN) beatmux(VSlideBeatE, VGatherBeatE, VSerialSelectE[0], VSerialBeatE);
  mux2 #(BLEN/8)     bytemaskmux(VSlideByteMaskE, VGatherByteMaskE, VSerialSelectE[0], VSerialByteMaskE);

endmodule
