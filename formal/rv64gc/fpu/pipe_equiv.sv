///////////////////////////////////////////
// pipe_equiv.sv
//
// Purpose: An FP instruction in the pipeline, among any others, does what it does alone: the same results, flags and write enables
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// a is the FPU in the pipeline of fpu_env.sv.  b is the same RTL, and runs one instruction T of a alone, as in the finished proofs:
// reset, then T in Decode, and InstrD = 0 before and after; no integer divide; no stalls or flushes, but for divisions those of the RTL of
// hazard.sv, whose other inputs are 0.
// The other inputs of b are constants, as in rtl.lisp and rtl-div.lisp of the finished proofs, and Funct3E = Funct3M.
// The clock of b is Tick (see tick.v): b makes a step when T makes one in a.  So b's run is the run alone, seen at the times of a.
// T is any instruction that enters Execute, so the theorem holds for each of them.

`include "config.vh"
import cvw::*;
`include "parameter-defs.vh"

// KIND splits the proof, not the theorem: T is of one kind in each run, and every instruction is of one of them
`define ADDMUL 0        // the FMA block: fmadd fmsub fnmsub fnmadd fadd fsub fmul
`define DIVIDE 1
`define ROOT   2
`define CONVERT 3
`define OTHER  4        // all the rest: comparisons, moves, fround, loads, stores, ...

typedef struct packed {
  logic [1:0]        FS;
  logic [2:0]        Frm, Funct3;
  logic [P.XLEN-1:0] SrcA, SrcB;
  logic [P.FLEN-1:0] ReadData;
  logic [4:0]        RdE, RdM, RdW;
} const_t;

module pipe_equiv #(parameter KIND = `KIND) (
  input logic               clk,
  // arbitrary in every cycle
  input logic               reset,
  input logic [31:0]        InstrD,
  input logic [2:0]         FRM_REGW,
  input logic [1:0]         STATUS_FS,
  input logic [3:0]         ENVCFG_CBE,
  input logic               IllegalIEUFPUInstrD, StructuralStallD,
  input logic               BPWrongE, CSRWriteFenceM, RetM, TrapM, BPRedirectD, LSUStallM, IFUStallF, ExternalStall, WaitM,
  input logic [P.XLEN-1:0]  ForwardedSrcAE, ForwardedSrcBE,
  input logic [P.FLEN-1:0]  ReadDataW,
  input logic               Take,                          // T is the instruction that enters Execute now
  input const_t             Any                            // the constant inputs of b, taken in the first cycle
);
  // ---- a: the pipeline ----
  logic              StallE, StallM, StallW, FlushE, FlushM, FlushW, FPUStallD, FDivBusyE, FWriteIntE, FCvtIntE, IntDivE, W64E, IntDivW;
  logic [2:0]        Funct3E, Funct3M;
  logic [4:0]        RdE, RdM, RdW, SetFflagsM;
  logic              FRegWriteM, FpLoadStoreM, IllegalFPUInstrD, FCvtIntW;
  logic [P.FLEN-1:0] FWriteDataM;
  logic [P.XLEN-1:0] FIntResM, FCvtIntResW, FIntDivResultW;
  fpu_env #(P) env(.*);
  fpu #(P) a(.*);

  // ---- b: T alone ----
  typedef enum logic [2:0] {RST, DEC, EXE, MEM, WRB, GONE} phasetype;
  phasetype          Phase = RST;
  logic              Tick, bReset;
  logic              bStallF, bStallD, bStallE, bStallM, bStallW, bFlushD, bFlushE, bFlushM, bFlushW, bFPUStallD, bFDivBusyE, bFWriteIntE, bFCvtIntE;
  logic              hStallE, hStallM, hStallW, hFlushE, hFlushM, hFlushW;
  logic              bFRegWriteM, bFpLoadStoreM, bIllegalFPUInstrD, bFCvtIntW;
  logic [P.FLEN-1:0] bFWriteDataM;
  logic [P.XLEN-1:0] bFIntResM, bFCvtIntResW, bFIntDivResultW;
  logic [4:0]        bSetFflagsM;
  logic              UsesX, UsesY, UsesZ, UsesA, IsDiv;     // what T reads, from its instruction word
  const_t            C;
  always_ff @(posedge clk) if (Phase == RST) C <= Any;
  assign bReset = Phase == RST;
  hazard bhzu(.BPWrongE(1'b0), .CSRWriteFenceM(1'b0), .RetM(1'b0), .TrapM(1'b0), .BPRedirectD(1'b0), .StructuralStallD(1'b0),
    .LSUStallM(1'b0), .IFUStallF(1'b0), .FPUStallD(bFPUStallD), .ExternalStall(1'b0), .DivBusyE(1'b0), .FDivBusyE(bFDivBusyE), .WaitM(1'b0),
    .StallF(bStallF), .StallD(bStallD), .StallE(hStallE), .StallM(hStallM), .StallW(hStallW),
    .FlushD(bFlushD), .FlushE(hFlushE), .FlushM(hFlushM), .FlushW(hFlushW));
  // rtl-div.lisp has the hazard unit, and rtl.lisp has no stall or flush at all
  assign {bStallE, bStallM, bStallW, bFlushE, bFlushM, bFlushW} = KIND == `DIVIDE | KIND == `ROOT ? {hStallE, hStallM, hStallW, hFlushE, hFlushM, hFlushW} : '0;
  fpu #(P) b(.clk(Tick), .reset(bReset), .StallE(bStallE), .StallM(bStallM), .StallW(bStallW), .FlushE(bFlushE), .FlushM(bFlushM), .FlushW(bFlushW),
    .FPUStallD(bFPUStallD), .FDivBusyE(bFDivBusyE), .STATUS_FS(C.FS), .FRM_REGW(C.Frm), .InstrD(Phase == DEC ? InstrD : '0),
    .Funct3E(C.Funct3), .IntDivE(1'b0), .W64E(1'b0), .ForwardedSrcAE(C.SrcA), .ForwardedSrcBE(C.SrcB), .RdE(C.RdE),
    .FWriteIntE(bFWriteIntE), .FCvtIntE(bFCvtIntE), .Funct3M(C.Funct3), .RdM(C.RdM), .FRegWriteM(bFRegWriteM), .FpLoadStoreM(bFpLoadStoreM),
    .FWriteDataM(bFWriteDataM), .FIntResM(bFIntResM), .IllegalFPUInstrD(bIllegalFPUInstrD), .SetFflagsM(bSetFflagsM), .RdW(C.RdW),
    .ReadDataW(C.ReadData), .FCvtIntResW(bFCvtIntResW), .FCvtIntW(bFCvtIntW), .FIntDivResultW(bFIntDivResultW));

  // ---- where T is ----
  function automatic logic [2:0] kindof(input logic [31:0] I);
    if (I[6:4] == 3'b100)                                     return `ADDMUL;
    else if (I[6:0] != 7'b1010011)                            return `OTHER;
    else if (I[31:27] <= 5'b00010)                            return `ADDMUL;
    else if (I[31:27] == 5'b00011)                            return `DIVIDE;
    else if (I[31:27] == 5'b01011)                            return `ROOT;
    else if (I[31:27] == 5'b11010 | I[31:27] == 5'b11000 | (I[31:27] == 5'b01000 & I[24:22] == 0)) return `CONVERT;
    else                                                      return `OTHER;
  endfunction
  logic [31:0] T;
  logic        Enter, ToM, ToW, Use;
  assign Enter = Phase == DEC & Take & ~reset & ~StallE & ~FlushE & ~IllegalFPUInstrD & kindof(InstrD) == KIND;
  assign ToM   = Phase == EXE & ~reset & ~StallM & ~FlushM;
  assign ToW   = Phase == MEM & ~reset & ~StallW & ~FlushW;
  // the cycle whose operands count: the first of a divide or square root, the last in Execute of all others
  assign Use   = Phase == EXE & (IsDiv ? a.IFDivStartE : ToM);
  always_comb
    case (Phase)
      RST:     Tick = 1'b1;
      DEC:     Tick = Enter;
      EXE:     Tick = IsDiv ? FDivBusyE | (a.FDivDoneE & ~StallM) : ToM;
      MEM:     Tick = ToW;
      default: Tick = 1'b0;
    endcase
  always_ff @(posedge clk) begin
    if (Phase == RST) Phase <= DEC;
    else if (Enter) begin
      Phase <= EXE;
      T     <= InstrD;
    end else if (ToM) Phase <= MEM;
    else if (ToW) Phase <= WRB;
    // T is over: reset, flushed, or finished
    else if (Phase != DEC & (reset | (Phase == EXE & ~StallE) | (Phase == MEM & ~StallM) | (Phase == WRB & ~StallW))) Phase <= GONE;
  end

  logic [6:0] op;
  logic [4:0] f5;
  logic       Fma, Load, Store, Cvt;
  assign op    = T[6:0];
  assign f5    = T[31:27];
  assign Load  = op == 7'b0000111;
  assign Store = op == 7'b0100111;
  assign Fma   = op[6:4] == 3'b100;                                              // the four with three operands
  assign IsDiv = op == 7'b1010011 & (f5 == 5'b00011 | f5 == 5'b01011);
  assign UsesA = op == 7'b1010011 & (f5 == 5'b11010 | (f5 == 5'b11110 & T[24:20] == 0));       // fcvt from integer, fmv from integer
  assign UsesX = ~Load & ~Store & ~UsesA & ~(op == 7'b1010011 & f5 == 5'b11110);               // not fli either
  assign UsesY = Fma | Store | (op == 7'b1010011 & (f5 <= 5'b00101 | f5 == 5'b10100));
  assign UsesZ = Fma;
  assign Cvt   = op == 7'b1010011 & ((f5 == 5'b01000 & T[24:22] == 0) | f5 == 5'b11010 | f5 == 5'b11000);

  // the RTL decoder, applied to the instruction word that T had in Decode, gives the control bits that belong to T
  logic [2:0] TFrm;
  always_ff @(posedge clk) if (Enter) TFrm <= FRM_REGW;
  fctrl #(P) t(.clk, .reset, .StallE, .StallM, .StallW, .FlushE, .FlushM, .FlushW, .IntDivE(1'b0), .FRegWriteE(), .InstrD(T), .Funct7D(T[31:25]), .OpD(T[6:0]), .Rs2D(T[24:20]), .Funct3D(T[14:12]), .FRM_REGW(TFrm), .STATUS_FS(2'b11),
    .FDivBusyE(1'b0), .IllegalFPUInstrD(), .FRegWriteM(), .FRegWriteW(), .FrmE(), .FrmM(), .FmtE(), .FmtM(), .FDivStartE(), .IDivStartE(),
    .FWriteIntE(), .FWriteIntM(), .FCvtIntE(), .FCvtIntW(), .XEnD(), .YEnD(), .ZEnD(), .XEnE(), .YEnE(), .ZEnE(), .OpCtrlE(), .OpCtrlM(),
    .FResSelE(), .FResSelM(), .FResSelW(), .ZfaE(), .ZfaM(), .ZfaFRoundNXE(), .PostProcSelE(), .PostProcSelM(), .FPUActiveE(), .Adr1D(), .Adr2D(), .Adr3D(),
    .Adr1E(), .Adr2E(), .Adr3E(), .FpLoadStoreM());
  logic [2:0]  OpMask;                                   // the bits of OpCtrl that the decoder does not leave undefined
  logic [14:0] Ctl;
  assign OpMask = Load | Store ? 3'b100 : IsDiv ? 3'b001 : 3'b111;
  assign Ctl    = {t.FRegWriteD, t.FWriteIntD, t.FCvtIntD, t.FResSelD, t.PostProcSelD, t.FrmD, t.FmtD, t.OpCtrlD & OpMask};

  // b's operands are the values that its register file gave it.  They are arbitrary, so they can be those that T has in a.
  // An operand that T does not read is not chosen: it differs between a and b, and the theorem shows that it does not matter.
  always_comb if (Use) begin
    if (UsesX) choose_x: assume (b.XE == a.XE);
    if (UsesY) choose_y: assume (b.PreYE == a.PreYE);
    if (UsesZ) choose_z: assume (b.PreZE == a.PreZE);
    if (UsesA) choose_a: assume (C.SrcA == ForwardedSrcAE);
  end
  // so are the constants, and T reads each of them in one cycle only: FS and frm in Decode
  always_comb if (Enter) choose_d: assume ({C.FS, C.Frm} == {STATUS_FS, FRM_REGW});
`ifdef FMA_ANY
  // fma.sv has no state.  With fma_any.sv in its place in a and b, all that is left of it is that equal inputs give equal results.
  always_comb if (a.fma.In == b.fma.In) same_function: assume (a.fma.Out == b.fma.Out);
`endif
  always_comb if (Phase == RST) start_in_reset: assume (reset);

  // ---- theorems ----
  always_comb begin
    // the finished proofs without a hazard unit need this: nothing in b asks for a stall by dividing
    if (Phase != RST & KIND != `DIVIDE & KIND != `ROOT) thm_alone: assert (~bFDivBusyE);
    if (Enter) thm_d: assert (~bIllegalFPUInstrD);
    if (Phase == EXE) begin
      thm_e:     assert ({FWriteIntE, FCvtIntE} == {bFWriteIntE, bFCvtIntE});
      thm_busy:  assert (FDivBusyE == (IsDiv & (a.IFDivStartE | a.fdivsqrt.fdivsqrtfsm.state == 1)));
      thm_early: assert (~(ToM & StallE));                                       // T never enters Memory and stays in Execute
      thm_done:  assert (~(ToM & IsDiv) | a.FDivDoneE);                          // nor before its division has finished
    end
    if (Phase == MEM) begin
      thm_we:    assert ({FRegWriteM, FpLoadStoreM, a.FWriteIntM} == {bFRegWriteM, bFpLoadStoreM, b.FWriteIntM});
      thm_flags: assert (SetFflagsM == bSetFflagsM);
      if (FRegWriteM & ~Load) thm_f: assert (a.FpResM == b.FpResM);
      if (a.FWriteIntM & ~a.fctrl.FCvtIntM) thm_i: assert (FIntResM == bFIntResM);
      if (a.fctrl.FCvtIntM) thm_c: assert (a.FCvtIntResM == b.FCvtIntResM);
      if (Store) thm_s: assert (FWriteDataM == bFWriteDataM);
    end
    if (Phase == WRB) begin
      thm_weW:   assert ({a.FRegWriteW, FCvtIntW} == {b.FRegWriteW, bFCvtIntW});
      if (a.FRegWriteW) thm_fW: assert (a.FResultW == (Load ? ReadDataW : b.FResultW));
      if (FCvtIntW) thm_cW: assert (FCvtIntResW == bFCvtIntResW);
    end
  end

  // ---- invariants ----
  `define AF a.fdivsqrt
  `define BF b.fdivsqrt
  logic [1:0] sa, sb;
  assign sa = `AF.fdivsqrtfsm.state;
  assign sb = `BF.fdivsqrtfsm.state;
  logic EqX, EqNaN, EqClass, EqDiv, EqIter, IsSqrt;
  assign IsSqrt  = IsDiv & T[30];                        // reads X only: its Y is different in a and b, and so are Y's class and the divisor register
  assign EqX     = {a.XsM, a.XZeroM, a.XInfM, a.XNaNM, a.XSNaNM} == {b.XsM, b.XZeroM, b.XInfM, b.XNaNM, b.XSNaNM};
  // the flags look at the class of all three operands; unpack.sv makes it 0 for an operand that the instruction does not have
  assign EqNaN   = {a.XInfM, a.XNaNM, a.XSNaNM, a.YInfM, a.YNaNM, a.YSNaNM, a.ZInfM, a.ZNaNM, a.ZSNaNM} ==
                   {b.XInfM, b.XNaNM, b.XSNaNM, b.YInfM, b.YNaNM, b.YSNaNM, b.ZInfM, b.ZNaNM, b.ZSNaNM};
  assign EqClass = EqX & (IsSqrt | {a.YsM, a.YZeroM} == {b.YsM, b.YZeroM}) & EqNaN;
  assign EqDiv   = (IsSqrt | `AF.D == `BF.D) & {a.UeM, `AF.SpecialCaseM} == {b.UeM, `BF.SpecialCaseM};
  assign EqIter  = {`AF.WS, `AF.WC, `AF.FirstU, `AF.FirstUM, `AF.FirstC} == {`BF.WS, `BF.WC, `BF.FirstU, `BF.FirstUM, `BF.FirstC};

  always_comb begin
    inv_phase: assert (Phase <= GONE);
    if (Phase != RST) inv_state: assert (sa != 3 & sb != 3);
    if (Phase == DEC) begin
      inv_clean: assert ({b.FRegWriteE, b.FWriteIntE, bFCvtIntE, b.FDivStartE, b.FRegWriteM, b.FWriteIntM, b.FRegWriteW, sb} == '0);
    end
    if (Phase == WRB) inv_selW: assert ({a.FRegWriteW, a.FResSelW, FCvtIntW} == {t.FRegWriteD, t.FResSelD, t.FCvtIntD} & a.FResSelW == b.FResSelW & (~a.FRegWriteW | Load | a.FpResW == b.FpResW));
    if (Phase inside {EXE, MEM, WRB}) begin
      inv_kind:  assert (kindof(T) == KIND);
      inv_legal: assert (~t.IllegalFPUInstrD);
      inv_bE:    assert (Phase != MEM | ~(b.FRegWriteE | b.FDivStartE));
    end
    if (Phase == EXE) begin
      inv_ctlE:  assert ({a.FRegWriteE, a.FWriteIntE, a.fctrl.FCvtIntE, a.FResSelE, a.PostProcSelE, a.FrmE, a.FmtE, a.OpCtrlE & OpMask} == Ctl &
                         {b.FRegWriteE, b.FWriteIntE, b.fctrl.FCvtIntE, b.FResSelE, b.PostProcSelE, b.FrmE, b.FmtE, b.OpCtrlE & OpMask} == Ctl);
      inv_zfaE:  assert ({a.ZfaE, a.ZfaFRoundNXE} == {t.ZfaD, t.ZfaFRoundNXD} & {b.ZfaE, b.ZfaFRoundNXE} == {t.ZfaD, t.ZfaFRoundNXD} & a.FPUActiveE & b.FPUActiveE);
      inv_enE:   assert ({a.XEnE, a.YEnE, a.ZEnE} == {t.XEnD, t.YEnD, t.ZUnpackEnD} & {b.XEnE, b.YEnE, b.ZEnE} == {t.XEnD, t.YEnD, t.ZUnpackEnD});
      inv_fliE:  assert ({a.Zfa.Rs1E, a.Zfa.Fmt2E} == {b.Zfa.Rs1E, b.Zfa.Fmt2E});
      inv_int:   assert (~IntDivE);
      inv_alone: assert (~b.FRegWriteM & ~b.FRegWriteW);
      if (IsDiv) begin
        inv_div:   assert (sa == sb);
        inv_start: assert (sa != 0 | (a.FDivStartE & b.FDivStartE));
        if (sa != 0) begin
          inv_regs:  assert (EqDiv & EqIter);
          inv_class: assert (EqClass);
          inv_step:  assert (`AF.fdivsqrtfsm.step == `BF.fdivsqrtfsm.step);
        end
      end else inv_idle: assert (sa == 0 & sb == 0 & ~a.FDivStartE & ~b.FDivStartE);
    end
    if (Phase == MEM) begin
      inv_ctlM:  assert ({a.FRegWriteM, a.FWriteIntM, a.fctrl.FCvtIntM, a.FResSelM, a.PostProcSelM, a.FrmM, a.FmtM, a.OpCtrlM & OpMask} == Ctl &
                         {b.FRegWriteM, b.FWriteIntM, b.fctrl.FCvtIntM, b.FResSelM, b.PostProcSelM, b.FrmM, b.FmtM, b.OpCtrlM & OpMask} == Ctl);
      inv_zfaM:  assert (a.ZfaM == t.ZfaD & b.ZfaM == t.ZfaD);
      inv_flg:   assert (a.FResSelM == 2'b01 | {a.PreNVM, a.PreNXM} == {b.PreNVM, b.PreNXM});
      if (a.FResSelM == 2'b01) begin
        if (a.PostProcSelM == 2'b10) begin
          inv_fma:  assert ({a.SmM, a.FmaAStickyM, a.InvAM, a.SCntM, a.AsM, a.PsM, a.SsM, a.SeM} == {b.SmM, b.FmaAStickyM, b.InvAM, b.SCntM, b.AsM, b.PsM, b.SsM, b.SeM});
          inv_fmac: assert (EqClass);
        end
        if (a.PostProcSelM == 2'b01) begin
          inv_divM:  assert (EqDiv & EqIter & `AF.fdivsqrtpostproc.WZeroM == `BF.fdivsqrtpostproc.WZeroM & sa == 0 & sb == 0);
          inv_divcl: assert (EqClass);
        end
        if (Cvt) begin
          inv_cvtr:  assert ({a.CeM, a.CvtShiftAmtM, a.CvtResSubnormUfM, a.CsM, a.CvtLzcInM, UsesA & a.IntZeroM} == {b.CeM, b.CvtShiftAmtM, b.CvtResSubnormUfM, b.CsM, b.CvtLzcInM, UsesA & b.IntZeroM});
          inv_cvtx:  assert (EqNaN & (EqX | ~UsesX));
        end
      end
    end
  end

  // ---- covers ----
  logic [2:0] Busy;             // cycles that T's division has been busy
  logic Busy1, Late, WasBusy;   // the next divide waits behind T in Memory; T, a finished divide, waited in Execute; T was dividing
  always_ff @(posedge clk) begin
    if (Phase == DEC) Busy <= '0;
    else if (Phase == EXE & IsDiv & sa == 1) Busy <= Busy + 3'd1;
    WasBusy <= Phase == EXE & IsDiv & sa == 1;
    if (Phase == MEM & sa == 0 & a.FDivStartE & StallM) Busy1 <= 1'b1;
    if (Phase == DEC) Busy1 <= 1'b0;
    if (Phase == EXE & IsDiv & sa == 2 & StallM) Late <= 1'b1;
    if (Phase == DEC) Late <= 1'b0;
  end
  if (KIND == `ADDMUL) always_comb begin
    cov_fma:   cover (Phase == WRB & Fma & a.FResultW[7:0] == 8'h5a);
    cov_nx:    cover (Phase == MEM & SetFflagsM == 5'b00001 & StallM);
  end
  if (KIND == `DIVIDE | KIND == `ROOT) always_comb begin
    cov_div:   cover (Phase == WRB & Late & Busy1);
    cov_nx:    cover (Phase == MEM & SetFflagsM == 5'b00001);
    cov_long:  cover (Phase == WRB & Busy == 3'd7 & T[26:25] == 2'b01);
    cov_kill:  cover (Phase == GONE & WasBusy);
  end
  if (KIND == `CONVERT) always_comb begin
    cov_cvt:   cover (Phase == WRB & FCvtIntW & FCvtIntResW == 64'd42);
    cov_int:   cover (Phase == WRB & UsesA & a.FResultW[62:52] == 11'h405);
  end
  if (KIND == `OTHER) always_comb begin
    cov_load:  cover (Phase == WRB & Load);
    cov_store: cover (Phase == MEM & Store & StallM);
    cov_cmp:   cover (Phase == MEM & SetFflagsM == 5'b10000 & a.FWriteIntM);
    cov_round: cover (Phase == MEM & SetFflagsM == 5'b00001);
  end
endmodule
