///////////////////////////////////////////
// btb.sv
//
// Written:  Rose Thompson rose@rosethompson.net 15 February 2021
// Modified: David Harris
//
// Purpose: Branch target buffer.
//
// Documentation: RISC-V System on Chip Design
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwfoundation/cvw
//
// Copyright (C) 2021-26 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

module btb import cvw::*; #(parameter cvw_t P,
                            parameter Depth = 10) (
  input  logic              clk,
  input  logic              reset,
  input  logic              StallF, StallD, StallE, StallM, StallW, FlushD, FlushE, FlushM, FlushW,
  input  logic [P.XLEN-1:0] PCNextF, PCF, PCD, PCE, PCM, // PC at various stages
  output logic [P.XLEN-1:0] BPBTAF,                      // BTB's guess at PC
  output logic [3:0]        BTBIClassF,                  // BTB's guess at instruction class
  output logic              BPBTAWrongM,                 // BTB target prediction was wrong
  // update
  input  logic              IClassWrongM,                // BTB's instruction class guess was wrong
  input  logic [P.XLEN-1:0] IEUAdrE,                     // Branch/jump target address to insert into btb
  input  logic [P.XLEN-1:0] IEUAdrM,                     // Branch/jump target address to insert into btb
  input  logic [3:0]        IClassD,                     // Instruction class to insert into btb
  input  logic [3:0]        IClassE,                     // Instruction class to insert into btb
  input  logic [3:0]        IClassM,                     // Instruction class to insert into btb
  input  logic [3:0]        IClassW,
  output logic              BPBorrowF                    // borrow a cycle to update the single-ported BTB
);

  logic [Depth-1:0]        PCNextFIndex, PCFIndex, PCDIndex, PCEIndex, PCMIndex, PCWIndex;
  logic                    MatchD, MatchE, MatchM, MatchW, MatchX;
  logic [P.XLEN+3:0]       ForwardBTBPredF;
  logic [P.XLEN+3:0]       TableBTBPredF;
  logic [P.XLEN-1:0]       IEUAdrW;
  logic [P.XLEN-1:0]       PCW;
  logic [P.XLEN-1:0]       BPBTAD, BPBTAE;
  logic                    BPBTAWrongE;
  logic                    BTBWrongM;

  // hashing function for indexing the PC
  // We have Depth bits to index, but XLEN bits as the input.
  // bit 0 is always 0, bit 1 is 0 if using 4 byte instructions, but is not always 0 if
  // using compressed instructions.  XOR bit 1 with the MSB of index.
  assign PCFIndex = {PCF[Depth+1] ^ PCF[1], PCF[Depth:2]};
  assign PCDIndex = {PCD[Depth+1] ^ PCD[1], PCD[Depth:2]};
  assign PCEIndex = {PCE[Depth+1] ^ PCE[1], PCE[Depth:2]};
  assign PCMIndex = {PCM[Depth+1] ^ PCM[1], PCM[Depth:2]};
  assign PCWIndex = {PCW[Depth+1] ^ PCW[1], PCW[Depth:2]};

  assign PCNextFIndex = {PCNextF[Depth+1] ^ PCNextF[1], PCNextF[Depth:2]};

  assign MatchD = PCFIndex == PCDIndex;
  assign MatchE = PCFIndex == PCEIndex;
  assign MatchM = PCFIndex == PCMIndex;
  assign MatchW = PCFIndex == PCWIndex;
  assign MatchX = MatchD | MatchE | MatchM | MatchW;

  assign ForwardBTBPredF = MatchD ? {IClassD, BPBTAD} :
                           MatchE ? {IClassE, IEUAdrE} :
                           MatchM ? {IClassM, IEUAdrM} :
                           {IClassW, IEUAdrW};

  assign {BTBIClassF, BPBTAF} = MatchX ? ForwardBTBPredF : {TableBTBPredF};

  // An optimization may be using a PC relative address.

  // The single-ported BTB is read every Fetch cycle.  Updates wait in bpholdbuf until the port is free.
  // With BP_BTB_BANKS > 1, the low index bits (PC[2] first) select a bank, so a bank drains its buffer
  // whenever Fetch is stalled or reads another bank.
  if (P.ONE_PORT_BP_SRAM) begin : onePort
    localparam BANKS           = P.BP_BTB_BANKS;
    localparam BANK_BITS       = $clog2(BANKS);
    localparam BANK_INDEX_BITS = Depth - BANK_BITS;
    logic [BANKS-1:0]  BPBankBorrowF, BPBankSelF;
    logic [P.XLEN+3:0] BPBankReadF[BANKS-1:0];
    logic [P.XLEN+3:0] BPBankReadSelF[BANKS-1:0];
    logic [P.XLEN+3:0] BTBWriteDataM;

    assign BTBWriteDataM = {IClassM, IEUAdrM};

    for (genvar bank = 0; bank < BANKS; bank++) begin : bankgen
      logic                       RAMce, RAMwe, BPBankWrongM, BPReadBankNextF, BPWriteBankM;
      logic [BANK_INDEX_BITS-1:0] RAMAdr, BPReadIndexNextF, BPReadIndexF, BPWriteIndexM;
      logic [P.XLEN+3:0]          RAMDin, RAMDout;

      if (BANKS == 1) begin : sel
        assign BPReadBankNextF  = 1'b1;
        assign BPBankSelF[bank] = 1'b1;
        assign BPWriteBankM     = 1'b1;
      end else begin : sel
        assign BPReadBankNextF  = PCNextFIndex[BANK_BITS-1:0] == BANK_BITS'(bank);
        assign BPBankSelF[bank] = PCFIndex[BANK_BITS-1:0] == BANK_BITS'(bank);
        assign BPWriteBankM     = PCMIndex[BANK_BITS-1:0] == BANK_BITS'(bank);
      end
      assign BPReadIndexNextF = PCNextFIndex[Depth-1:BANK_BITS];
      assign BPReadIndexF     = PCFIndex[Depth-1:BANK_BITS];
      assign BPWriteIndexM    = PCMIndex[Depth-1:BANK_BITS];
      assign BPBankWrongM     = BTBWrongM & BPWriteBankM;

      bpholdbuf #(.DEPTH(2**BANK_INDEX_BITS), .WIDTH(P.XLEN+4), .ENTRIES(P.BP_HOLDBUF_ENTRIES)) holdbuf(.clk, .reset,
        .StallF, .StallW, .FlushW, .BPReadBankNextF, .BPReadIndexNextF, .BPReadIndexF, .BPReadDataF(BPBankReadF[bank]),
        .BPBankWrongM, .BPWriteIndexM, .BPWriteDataM(BTBWriteDataM), .BPBorrowF(BPBankBorrowF[bank]),
        .RAMce, .RAMwe, .RAMAdr, .RAMDin, .RAMDout);

      ram1p1rwbe #(.USE_SRAM(P.USE_SRAM), .DEPTH(2**BANK_INDEX_BITS), .WIDTH(P.XLEN+4)) memory(
        .clk, .ce(RAMce), .addr(RAMAdr), .dout(RAMDout), .din(RAMDin), .we(RAMwe), .bwe('1));

      assign BPBankReadSelF[bank] = BPBankReadF[bank] & {(P.XLEN+4){BPBankSelF[bank]}};
    end

    or_rows #(BANKS, P.XLEN+4) BankOr(.a(BPBankReadSelF), .y(TableBTBPredF));
    assign BPBorrowF = |BPBankBorrowF;

  end else begin : twoPort
    assign BPBorrowF = 1'b0;
    ram2p1r1wbe #(.USE_SRAM(P.USE_SRAM), .DEPTH(2**Depth), .WIDTH(P.XLEN+4)) memory(
      .clk, .ce1(~StallF | reset), .ra1(PCNextFIndex), .rd1(TableBTBPredF),
      .ce2(~StallW & ~FlushW), .wa2(PCMIndex), .wd2({IClassM, IEUAdrM}), .we2(BTBWrongM), .bwe2('1));

  end

  flopenrc #(P.XLEN) BTBD(clk, reset, FlushD, ~StallD, BPBTAF, BPBTAD);

  // BPBTAE is not strictly necessary.  However it is used by two parts of wally.
  // 1. It gates updates to the BTB when the prediction does not change.  This saves power.
  // 2. BPBTAWrongE is used by the performance counters to track when the BTB's BPBTA or instruction class is wrong.
  flopenrc #(P.XLEN) BTBTargetEReg(clk, reset, FlushE, ~StallE, BPBTAD, BPBTAE);
  // Target is checked for branches and non-return jumps (the RAS predicts returns)
  assign BPBTAWrongE = (BPBTAE != IEUAdrE) & (IClassE[ICLASS_BRANCH] | IClassE[ICLASS_JUMP] & ~IClassE[ICLASS_RETURN]);

  flopenrc #(1) BPBTAWrongMReg(clk, reset, FlushM, ~StallM, BPBTAWrongE, BPBTAWrongM);
  assign BTBWrongM = BPBTAWrongM | IClassWrongM;

  flopenr #(P.XLEN) PCWReg(clk, reset, ~StallW, PCM, PCW);
  flopenr #(P.XLEN) IEUAdrWReg(clk, reset, ~StallW, IEUAdrM, IEUAdrW);

endmodule
