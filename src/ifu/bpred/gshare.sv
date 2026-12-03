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
  input  logic            BPBranchF, BranchE, BranchM, BranchW, PCSrcE,
  input  logic            BPWrongE,                  // Execute redirects fetch: repair the speculative history
  input  logic            LateBrM, LateBrTakenM,     // Branch in Memory resolved there; PCSrcE was only assumed
  input  logic            LateBrWrongM               // ... and fetch went the other way: Memory redirects fetch
);

  logic                   MatchD, MatchE, MatchM, MatchW;
  logic                   MatchX;

  logic [1:0]             PHTBPDirF, BPDirD, BPDirE, FwdNewBPDirF;
  logic [1:0]             NewBPDirE, NewBPDirM, NewBPDirW;
  logic [1:0]             BPDirM, NewBPDirLateM, NewBPDirFixM;

  logic [k-1:0]           IndexNextF, IndexF, IndexD, IndexE, IndexM, IndexW;

  logic [k-1:0]           GHRF, GHRD, GHRE, GHRM;
  logic [k-1:0]           GHRNextF, GHRRepairE, GHRRepairM;
  logic                   BPBranchD;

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

  // MatchD is qualified by the fetch-time class prediction (BPBranchD, a register) rather than the
  // decoded BranchD, so no Decode-stage decode/issue logic reaches the prediction.  Forwarding is a hint.
  flopenrc #(1) BPBranchDReg(clk, reset, FlushD, ~StallD, BPBranchF, BPBranchD);
  assign MatchD = BPBranchD & ~FlushE & (IndexF == IndexD);
  assign MatchE = BranchE & ~FlushM & (IndexF == IndexE);
  assign MatchM = BranchM & ~FlushW & (IndexF == IndexM);   // forwards NewBPDirM, below corrected for a late branch
  assign MatchW = BranchW & ~FlushW & (IndexF == IndexW);
  assign MatchX = MatchD | MatchE | MatchM | MatchW;

  assign FwdNewBPDirF = MatchD ? {2{BPDirD[1]}} :
                        MatchE ? {NewBPDirE} :
                        MatchM ? {NewBPDirFixM} :
                        NewBPDirW;

  assign BPDirF = MatchX ? FwdNewBPDirF : PHTBPDirF;

  ram2p1r1wbe #(.USE_SRAM(P.USE_SRAM), .DEPTH(2**k), .WIDTH(2)) PHT(.clk(clk),
    .ce1(~StallF), .ce2(~StallW & ~FlushW),
    .ra1(IndexNextF),
    .rd1(PHTBPDirF),
    .wa2(IndexM),
    .wd2(NewBPDirFixM),
    .we2(BranchM),
    .bwe2(1'b1));

  flopenrc #(2) PredictionRegD(clk, reset, FlushD, ~StallD, BPDirF, BPDirD);
  flopenrc #(2) PredictionRegE(clk, reset, FlushE, ~StallE, BPDirD, BPDirE);

  satCounter2 BPDirUpdateE(.BrDir(PCSrcE), .OldState(BPDirE), .NewState(NewBPDirE));
  flopenrc #(2) NewPredictionRegM(clk, reset, FlushM, ~StallM, NewBPDirE, NewBPDirM);
  flopenrc #(2) NewPredictionRegW(clk, reset, FlushW, ~StallW, NewBPDirFixM, NewBPDirW);

  // A late branch (ieu.sv) is resolved in Memory, and Execute trained the counter and the history with
  // the direction fetch assumed.  Both writes happen from Memory, so the real direction replaces it here:
  // the counter is recomputed from the prediction it started with.  (The history is repaired below.)
  flopenrc #(2) PredictionRegM(clk, reset, FlushM, ~StallM, BPDirE, BPDirM);
  satCounter2 BPDirUpdateLateM(.BrDir(LateBrTakenM), .OldState(BPDirM), .NewState(NewBPDirLateM));
  assign NewBPDirFixM = LateBrM ? NewBPDirLateM : NewBPDirM;

  assign BPDirWrongE = PCSrcE != BPDirE[1] & BranchE;

  // Speculative global history (registered).
  // GHRF is a register holding the history the bundle in Fetch is predicted with.  It is updated at fetch
  // time: a bundle the BTB predicts to be a branch (BPBranchF) shifts in its predicted direction BPDirF.
  // Nothing from Decode or Execute (BranchD, BranchE, PCSrcE) feeds IndexF, so the Fetch-stage
  // prediction no longer waits on branch decode or resolution.  The cost is accuracy: branches the BTB
  // does not yet know are left out of the history, and the history is only repaired when fetch is
  // redirected by a misprediction:
  //   BPWrongE      history before the Execute bundle, plus its resolved direction if it is a branch
  //   LateBrWrongM  history before the Memory bundle, plus the late branch's real direction
  // Other flushes (traps, fences, replays) keep whatever was shifted in; the history is only a hint.
  // Each bundle carries the history it was predicted with (GHRD/E/M), so IndexM, the PHT write address,
  // is exactly the index that was read for that branch, and IndexD/E/M/W forward consistently.
  assign GHRRepairE = BranchE ? {PCSrcE, GHRE[k-1:1]} : GHRE;
  assign GHRRepairM = {LateBrTakenM, GHRM[k-1:1]};
  assign GHRNextF = LateBrWrongM ? GHRRepairM :
                    BPWrongE     ? GHRRepairE :
                    BPBranchF    ? {BPDirF[1], GHRF[k-1:1]} : GHRF;

  // Same enable as the PC register (ifu.sv pcreg), so GHRF stays paired with PCF and with the PHT read.
  flopenr #(k) GHRFReg(clk, reset, ~StallF | reset, GHRNextF, GHRF);
  flopenr #(k) GHRDReg(clk, reset, ~StallD, GHRF, GHRD);
  flopenr #(k) GHREReg(clk, reset, ~StallE, GHRD, GHRE);
  flopenr #(k) GHRMReg(clk, reset, ~StallM, GHRE, GHRM);

endmodule
