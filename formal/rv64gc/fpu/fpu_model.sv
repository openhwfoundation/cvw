///////////////////////////////////////////
// fpu_model.sv
//
// Purpose: Takes the place of src/fpu/fpu.sv in the core proof: arbitrary results, exact timing of integer division
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////


// Version 1.  CONTRACT.md says what it promises, and model_equiv.sv proves that the RTL keeps every promise.
// An instruction that is not floating point, or that is decoded while mstatus.FS = 0, is illegal here and has no effect.
// Division takes the operands of the cycle in which it starts.  The core proof shows that they are the specified ones.

module fpu import cvw::*; #(parameter cvw_t P) (
  input  logic                 clk, reset,
  input  logic                 StallE, StallM, StallW, FlushE, FlushM, FlushW,
  output logic                 FPUStallD, FDivBusyE,
  input  logic [1:0]           STATUS_FS,
  input  logic [2:0]           FRM_REGW,
  input  logic [31:0]          InstrD,
  input  logic [2:0]           Funct3E,
  input  logic                 IntDivE, W64E,
  input  logic [P.XLEN-1:0]    ForwardedSrcAE, ForwardedSrcBE,
  input  logic [4:0]           RdE,
  output logic                 FWriteIntE, FCvtIntE,
  input  logic [2:0]           Funct3M,
  input  logic [4:0]           RdM,
  output logic                 FRegWriteM, FpLoadStoreM,
  output logic [P.FLEN-1:0]    FWriteDataM,
  output logic [P.XLEN-1:0]    FIntResM,
  output logic                 IllegalFPUInstrD,
  output logic [4:0]           SetFflagsM,
  input  logic [4:0]           RdW,
  input  logic [P.FLEN-1:0]    ReadDataW,
  output logic [P.XLEN-1:0]    FCvtIntResW,
  output logic                 FCvtIntW,
  output logic [P.XLEN-1:0]    FIntDivResultW
);
  localparam logic [1:0] IDLE = 2'd0, BUSY = 2'd1, DONE = 2'd2;    // fdivsqrtfsm states
  localparam logic [4:0] LAST = 5'(P.FPDUR);

  // floating point: OnE, OnM, OnW say that the instruction was decoded with FS on
  logic       On, OnE, OnM, OnW;
  logic [7:0] AnyCtl;
  logic [4:0] AnyFlags;
  logic [P.FLEN+2*P.XLEN-1:0] AnyData;
  // the opcodes of loads, stores, OP-FP and the fused multiply-adds
  assign On = STATUS_FS != 2'b00 & InstrD[6:0] inside {7'b0000111, 7'b0100111, 7'b1010011, 7'b1000011, 7'b1000111, 7'b1001011, 7'b1001111};
  always_ff @(posedge clk) begin
    if (reset)        OnE <= 1'b0;
    else if (~StallE) OnE <= On & ~FlushE;
    if (reset)        OnM <= 1'b0;
    else if (~StallM) OnM <= OnE & ~FlushM;
    if (reset)        OnW <= 1'b0;
    else if (~StallW) OnW <= OnM & ~FlushW;
  end
  any #(8) anyctl(AnyCtl);
  any #(5) anyflags(AnyFlags);
  any #(P.FLEN+2*P.XLEN) anydata(AnyData);
  assign {FWriteDataM, FIntResM, FCvtIntResW} = AnyData;
  assign IllegalFPUInstrD = AnyCtl[0] | ~On;
  assign FPUStallD        = AnyCtl[1] & OnE;
  assign {FWriteIntE, FCvtIntE}     = {2{OnE}} & AnyCtl[3:2];
  assign {FRegWriteM, FpLoadStoreM} = {2{OnM}} & AnyCtl[5:4];
  assign SetFflagsM                 = {5{OnM}} & AnyFlags;
  assign FCvtIntW                   = OnW & AnyCtl[6];

  // integer and FP divisions use one divider and one state machine.  A division starts only in IDLE with StallM = 0
  logic [1:0]        state;
  logic [4:0]        step;
  logic              Start, AnyEnd, W64, Finished, Given, Picked;    // Finished: no division has started since this one ended
  logic [2:0]        Op;
  logic [P.XLEN-1:0] A, B, Result, AnyResult, FIntDivResultM;
  assign Start     = (IntDivE | OnE & AnyCtl[7]) & state == IDLE & ~StallM;
  assign FDivBusyE = state == BUSY | Start;
  always_ff @(posedge clk)
    if (reset | FlushE & ~StallM)                            state <= IDLE;
    else if (Start) begin                                    state <= AnyEnd ? DONE : BUSY; step <= 5'd1; end
    else if (state == BUSY) begin if (AnyEnd | step == LAST) state <= DONE; step <= step + 5'd1; end
    else if (state == DONE & ~StallM)                        state <= IDLE;
  always_ff @(posedge clk) if (Start) {A, B, Op, W64} <= {ForwardedSrcAE, ForwardedSrcBE, Funct3E, W64E};
  always_ff @(posedge clk)
    if (reset | Start)      Finished <= 1'b0;                        // only the start of a division, integer or FP, takes the result away
    else if (state == DONE) Finished <= 1'b1;
  // The result is one arbitrary value.  It stays until the next division starts, or until Funct3M is no longer that of this division,
  // because Funct3M chooses between quotient and remainder in the RTL.
  assign Given = Finished & Funct3M[1] == Op[1];
  assign FIntDivResultM = Given & Picked ? Result : AnyResult;
  always_ff @(posedge clk)
    if (reset) Picked <= 1'b0;
    else begin Picked <= Given; Result <= FIntDivResultM; end
  always_ff @(posedge clk)
    if (reset)        FIntDivResultW <= '0;
    else if (~StallW) FIntDivResultW <= FlushW ? '0 : FIntDivResultM;
  any #(1)      anyend(AnyEnd);
  any #(P.XLEN) anyresult(AnyResult);
endmodule
