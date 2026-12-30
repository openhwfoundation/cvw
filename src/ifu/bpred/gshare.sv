///////////////////////////////////////////
// gshare.sv
//
// Written:  Rose Thompson rose@rosethompson.net, Shreya Sanghai ssanghai@hmc.edu 16 March 2021
// Modified:
//
// Purpose: Gshare / global-history direction predictor.
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwfoundation/cvw
//
// Copyright (C) 2021-26 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////


module gshare import cvw::*; #(parameter cvw_t P,
                               parameter XLEN,
                               parameter k = 10,
                               parameter integer TYPE = 1) (
  input  logic            clk,
  input  logic            reset,
  input  logic            StallF, StallD, StallE, StallM, StallW,
  input  logic            FlushD, FlushE, FlushM, FlushW,
  output logic [1:0]      BPDirF,
  output logic            BPDirWrongE,
  // update
  input  logic [XLEN-1:0] PCNextF, PCF, PCD, PCE, PCM,
  input  logic            BPBranchF, BranchD, BranchE, BranchM, BranchW, PCSrcE,
  output logic            BPBorrowF   // borrow a cycle to update the single-ported PHT
);

  logic                   MatchD, MatchE, MatchM, MatchW;
  logic                   MatchX;

  logic [1:0]             PHTBPDirF, BPDirD, BPDirE, FwdNewBPDirF;
  logic [1:0]             NewBPDirE, NewBPDirM, NewBPDirW;

  logic [k-1:0]           IndexNextF, IndexF, IndexD, IndexE, IndexM, IndexW;

  logic [k-1:0]           GHRF, GHRD, GHRE, GHRM;
  logic [k-1:0]           GHRNextM, GHRNextF;
  logic                   PCSrcM;
  logic                   WriteGshareM;
  logic                   NewBPDirSameE, NewBPDirSameM;

  if (TYPE == 1) begin // gshare: index is global history XOR PC
    assign IndexNextF = GHRNextF ^ {PCNextF[k+1] ^ PCNextF[1], PCNextF[k:2]};
    assign IndexF = GHRF ^ {PCF[k+1] ^ PCF[1], PCF[k:2]};
    assign IndexD = GHRD ^ {PCD[k+1] ^ PCD[1], PCD[k:2]};
    assign IndexE = GHRE ^ {PCE[k+1] ^ PCE[1], PCE[k:2]};
    assign IndexM = GHRM ^ {PCM[k+1] ^ PCM[1], PCM[k:2]};
  end else if (TYPE == 0) begin // global: index is global history only
    assign IndexNextF = GHRNextF;
    assign IndexF = GHRF;
    assign IndexD = GHRD;
    assign IndexE = GHRE;
    assign IndexM = GHRM;
  end

  flopenrc #(k) IndexWReg(clk, reset, FlushW, ~StallW, IndexM, IndexW);

  assign MatchD = BranchD & ~FlushE & (IndexF == IndexD);
  assign MatchE = BranchE & ~FlushM & (IndexF == IndexE);
  assign MatchM = BranchM & ~FlushW & (IndexF == IndexM);
  assign MatchW = BranchW & ~FlushW & (IndexF == IndexW);
  assign MatchX = MatchD | MatchE | MatchM | MatchW;

  assign FwdNewBPDirF = MatchD ? {2{BPDirD[1]}} :
                        MatchE ? {NewBPDirE} :
                        MatchM ? {NewBPDirM} :
                        NewBPDirW;

  assign BPDirF = MatchX ? FwdNewBPDirF : PHTBPDirF;

  assign WriteGshareM = BranchM & ~NewBPDirSameM;

  // The single-ported PHT is read every Fetch cycle.  Updates wait in bpholdbuf until the port is free.
  // With BP_PHT_BANKS > 1, the low index bits select a bank, so a bank drains its buffer whenever
  // Fetch is stalled or reads another bank.  Sequential fetch alternates banks through PC[2].
  if (P.ONE_PORT_BP_SRAM) begin : onePort
    localparam BANKS           = P.BP_PHT_BANKS;
    localparam BANK_BITS       = $clog2(BANKS);
    localparam BANK_INDEX_BITS = k - BANK_BITS;
    logic [BANKS-1:0] BPBankBorrowF, BPBankSelF;
    logic [1:0]       BPBankReadF[BANKS-1:0];
    logic [1:0]       BPBankReadSelF[BANKS-1:0];

    for (genvar bank = 0; bank < BANKS; bank++) begin : bankgen
      logic                       RAMce, RAMwe, BPBankWrongM, BPReadBankNextF, BPWriteBankM;
      logic [BANK_INDEX_BITS-1:0] RAMAdr, BPReadIndexNextF, BPReadIndexF, BPWriteIndexM;
      logic [1:0]                 RAMDin, RAMDout;

      if (BANKS == 1) begin : sel
        assign BPReadBankNextF  = 1'b1;
        assign BPBankSelF[bank] = 1'b1;
        assign BPWriteBankM     = 1'b1;
      end else begin : sel
        assign BPReadBankNextF  = IndexNextF[BANK_BITS-1:0] == BANK_BITS'(bank);
        assign BPBankSelF[bank] = IndexF[BANK_BITS-1:0] == BANK_BITS'(bank);
        assign BPWriteBankM     = IndexM[BANK_BITS-1:0] == BANK_BITS'(bank);
      end
      assign BPReadIndexNextF = IndexNextF[k-1:BANK_BITS];
      assign BPReadIndexF     = IndexF[k-1:BANK_BITS];
      assign BPWriteIndexM    = IndexM[k-1:BANK_BITS];
      assign BPBankWrongM     = WriteGshareM & BPWriteBankM;

      bpholdbuf #(.DEPTH(2**BANK_INDEX_BITS), .WIDTH(2), .ENTRIES(P.BP_HOLDBUF_ENTRIES)) holdbuf(.clk, .reset,
        .StallF, .StallW, .FlushW, .BPReadBankNextF, .BPReadIndexNextF, .BPReadIndexF, .BPReadDataF(BPBankReadF[bank]),
        .BPBankWrongM, .BPWriteIndexM, .BPWriteDataM(NewBPDirM), .BPBorrowF(BPBankBorrowF[bank]),
        .RAMce, .RAMwe, .RAMAdr, .RAMDin, .RAMDout);

      ram1p1rwbe #(.USE_SRAM(P.USE_SRAM), .DEPTH(2**BANK_INDEX_BITS), .WIDTH(2)) PHT(
        .clk, .ce(RAMce), .addr(RAMAdr), .dout(RAMDout), .din(RAMDin), .we(RAMwe), .bwe(1'b1));

      assign BPBankReadSelF[bank] = BPBankReadF[bank] & {2{BPBankSelF[bank]}};
    end

    or_rows #(BANKS, 2) BankOr(.a(BPBankReadSelF), .y(PHTBPDirF));
    assign BPBorrowF = |BPBankBorrowF;

  end else begin : twoPort
    assign BPBorrowF = 1'b0;
    ram2p1r1wbe #(.USE_SRAM(P.USE_SRAM), .DEPTH(2**k), .WIDTH(2)) PHT(.clk(clk),
      .ce1(~StallF), .ce2(~StallW & ~FlushW),
      .ra1(IndexNextF),
      .rd1(PHTBPDirF),
      .wa2(IndexM),
      .wd2(NewBPDirM),
      .we2(WriteGshareM),
      .bwe2(1'b1));
  end

  flopenrc #(2) PredictionRegD(clk, reset, FlushD, ~StallD, BPDirF, BPDirD);
  flopenrc #(2) PredictionRegE(clk, reset, FlushE, ~StallE, BPDirD, BPDirE);

  satCounter2 BPDirUpdateE(.BrDir(PCSrcE), .OldState(BPDirE), .NewState(NewBPDirE));
  flopenrc #(2) NewPredictionRegM(clk, reset, FlushM, ~StallM, NewBPDirE, NewBPDirM);
  flopenrc #(2) NewPredictionRegW(clk, reset, FlushW, ~StallW, NewBPDirM, NewBPDirW);

  assign NewBPDirSameE = BPDirE == NewBPDirE;
  flopenrc #(1) NewPredSameRegM(clk, reset, FlushM, ~StallM, NewBPDirSameE, NewBPDirSameM);

  assign BPDirWrongE = PCSrcE != BPDirE[1] & BranchE;

  // Speculative global history: shift in the predicted direction of branches in F and D
  // and the resolved direction of branches in E and M
  assign GHRNextF = BPBranchF ? {BPDirF[1], GHRF[k-1:1]} : GHRF;
  assign GHRF = BranchD ? {BPDirD[1], GHRD[k-1:1]} : GHRD;
  assign GHRD = BranchE ? {PCSrcE, GHRE[k-1:1]} : GHRE;
  assign GHRE = BranchM ? {PCSrcM, GHRM[k-1:1]} : GHRM;

  assign GHRNextM = {PCSrcM, GHRM[k-1:1]};

  flopenr #(k) GHRReg(clk, reset, ~StallW & ~FlushW & BranchM, GHRNextM, GHRM);
  flopenrc #(1) PCSrcMReg(clk, reset, FlushM, ~StallM, PCSrcE, PCSrcM);

endmodule
