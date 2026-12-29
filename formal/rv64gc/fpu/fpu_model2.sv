///////////////////////////////////////////
// fpu_model2.sv
//
// Purpose: Model of src/fpu/fpu.sv for the core proof with FP instructions: everything but the arithmetic
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// Version 2.  CONTRACT.md says what it promises, and model2_equiv.sv proves that the RTL keeps every promise.
// Decoder, hazard unit, register file and forwarding are those of the RTL.  The results and flags of an instruction are arbitrary values.  They come with
// a tag that says what they are the results of: the instruction word, frm in Decode, and the operands X, Y, Z (FP) and A (integer).
// pipe_equiv.sv proves that the RTL's values are those of a run with this tag alone, so they are a function of the tag.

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

  // ---- the RTL's control, as in fpu.sv ----
  logic                 FDivStartE, IDivStartE, FWriteIntM, XEnD, YEnD, ZEnD, FRegWriteE, FRegWriteW;
  logic [1:0]           ForwardXE, ForwardYE, ForwardZE, FResSelE, FResSelM, FResSelW;
  logic [4:0]           Adr1D, Adr2D, Adr3D, Adr1E, Adr2E, Adr3E;
  logic [P.FLEN-1:0]    FRD1D, FRD2D, FRD3D, FRD1E, FRD2E, FRD3E, XE, PreYE, PreZE, FpResM, FpResW, FResultW;
  fctrl #(P) fctrl(.Funct7D(InstrD[31:25]), .OpD(InstrD[6:0]), .Rs2D(InstrD[24:20]), .Funct3D(InstrD[14:12]), .IntDivE, .InstrD,
    .StallE, .StallM, .StallW, .FlushE, .FlushM, .FlushW, .FRM_REGW, .STATUS_FS, .FDivBusyE, .reset, .clk, .FRegWriteE, .FRegWriteM, .FRegWriteW,
    .ZfaE(), .ZfaM(), .ZfaFRoundNXE(), .FrmE(), .FrmM(), .FmtE(), .FmtM(), .FDivStartE, .IDivStartE, .FWriteIntE, .FCvtIntE, .FWriteIntM,
    .OpCtrlE(), .OpCtrlM(), .FpLoadStoreM, .IllegalFPUInstrD, .XEnD, .YEnD, .ZEnD, .XEnE(), .YEnE(), .ZEnE(), .FResSelE, .FResSelM, .FResSelW,
    .FPUActiveE(), .PostProcSelE(), .PostProcSelM(), .FCvtIntW, .Adr1D, .Adr2D, .Adr3D, .Adr1E, .Adr2E, .Adr3E);
  fregfile #(P.FLEN) fregfile(.clk, .reset, .we4(FRegWriteW), .a1(InstrD[19:15]), .a2(InstrD[24:20]), .a3(InstrD[31:27]), .a4(RdW), .wd4(FResultW),
    .rd1(FRD1D), .rd2(FRD2D), .rd3(FRD3D));
  flopenrc #(P.FLEN) DEReg1(clk, reset, FlushE, ~StallE, FRD1D, FRD1E);
  flopenrc #(P.FLEN) DEReg2(clk, reset, FlushE, ~StallE, FRD2D, FRD2E);
  flopenrc #(P.FLEN) DEReg3(clk, reset, FlushE, ~StallE, FRD3D, FRD3E);
  fhazard fhazard(.Adr1D, .Adr2D, .Adr3D, .Adr1E, .Adr2E, .Adr3E, .FRegWriteE, .FRegWriteM, .FRegWriteW, .RdE, .RdM, .RdW, .FResSelM,
    .XEnD, .YEnD, .ZEnD, .FPUStallD, .ForwardXE, .ForwardYE, .ForwardZE);
  mux3 #(P.FLEN) fxemux(FRD1E, FResultW, FpResM, ForwardXE, XE);                 // 10 is chosen only when FResSelM = 00, and then PreFpResM = FpResM
  mux3 #(P.FLEN) fyemux(FRD2E, FResultW, FpResM, ForwardYE, PreYE);
  mux3 #(P.FLEN) fzemux(FRD3E, FResultW, FpResM, ForwardZE, PreZE);

  // ---- the divider's timing, for integer and FP divisions ----
  logic [1:0] state;
  logic [4:0] step;
  logic       Start, AnyEnd;
  assign Start     = (IDivStartE | FDivStartE) & state == IDLE & ~StallM;
  assign FDivBusyE = state == BUSY | Start;
  always_ff @(posedge clk)
    if (reset | FlushE & ~StallM)                            state <= IDLE;
    else if (Start) begin                                    state <= AnyEnd ? DONE : BUSY; step <= 5'd1; end
    else if (state == BUSY) begin if (AnyEnd | step == LAST) state <= DONE; step <= step + 5'd1; end
    else if (state == DONE & ~StallM)                        state <= IDLE;
  any #(1) anyend(AnyEnd);

  // ---- the tags: On is 1 for a legal FP instruction ----
  typedef struct packed {
    logic              On;
    logic [31:0]       Instr;
    logic [2:0]        Frm;
    logic [P.FLEN-1:0] X, Y, Z;
    logic [P.XLEN-1:0] A;
  } tag_t;
  tag_t        TagE, TagM, TagW;
  logic        OnE, OnM, OnW;                                      // names that version 1 has too
  assign {OnM, OnW} = {TagM.On, TagW.On};
  logic [31:0] InstrE;
  logic [2:0]  FrmE;
  logic [3*P.FLEN+P.XLEN-1:0] StartOps;
  always_ff @(posedge clk)
    if (reset)        {OnE, InstrE, FrmE} <= '0;
    else if (~StallE) {OnE, InstrE, FrmE} <= {~FlushE & ~IllegalFPUInstrD, InstrD, FRM_REGW};
  // a division has the operands of the cycle in which it starts, and they may change afterwards; the others those of their last cycle in Execute
  always_ff @(posedge clk) if (Start) StartOps <= {XE, PreYE, PreZE, ForwardedSrcAE};
  assign TagE = {OnE, InstrE, FrmE, state == IDLE ? {XE, PreYE, PreZE, ForwardedSrcAE} : StartOps};
  always_ff @(posedge clk) begin
    if (reset)        TagM <= '0;
    else if (~StallM) TagM <= {TagE.On & ~FlushM, TagE[$bits(tag_t)-2:0]};
    if (reset)        TagW <= '0;
    else if (~StallW) TagW <= {TagM.On & ~FlushW, TagM[$bits(tag_t)-2:0]};
  end

  // ---- the results for TagM: arbitrary when the instruction enters Memory.  Those that it delivers are then constant ----
  // The others may change in every cycle: the rounder has no result for a reserved rounding mode, and funct3 of fltq looks like one.
  typedef struct packed {
    logic [P.FLEN-1:0] Fp;                                         // for the FP register
    logic [P.XLEN-1:0] Int, Cvt;                                   // for the integer register: comparisons, fclass and fmv; conversions
    logic [4:0]        Flags;
    logic [P.FLEN-1:0] NoStore;                                    // FWriteDataM of an instruction that is not a store
  } res_t;
  res_t              AnyRes, ResM, HeldM;
  logic              Held, Access, FCvtIntM;
  logic [P.XLEN-1:0] FCvtIntResM;
  any #($bits(res_t)) anyres(AnyRes);
  flopenrc #(1) CvtReg(clk, reset, FlushM, ~StallM, FCvtIntE, FCvtIntM);
  assign ResM.Fp      = Held & FRegWriteM & ~Access ? HeldM.Fp    : AnyRes.Fp;
  assign ResM.Int     = Held & FWriteIntM           ? HeldM.Int   : AnyRes.Int;
  assign ResM.Cvt     = Held & FCvtIntM             ? HeldM.Cvt   : AnyRes.Cvt;
  assign ResM.Flags   = Held                        ? HeldM.Flags : AnyRes.Flags;       // used only when TagM.On = 1
  assign ResM.NoStore = AnyRes.NoStore;
  always_ff @(posedge clk) begin
    Held  <= ~reset & StallM;
    HeldM <= ResM;
  end
  assign Access      = TagM.Instr[6:0] == 7'b0000111 | TagM.Instr[6:0] == 7'b0100111;
  assign FpResM      = ResM.Fp;
  assign FIntResM    = ResM.Int;
  assign FCvtIntResM = ResM.Cvt;
  assign SetFflagsM  = TagM.On & ~Access ? ResM.Flags : '0;                              // loads and stores raise none
  assign FWriteDataM = TagM.On & TagM.Instr[6:0] == 7'b0100111 ? TagM.Y : ResM.NoStore;  // the store data is rs2
  flopenrc #(P.FLEN) MWRegFp(clk, reset, FlushW, ~StallW, FpResM, FpResW);
  flopenrc #(P.XLEN) MWRegIntCvtRes(clk, reset, FlushW, ~StallW, FCvtIntResM, FCvtIntResW);
  mux2 #(P.FLEN) FResultMux(FpResW, ReadDataW, FResSelW[1], FResultW);

  // ---- integer division, as in version 1 ----
  logic              W64, Finished, Given, Picked;                 // Finished: no division has started since this one ended
  logic [2:0]        Op;
  logic [P.XLEN-1:0] A, B, Result, AnyResult, FIntDivResultM;
  always_ff @(posedge clk) if (Start) {A, B, Op, W64} <= {ForwardedSrcAE, ForwardedSrcBE, Funct3E, W64E};
  always_ff @(posedge clk)
    if (reset | Start)      Finished <= 1'b0;                      // only the start of a division, integer or FP, takes the result away
    else if (state == DONE) Finished <= 1'b1;
  assign Given = Finished & Funct3M[1] == Op[1];
  assign FIntDivResultM = Given & Picked ? Result : AnyResult;
  always_ff @(posedge clk)
    if (reset) Picked <= 1'b0;
    else begin Picked <= Given; Result <= FIntDivResultM; end
  flopenrc #(P.XLEN) MWRegIntDivRes(clk, reset, FlushW, ~StallW, FIntDivResultM, FIntDivResultW);
  any #(P.XLEN) anyresult(AnyResult);
endmodule
