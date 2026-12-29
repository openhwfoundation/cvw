///////////////////////////////////////////
// rv64gc_refine.sv
//
// Purpose: Refinement of the rv64gc core to rv64gc_spec: environment, theorem and inductive invariant
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////


`include "config.vh"
import cvw::*;
import rv64gc_pkg::*;
import rv64gc_fp_pkg::*;
import fp_class::*;
`include "parameter-defs.vh"

module rv64gc_refine (
  input logic        clk, reset,
  input logic        HREADY, HRESP, ExternalStall,         // unconstrained every cycle
  input logic        MTimerInt, MExtInt, SExtInt, MSwInt,
  input logic [63:0] MTIME_CLINT,
  input logic [63:0] HRDATA,                               // memory and peripherals may return anything
  input logic [55:3] AnyA                                  // picks the tracked doubleword
);

  localparam logic [3:0] ACCESS = 4'd0, FETCH = 4'd1, WRITEBACK = 4'd2, WRITE_LINE = 4'd3, SETUP = 4'd4, FLUSH = 4'd5, FLUSH_WRITEBACK = 4'd6;   // cachefsm states
  localparam logic [2:0] ADR = 3'd0, DATA = 3'd1, MEM3 = 3'd4, CFETCH = 3'd5, CWRITE = 3'd6;               // buscachefsm states
  localparam logic [3:0] LEAF = 4'd10, WALKIDLE = 4'd11, UPDATE_PTE = 4'd12, WALKFAULT = 4'd13;         // hptw states
  localparam logic [31:0] NOP = 32'h00000013;
  localparam logic [1:0]  M = 2'b11, SUP = 2'b01, U = 2'b00;

  ///////////////////////////////////////////
  // Core
  ///////////////////////////////////////////
  logic        HCLK, HRESETn, HWRITE, HMASTLOCK;
  logic [55:0] HADDR;
  logic [63:0] HWDATA;
  logic [7:0]  HWSTRB;
  logic [3:0]  HPROT;
  logic [2:0]  HSIZE, HBURST;
  logic [1:0]  HTRANS;

  wallypipelinedcore #(P) dut(.*);

  // The run starts in reset, and every reset lasts at least three cycles (CONTRACT.md, R1).
  logic Started = 1'b0;
  logic ResetQ = 1'b0, ResetQQ = 1'b0, ResetQQQ = 1'b0;
  always_ff @(posedge clk) {Started, ResetQ, ResetQQ, ResetQQQ} <= {1'b1, reset, ResetQ, ResetQQ};
  always_comb if (~Started | (ResetQ & ~(ResetQQ & ResetQQQ))) asm_reset: assume (reset);

  // one arbitrary doubleword of memory
  logic [55:3] A;
  always_ff @(posedge clk) if (~Started) A <= AnyA;

  ///////////////////////////////////////////
  // Taps
  ///////////////////////////////////////////
  logic         ValidD, ValidE, ValidM, Commit;
  logic [31:0]  InstrE, InstrM, RawD, RawE, RawM;
  logic [63:0]  PCF, PCD, PCE, PCM;
  logic         SpillF, BPWrongE, BPWrongM, RegWriteM, RegWriteE;
  logic [3:0]   IState, DState;            // cachefsm
  logic [2:0]   IBus, LBus;                // buscachefsm
  logic [1:0]   DivState;
  logic         AlSpill, Done;             // the second half of a split access is in progress; the access is done and waits for retirement
  logic [127:0] Live;                      // what the data cache returns now
  logic [63:0]  DVal, DMem;

  assign {ValidD, ValidE, ValidM} = {dut.InstrValidD, dut.InstrValidE, dut.InstrValidM};
  assign Commit    = ValidM & ~dut.StallW & ~reset;
  assign PCF       = dut.ifu.PCF;
  assign PCD       = dut.ifu.PCD;
  assign PCE       = dut.PCE;
  assign PCM       = dut.PCM;
  assign RawD      = dut.ifu.InstrRawD;
  assign InstrE    = dut.ifu.InstrE;
  assign InstrM    = dut.InstrM;
  assign SpillF    = dut.ifu.Spill.SelSpillF;
  assign BPWrongE  = dut.BPWrongE;
  assign BPWrongM  = dut.BPWrongM;
  assign RegWriteE = dut.ieu.c.RegWriteE & dut.RdE != 0;
  assign RegWriteM = dut.ieu.c.RegWriteM & dut.RdM != 0;
  assign IState    = dut.ifu.bus.icache.icache.State;
  assign DState    = dut.lsu.bus.dcache.dcache.State;
  assign IBus      = dut.ifu.bus.icache.ahbcacheinterface.AHBBuscachefsm.CurrState;
  assign LBus      = dut.lsu.bus.dcache.ahbcacheinterface.AHBBuscachefsm.CurrState;
  assign DivState  = dut.fpu.fpu.state;
  assign AlSpill   = dut.lsu.zicclsm_align.align.SelSpillM;
  assign Done      = dut.lsu.MemAccessDoneM;
  assign Live      = dut.lsu.DCacheReadDataWordM;
  assign DVal      = dut.lsu.bus.dcache.dcache.Val;
  assign DMem      = dut.lsu.bus.dcache.dcache.Mem;

  ///////////////////////////////////////////
  // Translations: what the TLBs or the page-table walker said about each address that the pipeline used
  ///////////////////////////////////////////
  `define TLBD dut.lsu.dmmu.dmmu.tlb.tlb
  `define TLBI dut.ifu.immu.immu.tlb.tlb
  `define WLK  dut.lsu.hptw.hptw
  csrs_t       SpecCSR, NextCSRM, DutCSR;
  logic [1:0]  DataPriv;                                           // privilege of loads and stores
  logic        Walking, MissM, KeptM, WalkRead, WalkWrite, WalkBad, WalkAtA, WalkWroteA, FetchOn, DataOn;
  logic [3:0]  Walker;
  trans_t      NowF, HalfF, T1D, T2D, T1E, T2E, T1M, T2M;          // fetch: the first half of an instruction that crosses a line, and the second
  trans_t      NowM, KeepM, HalfM, D1M, D2M;                       // data: likewise
  assign Walker    = dut.lsu.hptw.hptw.WalkerState;
  assign Walking   = dut.SelHPTW;
  assign MissM     = dut.lsu.DTLBMissOrUpdateDAM;
  assign FetchOn   = DutCSR.Satp[63:60] != 4'd0 & DutCSR.Priv != M;
  assign DataOn    = DutCSR.Satp[63:60] != 4'd0 & DataPriv != M;
  assign NowF      = {dut.ifu.InstrPageFaultRawF | dut.ifu.HPTWInstrPageFaultHeldF, dut.ifu.HPTWInstrAccessFaultHeldF, dut.ifu.PCPF};
  assign NowM      = {dut.LoadPageFaultM | dut.StoreAmoPageFaultM, Walking & (dut.LoadAccessFaultM | dut.StoreAmoAccessFaultM), Walking ? KeepM.Adr : dut.lsu.PAdrM};
  assign D1M       = AlSpill ? HalfM : NowM;
  assign D2M       = {NowM.PageFault, NowM.WalkFault, NowM.Adr[55:6], 6'b0};
  always_ff @(posedge clk) begin
    if (~SpillF)      HalfF      <= NowF;
    if (~dut.StallD)  {T1D, T2D} <= {SpillF ? HalfF : NowF, NowF};
    if (~dut.StallE)  {T1E, T2E} <= {T1D, T2D};
    if (~dut.StallM)  {T1M, T2M} <= {T1E, T2E};
    if (~Walking)     {KeepM, KeptM} <= {NowM, ~MissM};            // the walker uses the data TLB's address input
    if (~AlSpill)     HalfM      <= NowM;
  end
  // the walker's own accesses.  It writes an entry back to set its A or D bit
  assign WalkRead   = Walking & dut.lsu.PreLSURWM[1];
  assign WalkWrite  = Walking & dut.lsu.PreLSURWM[0];
  assign WalkBad    = dut.lsu.LSULoadAccessFaultM | dut.lsu.LSUStoreAmoAccessFaultM;
  assign WalkAtA    = dut.lsu.CacheableM & dut.lsu.PAdrM[55:3] == A;
  assign WalkWroteA = WalkWrite & ~WalkBad & WalkAtA & ~dut.lsu.DCacheBusStallM;

  // carry the instruction as fetched along the pipeline
  always_ff @(posedge clk) if (~dut.StallE) RawE <= RawD;
  always_ff @(posedge clk) if (~dut.StallM) RawM <= RawE;

  ///////////////////////////////////////////
  // Specification machine: steps once per instruction leaving M
  ///////////////////////////////////////////
  logic [63:0]       SpecPC, SpecMem, SpecMemNext;
  logic [31:1][63:0] SpecRF;
  logic              SpecStale;    // a store has changed doubleword A since reset or the last FENCE.I, so a fetch may return its old or its new value
  logic              Undefined, UndefinedQ;                 // the run stops: nothing is claimed any more
  logic [63:0]       BusWord;      // last data word that an uncached load got
  logic [63:0]       SeenLo, SeenHi;                        // data of an access that is done
  logic [1:0]        Transfers;    // uncached data transfers started since the last commit (saturating)
  logic [15:0][53:0] PmpNow;       // pmpaddr as read
  logic [63:0]       SpecCycle;
  logic [31:0][63:0] CountersM;
  logic              InterruptQ, Withdrawn, HasWaited, WasReset;
  logic [31:3]       HpmOK;        // each hpm counter changed as it may

  logic [63:0]  Rs1E, Rs2E;        // operands of the instruction in E, defined below
  logic         LrM, ScM, RmwM, ScFailM, SpecResv;          // atomics; the program holds a reservation
  logic [55:3]  SpecResvAdr, ResvAdrNextM;
  logic         ResvNextM;
  logic         ZeroM, InvalM, DiscardM, CmoOKM, CmoOKE;    // cache-block operations
  logic         CompM, FaultM, IllegalM, FenceM, FenceIM, SysM, CsrM, CmoM, FpM, TakenM, RdWriteM, UsesRs1M, UsesRs2M, UnitWM;
  logic         LoadM, StoreM, DataFaultM, FirstOKM, SecondOKM, EarlyM, CachedM;
  logic         TrapM, TrapSureM, Known1M, Known2M, RetM, IntEnabledM, IntPendingM, WfiM, WfiLimitM, CsrWriteM, FetchPageM, DataPageM;
  logic [55:0]  FetchPA1M, FetchPA2M, MemPA1M, MemPA2M;
  logic         FenceWalked;       // a walk for a fetch has ended while FENCE.I is in M
  logic         ClintM;            // the data cache's address is in the CLINT (promise 9 of the cache contract)
  assign ClintM = dut.lsu.PAdrM[55:16] == 40'h0000000200;
  logic         WalkPend;          // the walker changed A after the instruction in M had used it
  logic [63:0]  WalkVal;
  logic         LostFault, WalkMoves, WfiLimit, TypeLost, ModeMix, TrapWaitsQ, WalkFaultQ;
  logic [1:0]   MixNow;            // of the data TLB and the instruction TLB
  logic [63:0]  DataFaultAdrM, ExecNextPCM, ExecValM, CsrValM, CsrNewM, RawTvalM;
  logic [31:0]  SInstrM;
  logic [63:0]  FaultAdrM, NextPCM, RdValM, MemAdrM, Rs1M, Rs2M, LoadLoM, LoadHiM, ObsLo, ObsHi, UnitValM;
  logic [4:0]   RdM;
  unit_t        UnitM;
  logic [3:0]   UnitOpM;
  logic [1:0]   MemSizeM;
  logic [15:0]  StoreMaskM;
  logic [127:0] StoreDataM;
  logic         SpillLost;         // a trap comes in a split access while ExternalStall is high: align.sv starts the access again (RTL bug, see README.md)
  logic         PartialM;          // a trap leaves the first part of the store in memory
  logic         AtLoM, AtHiM, SplitM, StoreAM;              // A is the first or the second doubleword; two accesses are needed; the store changes A

  // The specification reads PC and registers from its own state.  To let the solver share logic, the instance gets the pipeline's
  // copies instead, and thm_ops proves in every cycle that these are the same values.  thm_csrs does it for the CSRs.
  // FP: state of the specification, and the operands and results of the instruction in M.  The tag of ../fpu/fpu_model2.sv says what
  // the FPU was given.  Its results are F(tag) by ../fpu/pipe.sh, so with thm_fpop they are F of the operands of the specification.
  `define FPU dut.fpu.fpu
  logic [31:0][63:0] SpecFRF;
  fpdec_t       FpDM, FpDE;
  logic [63:0]  FpLoadValM, FpIntValM, FpValM, SpecF1M, SpecF2M, SpecF3M;
  logic [4:0]   FpFlagsM;
  assign FpIntValM = to_int(SInstrM) ? `FPU.ResM.Cvt : `FPU.ResM.Int;
  assign FpFlagsM  = FpM & ~FpDM.Load & ~FpDM.Store ? `FPU.ResM.Flags : 5'd0;
  assign FpValM    = FpDM.Load ? FpLoadValM : `FPU.ResM.Fp;
  assign {SpecF1M, SpecF2M, SpecF3M} = {SpecFRF[SInstrM[19:15]], SpecFRF[SInstrM[24:20]], SpecFRF[SInstrM[31:27]]};

  logic [63:0]  SpecRs1M, SpecRs2M;
  assign SpecRs1M = SInstrM[19:15] == 0 ? '0 : SpecRF[SInstrM[19:15]];
  assign SpecRs2M = SInstrM[24:20] == 0 ? '0 : SpecRF[SInstrM[24:20]];
  always_ff @(posedge clk) if (~dut.StallM) {Rs1M, Rs2M} <= {Rs1E, Rs2E};
  rv64gc_spec #(P) specM(.FpOn(DutCSR.FS != 2'b00), .Frm(DutCSR.Frm), .FpStoreVal(`FPU.TagM.Y), .FpIntVal(FpIntValM), .FpD(FpDM), .FpLoadVal(FpLoadValM), .Raw(RawM), .PC(PCM), .Rs1Val(Rs1M), .Rs2Val(Rs2M), .LoadLo(LoadLoM), .LoadHi(LoadHiM), .UnitVal(UnitValM),
    .SatpMode(DutCSR.Satp[63:60]), .FetchT1(T1M), .FetchT2(T2M), .DataT1(D1M), .DataT2(D2M), .FetchPage(FetchPageM), .DataPage(DataPageM),
    .FetchPA1(FetchPA1M), .FetchPA2(FetchPA2M), .MemPA1(MemPA1M), .MemPA2(MemPA2M),
    .Priv(DutCSR.Priv), .DataPriv, .PmpCfg(DutCSR.PmpCfg), .PmpAddr(PmpNow), .FirstOK(FirstOKM), .SecondOK(SecondOKM), .DataFaultAdr(DataFaultAdrM),
    .Instr(SInstrM), .Compressed(CompM), .FetchFault(FaultM), .FetchFaultAdr(FaultAdrM), .Illegal(IllegalM), .Fence(FenceM), .FenceI(FenceIM),
    .Sys(SysM), .Csr(CsrM), .Resv(SpecResv), .ResvAdr(SpecResvAdr), .Lr(LrM), .Sc(ScM), .Rmw(RmwM), .ScFail(ScFailM), .Cmo(CmoM), .Zero(ZeroM), .Inval(InvalM), .Fp(FpM), .NextPC(ExecNextPCM), .Taken(TakenM), .RdWrite(RdWriteM), .Rd(RdM), .RdVal(ExecValM),
    .UsesRs1(UsesRs1M), .UsesRs2(UsesRs2M), .Unit(UnitM), .UnitOp(UnitOpM), .UnitW(UnitWM), .Load(LoadM), .Store(StoreM),
    .DataFault(DataFaultM), .Cached(CachedM), .MemAdr(MemAdrM), .MemSize(MemSizeM), .StoreMask(StoreMaskM), .StoreData(StoreDataM));

  rv64gc_priv #(P) privM(.FpWritesF(FpDM.WritesF), .FpFlags(FpFlagsM), .S(DutCSR), .PC(PCM), .Raw(RawTvalM), .Rs1Val(Rs1M), .FetchFaultAdr(FaultAdrM), .DataFaultAdr(DataFaultAdrM), .Instr(SInstrM),
    .FetchFault(FaultM), .FetchPage(FetchPageM), .Illegal(IllegalM), .Sys(SysM), .Csr(CsrM), .Cmo(CmoM), .Discard(DiscardM), .Lr(LrM), .Sc(ScM), .Resv(SpecResv), .ResvAdr(SpecResvAdr), .MemPA(MemPA1M[55:3]),
    .LoseResv(dut.MemRWM[0] & dut.ieu.AtomicM[0] & ~Walking), .ResvN(ResvNextM), .ResvAdrN(ResvAdrNextM),   // the core loses it when the bits in M look like an SC, but not in a page-table walk that faults
    .Fp(FpM), .Store(StoreM | CmoM), .DataFault(DataFaultM), .DataPage(DataPageM), .ExecNextPC(ExecNextPCM),
    .Counters(CountersM), .MExt(MExtInt), .SExt(SExtInt), .MTimer(MTimerInt), .MSw(MSwInt), .TakeInt(dut.priv.priv.InterruptM),
    .Timeout(dut.priv.priv.pmd.TWTimeoutM), .N(NextCSRM), .NextPC(NextPCM), .Trap(TrapM), .Ret(RetM), .IntEnabled(IntEnabledM),
    .IntPending(IntPendingM), .Wfi(WfiM), .WfiLimit(WfiLimitM), .CsrWrite(CsrWriteM), .CsrVal(CsrValM), .CsrNew(CsrNewM), .PbmtOn(), .Early(EarlyM));
  assign RawTvalM = {32'b0, CompM ? 16'b0 : RawM[31:16], RawM[15:0]};
  assign RdValM   = CsrM ? CsrValM : ExecValM;
  assign DataPriv = DutCSR.MPRV ? DutCSR.MPP : DutCSR.Priv;
  for (genvar i = 0; i < 16; i++) begin : pmpnow
    assign PmpNow[i] = PmpAdr(DutCSR.PmpAddr[i], DutCSR.PmpCfg[i]);
  end

  // present values of the counters.  Those of cycles and of retired instructions are specified, and how the others may change.
  for (genvar i = 0; i < 32; i++) begin : counters
    assign CountersM[i] = i == 1 ? MTIME_CLINT : dut.priv.priv.csr.counters.HPMCOUNTER_REGW[i];
  end

  // the CSR state in the core
  `define CSR dut.priv.priv.csr
  always_comb begin
    DutCSR.Priv = dut.PrivilegeModeW;
    {DutCSR.MIE, DutCSR.SIE, DutCSR.MPIE, DutCSR.SPIE, DutCSR.SPP} = {`CSR.csrsr.STATUS_MIE, `CSR.csrsr.STATUS_SIE, `CSR.csrsr.STATUS_MPIE, `CSR.csrsr.STATUS_SPIE, `CSR.csrsr.STATUS_SPP};
    {DutCSR.MPRV, DutCSR.SUM, DutCSR.MXR} = {`CSR.csrsr.STATUS_MPRV, `CSR.csrsr.STATUS_SUM, `CSR.csrsr.STATUS_MXR};
    {DutCSR.TVM, DutCSR.TW, DutCSR.TSR}   = {`CSR.csrsr.STATUS_TVM, `CSR.csrsr.STATUS_TW, `CSR.csrsr.STATUS_TSR};
    {DutCSR.MPP, DutCSR.FS} = {`CSR.csrsr.STATUS_MPP, `CSR.csrsr.STATUS_FS};
    {DutCSR.Medeleg, DutCSR.Mideleg} = {`CSR.MEDELEG_REGW, `CSR.MIDELEG_REGW};
    {DutCSR.IE, DutCSR.IPsw} = {`CSR.MIE_REGW, `CSR.MIP_REGW_writeable};
    {DutCSR.Mcounteren, DutCSR.Scounteren, DutCSR.Inhibit} = {`CSR.MCOUNTEREN_REGW, `CSR.SCOUNTEREN_REGW, `CSR.MCOUNTINHIBIT_REGW};
    {DutCSR.Mtvec, DutCSR.Stvec, DutCSR.Mepc, DutCSR.Sepc} = {`CSR.MTVEC_REGW, `CSR.STVEC_REGW, `CSR.MEPC_REGW, `CSR.SEPC_REGW};
    {DutCSR.Mscratch, DutCSR.Mcause, DutCSR.Mtval} = {`CSR.csrm.MSCRATCH_REGW, `CSR.csrm.MCAUSE_REGW, `CSR.csrm.MTVAL_REGW};
    {DutCSR.Sscratch, DutCSR.Scause, DutCSR.Stval} = {`CSR.csrs.csrs.SSCRATCH_REGW, `CSR.csrs.csrs.SCAUSE_REGW, `CSR.csrs.csrs.STVAL_REGW};
    {DutCSR.Menvcfg, DutCSR.Senvcfg, DutCSR.Stimecmp, DutCSR.Satp} = {`CSR.MENVCFG_REGW, `CSR.SENVCFG_REGW, `CSR.csrs.csrs.STIMECMP_REGW, `CSR.SATP_REGW};
    {DutCSR.Frm, DutCSR.Fflags} = {`CSR.FRM_REGW, `CSR.csru.csru.FFLAGS_REGW};
    DutCSR.Instret = CountersM[2];
    for (int i = 0; i < 16; i++) begin
      DutCSR.PmpCfg[i]  = `CSR.csrm.PMPCFG_ARRAY_REGW[i];
      DutCSR.PmpAddr[i] = `CSR.csrm.PMPADDR_ARRAY_PREGRAIN_REGW[i];
    end
    for (int i = 3; i < 32; i++) DutCSR.Event[i] = `CSR.counters.MHPMEVENT_REGW[i];
  end

  // an interrupt was pending while ExternalStall held the pipeline, and is gone before the core could take it (known problem)
  always_ff @(posedge clk) InterruptQ <= dut.priv.priv.InterruptM & ~Commit & ~reset;
  assign Withdrawn = InterruptQ & ~dut.TrapM;
  // the WFI in M has been there for a cycle in which no interrupt was pending
  always_ff @(posedge clk) HasWaited <= ValidM & WfiM & ~Commit & ~reset & (HasWaited | ~IntPendingM);

  // The run stops when one of these reaches M with everything older completed
  assign Undefined = ~reset & (UndefinedQ | Withdrawn | SpillLost | LostFault | WalkMoves | WfiLimit | TypeLost | ModeMix);
  // LostFault: the fault of a data walk is a pulse, so its trap goes away while ExternalStall holds M.  The access walks and faults again (contract of the MMU, L8)
  assign LostFault = TrapWaitsQ & WalkFaultQ & ~dut.TrapM;
  always_ff @(posedge clk) begin
    TrapWaitsQ <= ~reset & dut.TrapM & dut.StallM;
    WalkFaultQ <= Walking & (dut.LoadPageFaultM | dut.StoreAmoPageFaultM | dut.LoadAccessFaultM | dut.StoreAmoAccessFaultM);
  end
  // WalkMoves, an RTL bug: SINVAL.VMA makes the ITLB miss for one cycle and does not flush the fetch, which goes on during its own walk (see README.md)
  assign WalkMoves = `WLK.ITLBWalkPending & ~dut.ifu.ITLBMissOrUpdateRawF & ~dut.FlushD & dut.sfencevmaM & ~dut.CSRWriteFenceM;
  // WfiLimit: the time limit of WFI ends in the middle of a walk (contract of the MMU, W3)
  assign WfiLimit  = Walking & dut.priv.priv.pmd.TWTimeoutM;
  // ModeMix, an RTL bug: a TLB that was last written in one of the modes Sv39, Sv48 and Sv57 is used or written in another one, and SFENCE.VMA with rs2 = x0
  // has not emptied it since then.  This is the condition of the MMU's contract (T5, req_samemode in ../mmu/tlb_refine.sv)
  mode_mix #(P) mixd(.clk, .reset, .Mode(`TLBD.SATP_MODE), .Priv(`TLBD.EffectivePrivilegeModeW), .Write(`TLBD.TLBWrite), .FlushAll(`TLBD.TLBFlush & `TLBD.TLBFlushAll), .Mix(MixNow[0]));
  mode_mix #(P) mixi(.clk, .reset, .Mode(`TLBI.SATP_MODE), .Priv(`TLBI.EffectivePrivilegeModeW), .Write(`TLBI.TLBWrite), .FlushAll(`TLBI.TLBFlush & `TLBI.TLBFlushAll), .Mix(MixNow[1]));
  // the same condition in the text that the proofs of ../mmu assume (T5): req_samemode in these two is an assertion here
  logic       RuleEmptyD, RuleEmptyI;
  logic [3:0] RuleModeD, RuleModeI;
  mode_rule ruled(.clk, .reset, .TLBWrite(`TLBD.TLBWrite), .TLBFlush(`TLBD.TLBFlush), .TLBFlushAll(`TLBD.TLBFlushAll), .SATP_MODE(`TLBD.SATP_MODE), .EffectivePrivilegeModeW(`TLBD.EffectivePrivilegeModeW), .Empty(RuleEmptyD), .FillMode(RuleModeD));
  mode_rule rulei(.clk, .reset, .TLBWrite(`TLBI.TLBWrite), .TLBFlush(`TLBI.TLBFlush), .TLBFlushAll(`TLBI.TLBFlushAll), .SATP_MODE(`TLBI.SATP_MODE), .EffectivePrivilegeModeW(`TLBI.EffectivePrivilegeModeW), .Empty(RuleEmptyI), .FillMode(RuleModeI));
  assign ModeMix   = |MixNow;
  // a page with a memory type other than PMA, for a load, a store or any fetch
  assign TypeLost  = dut.ifu.immu.immu.PBMemoryType != 2'b00 | dut.lsu.dmmu.dmmu.PBMemoryType != 2'b00;
  // The translation of the first and second part of the access in M is known.  Until then the outputs of the specification mean nothing
  // A hit that needs its A or D bit is final only when the trap for its access fault is raised.  Until then, a walk may start, set the bit and answer again
  logic KnownNowM;
  assign KnownNowM = Walking ? KeptM | NowM.PageFault | NowM.WalkFault : ~dut.lsu.DTLBMissM & (~MissM | ~dut.StallW | dut.TrapM);
  assign Known1M   = ~DataOn | AlSpill | KnownNowM;
  assign Known2M   = ~DataOn | AlSpill & KnownNowM;
  assign TrapSureM = TrapM & (~DataFaultM | dut.priv.priv.InterruptM | EarlyM | Known1M & (~FirstOKM | Known2M));
  assign SpillLost = ValidM & dut.FlushM & dut.StallM & (AlSpill | dut.lsu.zicclsm_align.align.ValidSpillM);
  always_comb asm_scope: assume (~Undefined);

  // The tracked doubleword has its specified value.  Another one, or a device, gives what the memory returned.
  assign ObsLo   = Done ? SeenLo : AlSpill ? dut.lsu.zicclsm_align.align.ReadDataWordFirstHalfM : Live[63:0];
  assign ObsHi   = Done ? SeenHi : AlSpill ? Live[63:0] : Live[127:64];
  always_ff @(posedge clk) if (~Done) {SeenHi, SeenLo} <= {ObsHi, ObsLo};
  assign AtLoM   = Known1M & CachedM & MemPA1M[55:3] == A;
  assign AtHiM   = (SplitM ? Known2M : Known1M) & CachedM & MemPA2M[55:3] == A;
  assign LoadLoM = ~CachedM ? BusWord : AtLoM ? SpecMem : ObsLo;
  assign LoadHiM = AtHiM ? SpecMem : ObsHi;
  assign SplitM  = (LoadM | StoreM) & CachedM & StoreMaskM[15:8] != 0 & (&MemAdrM[5:3]);       // crosses a 64-byte line
  logic LineAM;                                                                                 // A is in the cache block
  assign LineAM  = Known1M & CachedM & MemPA1M[55:6] == A[55:6];
  assign StoreAM = StoreM & (AtLoM & StoreMaskM[7:0] != 0 | AtHiM & StoreMaskM[15:8] != 0) | ZeroM & LineAM;
  // Choice: when a store crosses a line, an interrupt or a fault of the second part may come after the first part is in memory
  logic PerfM, DoneLoM, DoneHiM;   // the store in M has already changed its first, second doubleword
  assign PerfM    = ~Walking & DState == SETUP | Done;
  assign DoneLoM  = AlSpill | PerfM;
  assign DoneHiM  = SplitM ? AlSpill & PerfM : PerfM;
  assign PartialM = DoneLoM & StoreM & SplitM;
  for (genvar b = 0; b < 8; b++) begin : specmem
    assign SpecMemNext[8*b+:8] = (StoreM & AtLoM & StoreMaskM[b] & (~TrapSureM | PartialM)) ? StoreDataM[8*b+:8] :
                                 (StoreM & AtHiM & StoreMaskM[8+b] & ~TrapSureM)          ? StoreDataM[64+8*b+:8] :
                                 (ZeroM & LineAM & ~TrapSureM)                            ? 8'b0 :
                                 (DiscardM & LineAM)                                    ? DMem[8*b+:8] : SpecMem[8*b+:8];
  end

  always_ff @(posedge clk)
    if (reset) begin
      SpecPC     <= P.RESET_VECTOR;
      SpecRF     <= '0;
      SpecFRF    <= '0;               // FP
      UndefinedQ <= 1'b0;
      SpecMem    <= DMem;           // reset drops the data cache, so memory holds what the bus memory held
      SpecStale  <= 1'b0;
      SpecResv   <= 1'b0;
      SpecResvAdr <= '0;
      SpecCSR      <= '0;
      SpecCSR.Priv <= M;
    end else begin
      UndefinedQ <= Undefined;
      // The walker's update of a page-table entry comes before the instruction in M, or after it if that has already used A
      if (WalkWroteA & ~(Done | AlSpill & AtLoM)) SpecMem <= dut.lsu.PTE;
      if (WalkWroteA) SpecStale <= 1'b1;
      if (Commit) begin
        SpecPC    <= NextPCM;
        if (RdWriteM & ~TrapM) SpecRF[RdM] <= RdValM;
        if (FpDM.WritesF & ~TrapM) SpecFRF[RdM] <= FpValM;             // FP
        SpecCSR   <= NextCSRM;
        SpecMem   <= WalkPend ? WalkVal : SpecMemNext;
        {SpecResv, SpecResvAdr} <= {ResvNextM, ResvAdrNextM};
        SpecStale <= WalkPend | ~(FenceIM & ~TrapM) & (SpecStale | StoreAM & (~TrapM | PartialM & AtLoM));
      end
    end
  always_ff @(posedge clk) begin
    WalkPend <= ~reset & ~Commit & (WalkPend | WalkWroteA & (Done | AlSpill & AtLoM));
    if (WalkWroteA) WalkVal <= dut.lsu.PTE;
  end

  // mcycle counts every cycle that mcountinhibit allows; a write replaces the increment
  always_ff @(posedge clk)
    if (reset)                                               SpecCycle <= '0;
    else if (Commit & CsrWriteM & SInstrM[31:20] == 12'hB00) SpecCycle <= CsrNewM;
    else                                                     SpecCycle <= SpecCycle + {63'b0, ~DutCSR.Inhibit[0]};

  // Raw is the instruction that memory holds at the physical addresses of its halves, as far as the tracked doubleword tells
  function automatic logic Fetched(input logic [55:0] PA1, PA2, input logic [31:0] Raw, input logic [55:3] Adr, input logic [63:0] Mem);
    Fetched = ~(PA1[55:3] == Adr & Raw[15:0] != Mem[16*PA1[2:1]+:16]) &
              ~(Raw[1:0] == 2'b11 & PA2[55:3] == Adr & Raw[31:16] != Mem[16*PA2[2:1]+:16]);
  endfunction

  // uncached transfers at the LSU's side of the bus arbiter
  logic XferStart;
  assign XferStart = ~Walking & dut.LSUHREADY & dut.LSUHTRANS[1] & dut.LSUHBURST == 3'b000;
  always_ff @(posedge clk) if (~Walking & dut.LSUHREADY & LBus == DATA & dut.MemRWM[1]) BusWord <= HRDATA;
  always_ff @(posedge clk)
    if (reset | ~dut.StallW)              Transfers <= 2'd0;
    else if (XferStart & ~Transfers[1])   Transfers <= Transfers + 2'd1;

  ///////////////////////////////////////////
  // Units whose result is arbitrary: what they were given
  ///////////////////////////////////////////
  logic         CompE, FaultE, IllegalE, FenceE, FenceIE, SysE, CsrE, LrE, ScE, RmwE, CmoE, FpE, TakenE, RdWriteE, UsesRs1E, UsesRs2E, UnitWE;
  logic         LoadE, StoreE, ScopeE, FetchPageE;
  logic [55:0]  FetchPA1E, FetchPA2E;
  logic [31:0]  SInstrE;
  logic [63:0]  FaultAdrE, NextPCE, RdValE, MemAdrE, SpecRs1E, SpecRs2E, PCFromM, UnitValE;
  logic [4:0]   RdE;
  unit_t        UnitE;
  logic [3:0]   UnitOpE, OpGivenE, OpGivenM, RoundM;
  logic [15:0]  StoreMaskE;
  logic [63:0]  AGivenE, BGivenE, AGivenM, BGivenM, ResGivenM;
  `define BMU dut.ieu.dp.alu.bitmanipalu.balu

  always_comb
    case (UnitE)
      U_CLMUL: {AGivenE, BGivenE, OpGivenE, UnitValE} = {`BMU.zbc.ZBC.A,      `BMU.zbc.ZBC.B,      2'b0, `BMU.zbc.ZBC.Funct3,      `BMU.ZBCResult};
      U_XPERM: {AGivenE, BGivenE, OpGivenE, UnitValE} = {`BMU.zbkx.ZBKX.A,    `BMU.zbkx.ZBKX.B,    3'b0, `BMU.zbkx.ZBKX.ZBKXSelect, `BMU.ZBKXResult};
      U_AES:   {AGivenE, BGivenE, OpGivenE, UnitValE} = {`BMU.zknde.genblk1.ZKN64.A,  `BMU.zknde.genblk1.ZKN64.B,  `BMU.zknde.genblk1.ZKN64.ZKNSelect,     `BMU.ZKNDEResult};
      default: {AGivenE, BGivenE, OpGivenE, UnitValE} = {`BMU.zknh.genblk1.ZKNH64.A,  `BMU.zknh.genblk1.ZKNH64.A,  `BMU.zknh.genblk1.ZKNH64.ZKNHSelect,    `BMU.ZKNHResult};
    endcase
  always_ff @(posedge clk) if (~dut.StallM) {AGivenM, BGivenM, OpGivenM, RoundM, ResGivenM} <= {AGivenE, BGivenE, OpGivenE, `BMU.zknde.genblk1.ZKN64.round, UnitValE};

  logic [127:0] ProdM;
  assign ProdM = dut.mdu.mdu.mul.ProdM;
  always_comb
    case (UnitM)
      U_MUL:   UnitValM = UnitWM ? {{32{ProdM[31]}}, ProdM[31:0]} : UnitOpM[1:0] == 2'b00 ? ProdM[63:0] : ProdM[127:64];
      U_DIV:   UnitValM = dut.fpu.fpu.FIntDivResultM;
      default: UnitValM = ResGivenM;
    endcase

  logic MulGivenM, DivGivenM, CombGivenM;
  assign MulGivenM  = dut.mdu.mdu.mul.A == Rs1M & dut.mdu.mdu.mul.B == Rs2M & dut.mdu.mdu.mul.F == UnitOpM[2:0];
  assign DivGivenM  = dut.fpu.fpu.A == Rs1M & dut.fpu.fpu.B == Rs2M & dut.fpu.fpu.Op == UnitOpM[2:0] & dut.fpu.fpu.W64 == UnitWM & dut.fpu.fpu.Finished &
                      dut.Funct3M == UnitOpM[2:0];
  assign CombGivenM = AGivenM == Rs1M & (~UsesRs2M | BGivenM == Rs2M) & OpGivenM == UnitOpM &
                      (~(UnitM == U_AES & UnitOpM == 4'b0010) | RoundM == SInstrM[23:20]);

  ///////////////////////////////////////////
  // Specification of the instruction in E, given that M completes
  ///////////////////////////////////////////
  assign Rs1E = DivState != 0 ? dut.fpu.fpu.A : dut.ForwardedSrcAE;    // inv_rs1E and inv_rs2E prove that these are SpecRs1E and SpecRs2E
  assign Rs2E = DivState != 0 ? dut.fpu.fpu.B : dut.ForwardedSrcBE;
  assign SpecRs1E = SInstrE[19:15] == 0 ? '0 : (ValidM & RdWriteM & RdM == SInstrE[19:15]) ? RdValM : SpecRF[SInstrE[19:15]];
  assign SpecRs2E = SInstrE[24:20] == 0 ? '0 : (ValidM & RdWriteM & RdM == SInstrE[24:20]) ? RdValM : SpecRF[SInstrE[24:20]];
  rv64gc_spec #(P, 0) specE(.FpOn(DutCSR.FS != 2'b00), .Frm(DutCSR.Frm), .FpStoreVal('0), .FpIntVal('0), .FpD(FpDE), .FpLoadVal(), .Raw(RawE), .PC(PCE), .Rs1Val(Rs1E), .Rs2Val(Rs2E), .LoadLo('0), .LoadHi('0), .UnitVal(UnitValE),
    .SatpMode(DutCSR.Satp[63:60]), .FetchT1(T1E), .FetchT2(T2E), .DataT1('0), .DataT2('0), .FetchPage(FetchPageE), .DataPage(),
    .FetchPA1(FetchPA1E), .FetchPA2(FetchPA2E), .MemPA1(), .MemPA2(),
    .Priv(DutCSR.Priv), .DataPriv, .PmpCfg(DutCSR.PmpCfg), .PmpAddr(PmpNow), .FirstOK(), .SecondOK(), .DataFaultAdr(),
    .Instr(SInstrE), .Compressed(CompE), .FetchFault(FaultE), .FetchFaultAdr(FaultAdrE), .Illegal(IllegalE), .Fence(FenceE), .FenceI(FenceIE),
    .Sys(SysE), .Csr(CsrE), .Resv(1'b0), .ResvAdr('0), .Lr(LrE), .Sc(ScE), .Rmw(RmwE), .ScFail(), .Cmo(CmoE), .Zero(), .Inval(), .Fp(FpE), .NextPC(NextPCE), .Taken(TakenE), .RdWrite(RdWriteE), .Rd(RdE), .RdVal(RdValE),
    .UsesRs1(UsesRs1E), .UsesRs2(UsesRs2E), .Unit(UnitE), .UnitOp(UnitOpE), .UnitW(UnitWE), .Load(LoadE), .Store(StoreE),
    .DataFault(), .Cached(), .MemAdr(MemAdrE), .MemSize(), .StoreMask(StoreMaskE), .StoreData());
  // cache-block operations: what the mode allows, and what the cache is asked to do: zero, flush, clean, inval
  logic [3:0] Cbe;
  assign Cbe    = DutCSR.Priv == 2'b11 ? 4'b1111 : DutCSR.Menvcfg[7:4] & (DutCSR.Priv == 2'b00 ? DutCSR.Senvcfg[7:4] : 4'b1111);
  assign CmoOKM = SInstrM[22] ? Cbe[3] : SInstrM[21:20] == 2'b00 ? Cbe[1:0] != 2'b00 : Cbe[2];
  assign CmoOKE = SInstrE[22] ? Cbe[3] : SInstrE[21:20] == 2'b00 ? Cbe[1:0] != 2'b00 : Cbe[2];
  function automatic logic [3:0] CmoOp(input logic Go, input logic [2:0] Kind, input logic [3:0] Cbe);
    CmoOp = {4{Go}} & {Kind == 3'd4, Kind == 3'd2 | Kind == 3'd0 & Cbe[1:0] != 2'b11, Kind == 3'd1, Kind == 3'd0 & Cbe[1:0] == 2'b11};
  endfunction
  logic RefetchM, RefetchE, SysBadM, SysBadE, WriteReqM, WriteReqE;   // M or E holds an instruction after which the core fetches again
  assign WriteReqM = SInstrM[13:12] == 2'b01 | SInstrM[19:15] != 5'd0;
  assign WriteReqE = SInstrE[13:12] == 2'b01 | SInstrE[19:15] != 5'd0;
  assign SysBadM   = SysM & SInstrM[11:7] != 5'd0;                    // the decoder already rejects this
  assign SysBadE   = SysE & SInstrE[11:7] != 5'd0;
  assign RefetchM  = FenceM | FenceIM | CsrM & WriteReqM | SysM & ~SysBadM & (SInstrM[31:25] == 7'b0001001 | SInstrM[31:20] == 12'h181);
  assign RefetchE  = FenceE | FenceIE | CsrE & WriteReqE | SysE & ~SysBadE & (SInstrE[31:25] == 7'b0001001 | SInstrE[31:20] == 12'h181);
  assign ScopeE  = ~(FaultE | IllegalE | CmoE & ~CmoOKE | SysBadE);        // decodes to an instruction of this stage
  logic [63:0] NextPCSureM;
  assign NextPCSureM = TrapM & ~TrapSureM ? ExecNextPCM : NextPCM;
  assign PCFromM = ValidM ? NextPCSureM : SpecPC;

  logic OKE, OKD, SeqD;            // the instruction in M does not redirect the program; everything older than D is in scope; and D is on the correct path
  assign OKE  = ~(ValidM & (TrapSureM | RetM));
  assign OKD  = OKE & (~ValidE | ScopeE);
  assign SeqD = OKD & ~(ValidE & BPWrongE);

  ///////////////////////////////////////////
  // Theorem
  ///////////////////////////////////////////
  logic [63:0] StrbBits;
  for (genvar b = 0; b < 8; b++) begin : strb
    assign StrbBits[8*b+:8] = {8{StoreMaskM[b]}};
  end
  always_comb if (~reset) begin
    // registers and memory always match.  A store may change memory before it retires, but only when nothing can stop it any more.
    thm_regs: assert (dut.ieu.dp.regf.model.rfNow == SpecRF);
    thm_fregs: assert (`FPU.fregfile.model.rfNow == SpecFRF);                                      // FP
    thm_mem:  assert (DVal == (WalkWrite & WalkAtA & ~WalkBad & DState == SETUP ? dut.lsu.PTE : WalkPend ? WalkVal :
                               (ValidM & (StoreM & CachedM & (AtLoM & DoneLoM | AtHiM & DoneHiM) | CmoM & PerfM)) ? SpecMemNext : SpecMem));
    thm_resv: assert (dut.lsu.atomic.atomic.genblk2.lrsc.ReservationValidW == SpecResv & dut.lsu.atomic.atomic.genblk2.lrsc.ReservationPAdrW == SpecResvAdr);
    // so do the CSRs and the privilege mode
    thm_csrs:  assert ({DutCSR.Priv, DutCSR.MIE, DutCSR.SIE, DutCSR.MPIE, DutCSR.SPIE, DutCSR.SPP, DutCSR.MPRV, DutCSR.SUM, DutCSR.MXR, DutCSR.TVM, DutCSR.TW, DutCSR.TSR, DutCSR.MPP, DutCSR.FS} ==
                       {SpecCSR.Priv, SpecCSR.MIE, SpecCSR.SIE, SpecCSR.MPIE, SpecCSR.SPIE, SpecCSR.SPP, SpecCSR.MPRV, SpecCSR.SUM, SpecCSR.MXR, SpecCSR.TVM, SpecCSR.TW, SpecCSR.TSR, SpecCSR.MPP, SpecCSR.FS});
    thm_int:   assert ({DutCSR.Medeleg, DutCSR.Mideleg, DutCSR.IE, DutCSR.IPsw, DutCSR.Stimecmp} == {SpecCSR.Medeleg, SpecCSR.Mideleg, SpecCSR.IE, SpecCSR.IPsw, SpecCSR.Stimecmp});
    thm_mtrap: assert ({DutCSR.Mtvec, DutCSR.Mscratch, DutCSR.Mepc, DutCSR.Mcause, DutCSR.Mtval} == {SpecCSR.Mtvec, SpecCSR.Mscratch, SpecCSR.Mepc, SpecCSR.Mcause, SpecCSR.Mtval});
    thm_strap: assert ({DutCSR.Stvec, DutCSR.Sscratch, DutCSR.Sepc, DutCSR.Scause, DutCSR.Stval} == {SpecCSR.Stvec, SpecCSR.Sscratch, SpecCSR.Sepc, SpecCSR.Scause, SpecCSR.Stval});
    thm_env:   assert ({DutCSR.Menvcfg, DutCSR.Senvcfg, DutCSR.Satp, DutCSR.Frm, DutCSR.Fflags} == {SpecCSR.Menvcfg, SpecCSR.Senvcfg, SpecCSR.Satp, SpecCSR.Frm, SpecCSR.Fflags});
    thm_pmp:   assert ({DutCSR.PmpCfg, DutCSR.PmpAddr} == {SpecCSR.PmpCfg, SpecCSR.PmpAddr});
    thm_count: assert ({DutCSR.Mcounteren, DutCSR.Scounteren, DutCSR.Inhibit, DutCSR.Event} == {SpecCSR.Mcounteren, SpecCSR.Scounteren, SpecCSR.Inhibit, SpecCSR.Event});
    thm_instret: assert (DutCSR.Instret == SpecCSR.Instret);
    inv_waited: assert ((ValidM & FaultM | dut.priv.priv.WaitedM == HasWaited) & (~HasWaited | ValidM & WfiM & ~FaultM));   // the bits of a faulted fetch may look like WFI
    thm_cycle: assert (CountersM[0] == SpecCycle);
    thm_hpm:   assert (WasReset | HpmOK == '1);
    if (ValidM) begin
      thm_ops:   assert (PCM == SpecPC & (~UsesRs1M | Rs1M == SpecRs1M) & (~UsesRs2M | Rs2M == SpecRs2M));
      // FP: the FPU was given this instruction, the frm and the operands of the specification, for each operand that it reads
      if (~FaultM & FpM) thm_fpop: assert (`FPU.TagM.On & `FPU.TagM.Instr == SInstrM & `FPU.TagM.Frm == SpecCSR.Frm &
                                          (~FpDM.F1 | `FPU.TagM.X == SpecF1M) & (~FpDM.F2 | `FPU.TagM.Y == SpecF2M) & (~FpDM.F3 | `FPU.TagM.Z == SpecF3M) &
                                          (~(FpDM.X1 & ~FpDM.Load & ~FpDM.Store) | `FPU.TagM.A == SpecRs1M));
    end
    if (Commit) begin
      // instructions retire in program order, and each is what memory holds at its address
      thm_pc:    assert (PCM == SpecPC);
      thm_instr: assert (SpecStale | FaultM | Fetched(FetchPA1M, FetchPA2M, RawM, A, SpecMem));
      thm_known: assert (TrapSureM == TrapM & (TrapM | ~(LoadM | StoreM | CmoM) | Known1M & (~SplitM | Known2M)));   // every translation that counts is known
      thm_trap:  assert (dut.TrapM == TrapM & (dut.RetM & ~dut.TrapM) == RetM);
      // FENCE.I leaves the current value in the memory on the bus.  For CBO.CLEAN and CBO.FLUSH see README.md.
      // A walk for the fetch behind it may have set an A bit already.
      if (FenceIM & ~TrapM) thm_clean: assert (DMem == (WalkPend ? WalkVal : SpecMem));
      thm_part:  assert (~PartialM | FirstOKM);
      // An interrupt is taken only if it is pending and enabled.  An enabled one is taken now, except on a WFI that has waited, on a
      // memory access, cache-block operation or FENCE.I that has started, and while a line is fetched for the instruction cache.
      thm_intok:   assert (~dut.priv.priv.InterruptM | IntEnabledM);
      if (IntEnabledM & ~TrapM) thm_intnow: assert (HasWaited | LoadM | StoreM | FenceIM | CmoM | IBus == CFETCH | IState != ACCESS);
      // WFI retires only when an interrupt is pending, and before that interrupt is taken if it has waited
      thm_waited:  assert (~(HasWaited & dut.priv.priv.InterruptM));
      if (WfiM & ~TrapM) thm_wfi: assert (IntPendingM);
      // each load or store to a device makes exactly one bus transfer, and other instructions make none
      thm_once:  assert (Transfers == {1'b0, (LoadM | StoreM) & ~CachedM & ~TrapM});
      // cbo.clean, cbo.flush, and cbo.inval where it is a flush: memory has the line when the instruction retires
      if (CmoM & ~ZeroM & ~TrapM & ~DiscardM & LineAM) thm_cbo: assert (DMem == SpecMem | WalkPend | WalkWroteA);
      // the units were given the operands and the operation of the instruction
      if (UnitM == U_MUL)                     thm_mul:   assert (MulGivenM);
      if (UnitM == U_DIV)                     thm_div:  assert (DivGivenM);
      if (UnitM inside {U_CLMUL, U_XPERM, U_AES, U_SHA}) thm_unit: assert (CombGivenM);
    end
    // FP: a division leaves E only when it is finished.  ../fpu/pipe.sh needs this for its result, and proves it with the RTL's hazard unit.
    if (`FPU.OnE & divide(InstrE) & ~dut.StallM & ~dut.FlushM) thm_fdone: assert (DivState == 2'd2);
    // transfers start only for the instruction in M, with its address, size and direction
    if (XferStart)
      thm_xfer: assert (ValidM & (LoadM | StoreM) & ~CachedM & ~TrapM & dut.LSUHWRITE == StoreM & dut.LSUHADDR == MemPA1M & dut.LSUHSIZE == {1'b0, MemSizeM});
    if (~Walking & LBus == DATA & dut.LSUHWRITE) begin
      thm_strb:  assert (dut.LSUHWSTRB == StoreMaskM[7:0]);
      thm_wdata: assert (((dut.LSUHWDATA ^ StoreDataM[63:0]) & StrbBits) == 64'b0);
    end
  end

  // WFI gives up only where the mode allows it, after exactly 2^WFI_TIMEOUT_BIT waiting cycles
  logic [P.WFI_TIMEOUT_BIT:0] WaitCycles;
  always_ff @(posedge clk)
    if (reset | ~dut.StallM)                                                 WaitCycles <= '0;
    else if (ValidM & WfiM & ~IntPendingM & ~WaitCycles[P.WFI_TIMEOUT_BIT]) WaitCycles <= WaitCycles + 1'b1;
  always_comb if (~reset & ValidM & ~FaultM) begin
    inv_waitcnt: assert (WaitCycles == dut.priv.priv.pmd.waitcnt.WaitCount & (WaitCycles == '0 | HasWaited));
    thm_twlimit: assert (dut.priv.priv.pmd.TWTimeoutM == (WfiM & WfiLimitM & WaitCycles[P.WFI_TIMEOUT_BIT]));
  end

  // mhpmcounter3-31 change only by a write, or by one when enabled
  logic              CsrWriteQ;
  logic [11:0]       CsrAdrQ;
  logic [63:0]       CsrNewQ;
  logic [31:3]       HpmEnQ;
  logic [31:3][63:0] HpmQ;
  always_ff @(posedge clk) begin
    {CsrWriteQ, CsrAdrQ, CsrNewQ, WasReset} <= {Commit & CsrWriteM, SInstrM[31:20], CsrNewM, reset | ~Started};
    for (int i = 3; i < 32; i++) begin HpmEnQ[i] <= ~DutCSR.Inhibit[i] & DutCSR.Event[i] != 0; HpmQ[i] <= CountersM[i]; end
  end
  for (genvar i = 3; i < 32; i++) begin : hpm
    assign HpmOK[i] = (CsrWriteQ & CsrAdrQ == 12'hB00 + i) ? CountersM[i] == CsrNewQ :
                      CountersM[i] == HpmQ[i] | (HpmEnQ[i] & CountersM[i] == HpmQ[i] + 64'd1);
  end

  // what the bus interfaces require of the pipeline: U1 to U5 of the cache contract
  `define IBI dut.ifu.bus.icache.ahbcacheinterface
  `define DBI dut.lsu.bus.dcache.ahbcacheinterface
  bus_env #(P.PA_BITS, 1) ibusenv(.clk, .reset, .Stall(`IBI.Stall), .Flush(`IBI.Flush), .CacheRequest(|dut.ifu.bus.icache.icache.CacheRW),
    .BusRW(`IBI.BusRW), .BusAtomic(`IBI.BusAtomic), .BusCMOZero(`IBI.BusCMOZero), .Cacheable(`IBI.Cacheable), .Size(`IBI.Size), .PAdr(`IBI.PAdr),
    .BusStall(`IBI.BusStall), .BusCommitted(`IBI.BusCommitted), .SelHPTW(1'b0), .CacheHolds(dut.ifu.bus.icache.icache.SelFetchBuffer));
  bus_env #(P.PA_BITS, 0) dbusenv(.clk, .reset, .Stall(`DBI.Stall), .Flush(`DBI.Flush),
    .CacheRequest((|dut.lsu.bus.dcache.dcache.CacheRW) | (|dut.lsu.bus.dcache.dcache.CMOpM) | dut.lsu.bus.dcache.dcache.FlushCache),
    .BusRW(`DBI.BusRW), .BusAtomic(`DBI.BusAtomic), .BusCMOZero(`DBI.BusCMOZero), .Cacheable(`DBI.Cacheable), .Size(`DBI.Size), .PAdr(`DBI.PAdr),
    .BusStall(`DBI.BusStall), .BusCommitted(`DBI.BusCommitted), .SelHPTW(dut.lsu.SelHPTW), .CacheHolds(1'b0));

  ///////////////////////////////////////////
  // Inductive invariant
  ///////////////////////////////////////////

  `define ENVI dut.ifu.bus.icache.icache.env
  `define ENVD dut.lsu.bus.dcache.dcache.env
  // legal values of the CSRs
  logic [15:0] CfgOK;
  for (genvar i = 0; i < 16; i++) begin : cfgok
    assign CfgOK[i] = DutCSR.PmpCfg[i][4:3] != 2'b10 & DutCSR.PmpCfg[i][6:5] == 2'b00 & DutCSR.PmpCfg[i][1:0] != 2'b10;    // pmp_equiv.sv needs that NA4 does not occur
  end
  function automatic logic FpOp(input logic [6:0] Op);
    FpOp = Op inside {7'b0000111, 7'b0100111, 7'b1010011, 7'b1000011, 7'b1000111, 7'b1001011, 7'b1001111};
  endfunction
  // FP: FResSel of a legal instruction: 10 access or fclass, 11 fmv.x, 01 the postprocessor, 00 the others
  function automatic logic [1:0] FResSel(input logic [31:0] I);
    if (load(I) | store(I))         FResSel = 2'b10;
    else if (fma(I) | divide(I) | I[31:27] <= 5'b00010 | I[31:27] == 5'b11010 | I[31:27] == 5'b11000 | (I[31:27] == 5'b01000 & I[24:22] == 0)) FResSel = 2'b01;
    else if (I[31:27] == 5'b11100)  FResSel = {1'b1, ~I[12]};
    else                            FResSel = 2'b00;
  endfunction
  function automatic logic TvecOK(input logic [5:0] Low);
    TvecOK = Low[0] ? Low[5:1] == 5'd0 : ~Low[1];
  endfunction
  always_comb if (~reset | ResetQ) begin
    inv_modes: assert (DutCSR.Priv != 2'b10 & DutCSR.MPP != 2'b10);
    inv_warl:  assert (TvecOK(DutCSR.Mtvec[5:0]) & TvecOK(DutCSR.Stvec[5:0]) & ~DutCSR.Mepc[0] & ~DutCSR.Sepc[0] & CfgOK == '1 &
                       (DutCSR.Mideleg & ~12'h222) == 0 & (DutCSR.IE & ~12'hAAA) == 0 & (DutCSR.IPsw & ~12'h222) == 0 &
                       DutCSR.Menvcfg[5:4] != 2'b10 & DutCSR.Senvcfg[5:4] != 2'b10);
    inv_mode:  assert (DutCSR.Satp[63:60] inside {4'd0, 4'd8, 4'd9, 4'd10} & (~DutCSR.MPRV | DutCSR.Priv == M));
    // FP: a legal FP instruction in the FPU is the one in the pipeline.  With a fetch fault its bits mean nothing, and it traps.
    inv_fpE:  assert (~`FPU.OnE | ValidE & FpOp(InstrE[6:0]) & `FPU.InstrE == InstrE & dut.RdE == InstrE[11:7] & DutCSR.FS != 2'b00);
    inv_fpM:  assert (~`FPU.OnM | ValidM & FpOp(InstrM[6:0]) & `FPU.TagM.Instr == InstrM & dut.RdM == InstrM[11:7] & DutCSR.FS != 2'b00);
    // the controls of the FPU and those that it gives to the IEU, as registers of fctrl.sv: the FPU's outputs count only while reset is 0
    inv_fcE:  assert (`FPU.FRegWriteE == (`FPU.OnE & writes_f(InstrE)) & `FPU.fctrl.FWriteIntE == (`FPU.OnE & writes_x(InstrE)) & `FPU.fctrl.FCvtIntE == (`FPU.OnE & to_int(InstrE)) &
                      `FPU.FResSelE == (`FPU.OnE ? FResSel(InstrE) : 2'b00));
    inv_fcM:  assert (`FPU.fctrl.FRegWriteM == (`FPU.OnM & writes_f(InstrM)) & dut.ieu.c.FWriteIntM == (`FPU.OnM & writes_x(InstrM)) & `FPU.FCvtIntM == (`FPU.OnM & to_int(InstrM)) &
                      `FPU.fctrl.FCvtIntM == `FPU.FCvtIntM & `FPU.FWriteIntM == dut.ieu.c.FWriteIntM & `FPU.FResSelM == (`FPU.OnM ? FResSel(InstrM) : 2'b00));
    inv_fdiv: assert (DivState != 2'd0 | `FPU.FDivStartE == (`FPU.OnE & divide(InstrE)));
  end
  always_comb if (Started) begin
    inv_hist: assert ({`ENVI.Started, `ENVI.ResetQ, `ENVI.ResetQQ, `ENVI.ResetQQQ, `ENVD.Started, `ENVD.ResetQ, `ENVD.ResetQQ} ==
                      {Started, ResetQ, ResetQQ, ResetQQQ, Started, ResetQ, ResetQQ} &
                      dut.ifu.bus.icache.icache.cachefsm.resetDelay == ResetQ & dut.lsu.bus.dcache.dcache.cachefsm.resetDelay == ResetQ & dut.ifu.bus.icache.icache.Started == Started & dut.lsu.bus.dcache.dcache.Started == Started &
                      ibusenv.Started == Started & ibusenv.ResetQ == ResetQ & dbusenv.Started == Started & dbusenv.ResetQ == ResetQ);
  end
  always_comb if (~Started) inv_start: assert (~ResetQ & ~`ENVI.Started & ~`ENVD.Started & ~dut.ifu.bus.icache.icache.Started & ~dut.lsu.bus.dcache.dcache.Started & ~ibusenv.Started & ~dbusenv.Started);
  always_comb if (ResetQ) begin
    inv_rstpc:  assert (~SpillF & PCF == P.RESET_VECTOR & ~ValidD & ~ValidE & ~ValidM);
    inv_rstmem: assert (DVal == DMem & (~ResetQQ | SpecMem == DMem) & ~SpecStale & ~dut.lsu.bus.dcache.dcache.Dirty & ~dut.ifu.bus.icache.icache.Present &
                        (~ResetQQ | dut.ifu.bus.icache.icache.Filled == DMem));
    inv_rstcsr: assert (DutCSR.Priv == 2'b11 & DutCSR.PmpCfg == '0 & DutCSR.Satp == '0 & ~DutCSR.MPRV);
    inv_rstwalk: assert (Walker == WALKIDLE & dut.ifu.immu.ITLBWalkFaultHeldF == 2'b00 & ~WalkPend);
    inv_rstfsm: assert (IState == ACCESS & DState == ACCESS & IBus == ADR & LBus == ADR & DivState == 2'd0 & ~AlSpill & ~Done);
  end

  // the tracked doubleword is coherent until a store changes it
  logic DirtyAM;                   // the store in M has already changed A
  assign DirtyAM = ValidM & StoreM & (AtLoM & StoreMaskM[7:0] != 0 & DoneLoM | AtHiM & StoreMaskM[15:8] != 0 & DoneHiM) | ValidM & ZeroM & LineAM & PerfM |
                   WalkWrite & WalkAtA & ~WalkBad & DState == SETUP;
  always_comb if (~reset & ~SpecStale & ~DirtyAM) begin
    inv_clean:  assert (DVal == DMem & SpecMem == DMem);
    inv_icache: assert (~dut.ifu.bus.icache.icache.Present | dut.ifu.bus.icache.icache.Val == DMem);
    inv_ifill:  assert (~(IState inside {FETCH, WRITE_LINE, SETUP}) | dut.ifu.bus.icache.icache.Filled == DMem);
  end

  // state machines
  always_comb if (~reset) begin
    inv_ibusy:  assert (~ibusenv.Busy & `IBI.BusRW == 2'b00);      // every address that may be executed is cacheable
    inv_istate: assert (IState inside {ACCESS, FETCH, WRITE_LINE, SETUP} & (IBus == ADR | IBus == CFETCH & IState == FETCH));
    if (IState == SETUP) inv_isetup: assert (dut.ifu.bus.icache.icache.AfterFill);
    inv_dstate: assert (DState inside {ACCESS, FETCH, WRITEBACK, WRITE_LINE, SETUP, FLUSH, FLUSH_WRITEBACK});
    if (~dut.lsu.bus.dcache.dcache.Dirty) inv_same: assert (DVal == DMem);
    if (DState inside {FLUSH, FLUSH_WRITEBACK}) inv_flush: assert (ValidM & FenceIM);
    // FENCE.I has invalidated the instruction cache in the cycle before, also at the start
    if (ValidM & FenceIM & (DState != ACCESS | (Walking | FenceWalked) & ~TrapWaitsQ)) inv_invq: assert (`ENVI.InvQ);
    if (`ENVI.InvFirst)              inv_invone:  assert (ValidM & FenceIM & (DState == FLUSH | Walking));
    if (DState == SETUP & ValidM & FenceIM & ~Walking) inv_flushed: assert (~dut.lsu.bus.dcache.dcache.Dirty);
    inv_dbus:   assert (LBus == ADR | LBus == CFETCH & DState == FETCH | LBus == CWRITE & DState inside {WRITEBACK, FLUSH_WRITEBACK} | LBus inside {DATA, MEM3} & DState == ACCESS);
    if (~Walking & DState != ACCESS) inv_dmem:   assert (ValidM & ((LoadM | StoreM) & CachedM & (AlSpill ? SecondOKM : FirstOKM) | FenceIM & DState inside {SETUP, FLUSH, FLUSH_WRITEBACK} |
                                                                         CmoM & CmoOKM & FirstOKM & (DState == SETUP | DState == WRITEBACK & ~DiscardM)));
    if (~Walking & LBus inside {DATA, MEM3}) inv_lmem: assert (ValidM & (LoadM | StoreM) & ~CachedM & ~DataFaultM);
    if (Done)                        inv_done:   assert (ValidM & Known1M & (~SplitM | Known2M) & (FenceIM & (Walking | DState == SETUP | FenceWalked) | (LoadM | StoreM | CmoM) & (~SplitM | AlSpill) & ~DataFaultM));
    // after a walk for the fetch behind FENCE.I the data cache is flushed again
    if (Done & ~Walking & ~(FenceWalked & DState inside {FLUSH, FLUSH_WRITEBACK})) inv_done2:  assert (LBus == ADR & DState inside {ACCESS, SETUP} | LBus == MEM3 & DState == ACCESS);
    if (~Walking & ~Done & ValidM & CmoM & ~ZeroM & ~DiscardM & LineAM & DState == SETUP) inv_cbo: assert (~dut.lsu.bus.dcache.dcache.Dirty);
    if (Done & CmoM & ~ZeroM & ~DiscardM & LineAM) inv_cbo2: assert (DMem == SpecMem | WalkPend);
    if (AlSpill)                     inv_split:  assert (ValidM & SplitM & FirstOKM);
    inv_xfers:  assert (Transfers == {1'b0, ~Walking & LBus inside {DATA, MEM3} | Done & (LoadM | StoreM) & ~CachedM});
    // an exception that M knows at once is taken before anything starts
    if (ValidM & EarlyM)             inv_quiet:  assert (IState inside {ACCESS, SETUP} & IBus == ADR & DState == ACCESS & LBus == ADR & ~AlSpill & ~Done);
    inv_div:    assert (DivState <= 2'd2 & (DivState == 0 | (ValidE & ~ValidM & (dut.IntDivE | `FPU.OnE & divide(InstrE)))));      // M is empty while a division runs
    if (LBus inside {ADR, DATA, MEM3}) inv_beat: assert (dut.lsu.bus.dcache.ahbcacheinterface.BeatCount == 0 &
                                                 dut.lsu.bus.dcache.ahbcacheinterface.BeatCountDelayed == 0);
    if (~Walking & LBus == MEM3 & ~Done & ~dut.MemRWM[0]) inv_lbuf: assert (dut.lsu.bus.dcache.FetchBuffer[63:0] == BusWord);
    if (~Walking & DState == SETUP & ~Done & (LoadM | RmwM)) inv_filled: assert (dut.lsu.bus.dcache.dcache.AfterFill & dut.lsu.bus.dcache.dcache.Filled == (WalkPend ? WalkVal : SpecMem));
    if (AlSpill & LoadM & AtLoM)     inv_first:  assert (dut.lsu.zicclsm_align.align.ReadDataWordFirstHalfM == SpecMem);
    if (Done & (LoadM | RmwM))       inv_hold:   assert (dut.lsu.ReadDataHoldM == RdValM | ~RdWriteM);
    if (Done & FpDM.Load)            inv_fhold:  assert (dut.lsu.ReadDataHoldM == FpLoadValM);
  end

  // fetch faults: from the PMA and PMP check, the TLB, or the walker
  logic BadD, BadE, BadM, PageD, PageE, PageM;
  logic DeadD;                       // the instruction in D was flushed while it stalled: its raw word is a NOP already, and it does not go on
  always_ff @(posedge clk) DeadD <= ~reset & dut.StallD & (DeadD | dut.FlushD);
  `define PPR dut.priv.priv.ppr
  assign PageD = `PPR.InstrPageFaultD | `PPR.HPTWInstrPageFaultD;
  assign PageE = `PPR.InstrPageFaultE | `PPR.HPTWInstrPageFaultE;
  assign PageM = `PPR.InstrPageFaultM | `PPR.HPTWInstrPageFaultM;
  assign BadD  = PageD | `PPR.InstrAccessFaultD | `PPR.HPTWInstrAccessFaultD;
  assign BadE  = PageE | `PPR.InstrAccessFaultE | `PPR.HPTWInstrAccessFaultE;
  assign BadM  = PageM | `PPR.InstrAccessFaultM | `PPR.HPTWInstrAccessFaultM;

  // bubbles have no effect
  always_comb if (~reset) begin
    if (~ValidM) inv_bubM: assert (~RegWriteM & dut.MemRWM == 0 & ~dut.TrapM & ~dut.PrivilegedM & ~dut.CSRReadM & ~dut.CSRWriteFenceM & dut.ieu.AtomicM == 0 &
                                   dut.CMOpM == 0 & ~dut.FlushDCacheM & ~dut.InvalidateICacheM & ~BPWrongM & ~BadM &
                                   ~dut.priv.priv.ppr.IllegalIEUFPUInstrM);
    if (~ValidE) inv_bubrE: assert (dut.ieu.c.ResultSrcE == 3'd0);
    if (~ValidE) inv_bubE: assert (~RegWriteE & dut.MemRWE == 0 & ~dut.BranchE & ~dut.JumpE & ~dut.ieu.c.PrivilegedE & ~dut.ieu.c.CSRReadE & ~dut.ieu.c.CSRWriteE &
                                   ~dut.ieu.c.FenceE & ~dut.ieu.c.MDUE & dut.ieu.c.AtomicE == 0 & dut.ieu.c.CMOpE == 0 & ~dut.ieu.c.FlushDCacheE &
                                   ~dut.ieu.c.InvalidateICacheE & ~BadE & ~dut.priv.priv.ppr.IllegalIEUFPUInstrE);
    if (~ValidD) inv_bubD: assert (RawD == NOP & ~BadD);
    inv_order:  assert (ValidD | ~ValidE);
  end

  // The control signals fit the opcode, for an instruction that is illegal or has a fetch fault too.  Such an instruction does nothing, because
  // it traps at once, but the caches and the bus see its request together with the flush.
  function automatic logic Kinds(input logic [6:0] Op, input logic [2:0] F3, input logic Illegal, input logic [1:0] MemRW, Atomic, input logic [3:0] CMOp, input logic FlushD, InvalidateI);
    Kinds = (MemRW == 0  | ~Illegal & (Op inside {7'b0000011, 7'b0100011, 7'b0101111, 7'b0000111, 7'b0100111})) & (Atomic == 0 | ~Illegal & Op == 7'b0101111 & MemRW != 0) & (Atomic[1] == (MemRW == 2'b11)) &
            (CMOp == 0   | ~Illegal & Op == 7'b0001111 & F3 == 3'b010 & (CMOp & (CMOp - 4'd1)) == 0) & FlushD == InvalidateI & (~FlushD | ~Illegal & Op == 7'b0001111 & F3 == 3'b001);
  endfunction
  always_comb if (~reset) begin
    if (ValidE) begin
      inv_kindE: assert (Kinds(InstrE[6:0], InstrE[14:12], dut.priv.priv.ppr.IllegalIEUFPUInstrE & ~FpOp(InstrE[6:0]), dut.MemRWE, dut.ieu.c.AtomicE, dut.ieu.c.CMOpE, dut.ieu.c.FlushDCacheE, dut.ieu.c.InvalidateICacheE));
      inv_sysE:  assert (~dut.ieu.c.PrivilegedE | InstrE[6:0] == 7'b1110011 & InstrE[14:12] == 3'b000 & InstrE[11:7] == 5'd0);
      inv_opE:   assert ((~dut.BranchE | InstrE[6:0] == 7'b1100011) & (~dut.JumpE | InstrE[6:0] inside {7'b1101111, 7'b1100111}) & (~dut.IntDivE | InstrE[6:0] inside {7'b0110011, 7'b0111011}));
      if (dut.priv.priv.ppr.IllegalIEUFPUInstrE) inv_zeroE: assert (dut.MemRWE == 0 & ~dut.BranchE & ~dut.JumpE & ~dut.IntDivE & ~dut.ieu.c.PrivilegedE & ~dut.ieu.c.CSRReadE & ~dut.ieu.c.CSRWriteE & ~dut.ieu.c.FenceE & ~dut.ieu.c.IEURegWriteE);
    end
    if (ValidM) begin
      inv_sysM:  assert (~dut.PrivilegedM | InstrM[6:0] == 7'b1110011 & InstrM[14:12] == 3'b000 & InstrM[11:7] == 5'd0);
      inv_kindM: assert (Kinds(InstrM[6:0], InstrM[14:12], dut.priv.priv.ppr.IllegalIEUFPUInstrM & ~FpOp(InstrM[6:0]), dut.MemRWM, dut.ieu.AtomicM, dut.CMOpM, dut.FlushDCacheM, dut.InvalidateICacheM));
      if (dut.priv.priv.ppr.IllegalIEUFPUInstrM) inv_zeroM: assert (dut.MemRWM == 0 & ~dut.PrivilegedM & ~dut.CSRReadM & ~dut.CSRWriteFenceM);
    end
  end

  // instruction in M
  always_comb if (~reset) begin
    inv_pcalign: assert (~SpecPC[0]);
    if (ValidM) begin
      inv_pcM:    assert (PCM == SpecPC);
      inv_rawM:   assert (SpecStale | FaultM | Fetched(FetchPA1M, FetchPA2M, RawM, A, SpecMem));
      inv_instrM: assert (InstrM == SInstrM);
      if (~TrapSureM & ~RetM) inv_nextM: assert (BPWrongM ? ~ValidE & ~ValidD & PCF == NextPCSureM : PCE == NextPCSureM);
      inv_faultM: assert (BadM == FaultM & (~FaultM | dut.ifu.PCSpillM == FaultAdrM & PageM == FetchPageM));
      if (~FaultM) inv_origM: assert (dut.ifu.InstrOrigM == RawTvalM[31:0]);
      if (CsrM & ~SInstrM[14])        inv_srcM:  assert (dut.SrcAM == Rs1M);
      if (~FaultM) begin
      inv_ctlM:   assert (dut.priv.priv.IllegalIEUFPUInstrM == (IllegalM | SysBadM | CmoM & ~CmoOKM) & dut.PrivilegedM == (SysM & ~SysBadM) & dut.CSRReadM == CsrM & dut.CSRWriteM == (CsrM & WriteReqM) &
                          dut.CSRWriteFenceM == RefetchM & dut.ieu.AtomicM == {RmwM, LrM | ScM} & dut.CMOpM == CmoOp(CmoM & CmoOKM, SInstrM[22:20], Cbe) & dut.FlushDCacheM == FenceIM & dut.InvalidateICacheM == FenceIM);
      inv_memrwM: assert (dut.MemRWM == {LoadM | RmwM, StoreM});
      inv_regwM:  assert (RegWriteM == RdWriteM);
      if (RdWriteM)       inv_rdM:   assert (dut.RdM == RdM & dut.ieu.c.ResultSrcM == (UnitM inside {U_MUL, U_DIV} ? 3'b011 : {ScM, CsrM, LoadM | RmwM}) &
                                             dut.ieu.c.IntDivM == (UnitM == U_DIV));
      if (RdWriteM & ~LoadM & ~ScM & ~RmwM & ~CsrM & ~FpM & ~(UnitM inside {U_MUL, U_DIV})) inv_resM: assert (dut.ieu.dp.IEUResultM == RdValM);
      if (LoadM | StoreM | CmoM & CmoOKM) inv_adrM:  assert (dut.lsu.IEUAdrM == MemAdrM & dut.Funct3M == InstrM[14:12]);
      inv_fponM:  assert (`FPU.OnM == FpM & (~FpM | `FPU.TagM.Frm == DutCSR.Frm));                  // FP
      if (FpM & FpDM.X1 & ~LoadM & ~StoreM) inv_fpaM: assert (`FPU.TagM.A == Rs1M);
      if (StoreM & ~FpM)  inv_dataM: assert (dut.WriteDataM == Rs2M);
      if (UnitM == U_MUL) inv_mulM:  assert (MulGivenM & dut.Funct3M == UnitOpM[2:0] & dut.mdu.mdu.W64M == UnitWM);
      if (UnitM == U_DIV) inv_divM:  assert (DivGivenM & DivState == 0);
      if (UnitM inside {U_CLMUL, U_XPERM, U_AES, U_SHA}) inv_unitM: assert (CombGivenM);
      end
    end
  end

  // instruction in E
  always_comb if (~reset & ValidE & OKE) begin
    inv_instrE: assert (InstrE == SInstrE);
    inv_clsE:   assert (~(dut.IntDivE & (dut.BranchE | dut.JumpE)));
    inv_faultE: assert (BadE == FaultE & (~FaultE | (dut.ifu.Spill.SelSpillE ? PCE + 64'd2 : PCE) == FaultAdrE & PageE == FetchPageE));
    if (~FaultE) inv_idivE: assert (dut.IntDivE == (UnitE == U_DIV));
    inv_rawE:   assert (~OKE | SpecStale | (ValidM & StoreAM) | FaultE | Fetched(FetchPA1E, FetchPA2E, RawE, A, SpecMem));
    inv_pcE:    assert (~OKE | PCE == PCFromM);
    inv_stldE:  assert (~(dut.MemRWE[1] & dut.MemRWM[0]));
    inv_luE:    assert (~(ValidM & (LoadM | ScM | RmwM | CsrM | UnitM inside {U_MUL, U_DIV} | FpM & to_int(SInstrM)) & RdWriteM & (RdM == InstrE[19:15] | RdM == InstrE[24:20])));
    if (~FaultE) inv_illE: assert (dut.priv.priv.ppr.IllegalIEUFPUInstrE == (IllegalE | SysBadE | CmoE & ~CmoOKE));
    // FP: the operands of the instruction in E.  No instruction in M writes one of them, because fhazard.sv has stalled D.
    if (~FaultE) inv_fponE: assert (`FPU.OnE == FpE & (~FpE | `FPU.FrmE == DutCSR.Frm));
    if (FpE) begin
      inv_fregE: assert (dut.RdE == InstrE[11:7] & {`FPU.Adr3E, `FPU.Adr2E, `FPU.Adr1E} == {InstrE[31:27], InstrE[24:15]});
      inv_fluE:  assert (~(ValidM & FpDM.WritesF & (FpDE.F1 & RdM == InstrE[19:15] | FpDE.F2 & RdM == InstrE[24:20] | FpDE.F3 & RdM == InstrE[31:27])));
      inv_fopsE: assert ((~FpDE.F1 | `FPU.TagE.X == SpecFRF[InstrE[19:15]]) & (~FpDE.F2 | `FPU.TagE.Y == SpecFRF[InstrE[24:20]]) & (~FpDE.F3 | `FPU.TagE.Z == SpecFRF[InstrE[31:27]]));
    end
    if (~FaultE) inv_origE: assert (dut.ifu.CompressedE == CompE);
    inv_rawlE: assert (dut.ifu.genblk12.InstrRawE == RawE[15:0]);
    if (CmoE & ~CmoOKE) inv_rs1cE: assert (Rs1E == SpecRs1E);
    if (ScopeE) begin
      if (CsrE)   inv_srcaE: assert (~dut.ieu.c.ALUSrcAE);
      inv_ctlE:   assert (dut.ieu.c.PrivilegedE == SysE & dut.ieu.c.CSRReadE == CsrE & dut.ieu.c.CSRWriteE == (CsrE & WriteReqE) & dut.ieu.c.MDUE == (UnitE inside {U_MUL, U_DIV}) &
                          dut.ieu.c.FenceE == (RefetchE & ~CsrE) & dut.ieu.c.AtomicE == {RmwE, LrE | ScE} & dut.ieu.c.CMOpE == CmoOp(CmoE, SInstrE[22:20], Cbe) & dut.ieu.c.FlushDCacheE == FenceIE & dut.ieu.c.InvalidateICacheE == FenceIE);
      if (UsesRs1E & OKE) inv_rs1E: assert (Rs1E == SpecRs1E);
      if (UsesRs2E & OKE) inv_rs2E: assert (Rs2E == SpecRs2E);
      inv_brE:    assert (dut.BranchE == (SInstrE[6:0] == 7'b1100011) & dut.JumpE == (SInstrE[6:0] inside {7'b1101111, 7'b1100111}));
      inv_selE:   assert (UnitE == U_CLMUL ? `BMU.BSelect == 4'd3 : UnitE == U_XPERM ? `BMU.BSelect == 4'd6 : UnitE == U_AES ? `BMU.BSelect == 4'd7 :
                          UnitE == U_SHA ? `BMU.BSelect == 4'd8 : ~(`BMU.BSelect inside {4'd3, 4'd6, 4'd7, 4'd8}));
      if (UnitE inside {U_CLMUL, U_XPERM, U_AES, U_SHA}) inv_srcE: assert (~dut.ieu.dp.ALUResultSrcE);
      inv_memrwE: assert (dut.MemRWE == {LoadE | RmwE, StoreE});
      inv_regwE:  assert (RegWriteE == RdWriteE);
      inv_takenE: assert (dut.PCSrcE == TakenE);
      inv_linkE:  assert (dut.ifu.CompressedE == CompE);
      if (TakenE)          inv_targE: assert (dut.IEUAdrE == NextPCE);
      if (RdWriteE)        inv_rdE:   assert (dut.RdE == RdE & dut.ieu.c.ResultSrcE == (UnitE inside {U_MUL, U_DIV} ? 3'b011 : {ScE, CsrE, LoadE | RmwE}));
      if (RdWriteE & ~LoadE & ~ScE & ~RmwE & ~CsrE & ~FpE & ~(UnitE inside {U_MUL, U_DIV})) inv_resE: assert (dut.ieu.dp.IEUResultE == RdValE);
      if (UnitE inside {U_MUL, U_DIV}) inv_mdE: assert (dut.Funct3E == UnitOpE[2:0] & dut.W64E == UnitWE);
      if (UnitE inside {U_CLMUL, U_XPERM, U_AES, U_SHA})
        inv_unitE: assert (AGivenE == Rs1E & (~UsesRs2E | BGivenE == Rs2E) & OpGivenE == UnitOpE &
                           (~(UnitE == U_AES & UnitOpE == 4'b0010) | `BMU.zknde.genblk1.ZKN64.round == SInstrE[23:20]));
      if (DivState != 0 & dut.IntDivE) inv_divE:  assert (UnitE == U_DIV & dut.fpu.fpu.Op == UnitOpE[2:0] &
                                              dut.fpu.fpu.W64 == UnitWE);
      if (LoadE | StoreE | CmoE) inv_adrE:  assert (dut.IEUAdrE == MemAdrE & dut.Funct3E == InstrE[14:12]);
    end
  end

  // instruction in D
  function automatic logic Executable(input trans_t T);
    Executable = ~T.PageFault & ~T.WalkFault & ((({8'b0, T.Adr} ^ P.UNCORE_RAM_BASE) & ~P.UNCORE_RAM_RANGE) == 0 | (({8'b0, T.Adr} ^ P.BOOTROM_BASE) & ~P.BOOTROM_RANGE) == 0);
  endfunction
  logic XokD, XokD2, XokF, FaultD, OlderStoreA;       // an older store that has not retired may change A
  logic [63:0] PCD2;
  assign PCD2 = PCD + 64'd2;
  trans_t F1D, F2D, F1F;                              // as rv64gc_spec computes them
  logic [55:0] PA2D;
  assign F1D  = FetchOn ? T1D : Bare(PCD);
  assign F2D  = FetchOn ? T2D : Bare(PCD2);
  assign F1F  = FetchOn ? HalfF : Bare(PCF);
  assign PA2D = (&PCD[5:1]) ? F2D.Adr : F1D.Adr + 56'd2;
  pmp_perm #(P) pmpd1(.Adr(F1D.Adr[55:6]),  .Priv(DutCSR.Priv), .Cfg(DutCSR.PmpCfg), .Addr(PmpNow), .X(XokD), .W(), .R());
  pmp_perm #(P) pmpd2(.Adr(PA2D[55:6]), .Priv(DutCSR.Priv), .Cfg(DutCSR.PmpCfg), .Addr(PmpNow), .X(XokD2), .W(), .R());
  pmp_perm #(P) pmpf(.Adr(F1F.Adr[55:6]),   .Priv(DutCSR.Priv), .Cfg(DutCSR.PmpCfg), .Addr(PmpNow), .X(XokF), .W(), .R());
  assign FaultD      = ~(Executable(F1D) & XokD) | RawD[1:0] == 2'b11 & (&PCD[5:1]) & ~(Executable(F2D) & XokD2);
  assign OlderStoreA = SpecStale | ValidM & StoreAM;
  always_comb if (~reset & ValidD) begin
    if (SeqD & ~(ValidM & RefetchM)) begin    // a FENCE or CSR write in M flushes D, even while D is stalled
      inv_faultD: assert (BadD == FaultD & (~FaultD | dut.ifu.Spill.SelSpillD == (Executable(F1D) & XokD) & PageD == (Executable(F1D) & XokD ? F2D.PageFault : F1D.PageFault)));
      inv_rawD:   assert (OlderStoreA | FaultD | Fetched(F1D.Adr, PA2D, RawD, A, SpecMem));
      inv_compD:  assert (dut.ifu.genblk11.CompressedD == (RawD[1:0] != 2'b11));
    end
    if (SeqD) inv_pcD: assert (PCD == (ValidE ? NextPCE : PCFromM));
    inv_alignD: assert (~PCD[0]);
  end

  // fetch
  always_comb if (~reset) begin
    inv_pcF0: assert (~PCF[0]);
    if (SpillF) begin
      inv_spill: assert (Executable(F1F) & XokF & (&PCF[5:1]) & dut.ifu.Spill.spill.PCPlus2F == PCF + 64'd2);
      inv_half:  assert (dut.ifu.Spill.spill.InstrFirstHalfF[1:0] == 2'b11);
      inv_fhalf: assert (OlderStoreA | F1F.Adr[55:3] != A | dut.ifu.Spill.spill.InstrFirstHalfF == SpecMem[63:48]);
    end
    if (~ValidD & OKE) inv_pcF: assert (PCF == PCFromM);
  end

  ///////////////////////////////////////////
  // Reachability: the theorem is not vacuous
  ///////////////////////////////////////////
  ///////////////////////////////////////////
  // Page-table walks, after lsu_walk.sv and ifu_walk.sv of the MMU's proof
  ///////////////////////////////////////////
  `define LS   dut.lsu
  `define ALN  dut.lsu.zicclsm_align.align
  localparam logic [3:0] FIRSTLEVEL = 4'd8;                                                       // L4_ADR
  logic WalkAccess, DataWalk, FetchWalk, HeldF, MissF, FlushDQ, StallFQ, StallDQ2, StallEQ2, StallMQ2, MemM, InFlightD, InFlightI, CanonF, CanonPC, CanonM;
  logic DataFaultDelay, InstrFaultDelay;
  logic [97:0] LookupM;
  function automatic logic Canonical(input logic [3:0] Mode, input logic [63:0] Adr);
    Canonical = Mode == 4'd8 ? Adr[63:39] == {25{Adr[38]}} : Mode == 4'd9 ? Adr[63:48] == {16{Adr[47]}} : Adr[63:57] == {7{Adr[56]}};
  endfunction
  assign WalkAccess = WalkRead | WalkWrite;
  assign DataWalk   = `WLK.DTLBWalkPending;
  assign FetchWalk  = `WLK.ITLBWalkPending;
  assign HeldF      = dut.ifu.immu.ITLBWalkFaultHeldF != 2'b00;
  assign MissF      = dut.ifu.ITLBMissOrUpdateRawF;
  assign MemM       = dut.MemRWM != 2'b00 | dut.CMOpM != 4'b0;
  assign InFlightD  = DState != ACCESS | LBus != ADR;
  assign InFlightI  = IState != ACCESS | IBus != ADR;
  assign CanonF     = Canonical(DutCSR.Satp[63:60], dut.PCSpillF);
  assign CanonPC    = Canonical(DutCSR.Satp[63:60], PCF);
  assign CanonM     = Canonical(DutCSR.Satp[63:60], `LS.IEUAdrExtM[63:0]);
  assign LookupM    = {`LS.SATP_REGW[63:44], `LS.STATUS_MXR, `LS.STATUS_SUM, `LS.ENVCFG_PBMTE, `LS.ENVCFG_ADUE, DataPriv, dut.MemRWM, dut.CMOpM, 2'b00, `LS.IEUAdrExtM[63:0]};
  assign DataFaultDelay  = |{`WLK.HPTWLoadAccessFaultDelay, `WLK.HPTWStoreAmoAccessFaultDelay, `WLK.HPTWLoadPageFaultDelay, `WLK.HPTWStoreAmoPageFaultDelay};
  assign InstrFaultDelay = `WLK.HPTWInstrAccessFaultDelay | `WLK.HPTWInstrPageFaultDelay;
  always_ff @(posedge clk) begin
    {FlushDQ, StallFQ, StallDQ2, StallEQ2, StallMQ2} <= {~reset & dut.FlushD, ~reset & dut.StallF, ~reset & dut.StallD, ~reset & dut.StallE, ~reset & dut.StallM};
    FenceWalked <= ~reset & dut.StallM & dut.FlushDCacheM & (FenceWalked | `LS.ITLBWriteF | `LS.HPTWInstrAccessFaultF | `LS.HPTWInstrPageFaultF);
  end
  always_comb if (~reset) begin
    // the walker
    winv_state:  assert (Walker <= WALKFAULT);
    if (Walking & Walker != WALKFAULT) winv_which: assert (DataWalk | FetchWalk);
    if (~Walking) winv_none: assert (~DataWalk & ~FetchWalk);
    winv_stallmq: assert (dut.ifu.immu.StallMQ == StallMQ2);
    if (Walking)  winv_stall: assert (StallMQ2);
    if (Walking & DataWalk)  winv_data:  assert (DataOn & ValidM & MemM & ~Done & CanonM);
    if (Walking & FetchWalk) winv_fetch: assert (FetchOn & (MissF | dut.FlushD) & CanonF);
    if (~Walking | Walker == FIRSTLEVEL) winv_pte: assert (dut.lsu.PTE == '0);
    if (Walker == UPDATE_PTE) winv_update: assert (dut.lsu.PTE[0] & (|dut.lsu.PTE[3:1]));
    if (Walker == WALKFAULT)  winv_faultreg: assert (FetchWalk & ~DataWalk ? ~DataFaultDelay & InstrFaultDelay : DataFaultDelay & ~InstrFaultDelay);
    if (Walking)              winv_noearly:  assert (~(ValidM & EarlyM));                         // L5: an instruction with an exception of its own never walks
    if (WalkPend)             winv_pend:     assert (ValidM & (Done | AlSpill & AtLoM));
    if (AlSpill)              winv_half:     assert (HalfM.Adr[11:0] == `LS.IEUAdrM[11:0]);
    if (Walking & DataFaultDelay) winv_late: assert (ValidM & MemM & ~Done & DataOn & (Walker == WALKFAULT | ~DataWalk & FetchWalk & Walker == `WLK.InitialWalkerState & `TLBD.Filled & ~`TLBD.Kept) &
      (dut.MemRWM == 2'b10 ? ~`WLK.HPTWStoreAmoAccessFaultDelay & ~`WLK.HPTWStoreAmoPageFaultDelay : ~`WLK.HPTWLoadAccessFaultDelay & ~`WLK.HPTWLoadPageFaultDelay));
    if (~(Walker inside {WALKFAULT, WALKIDLE})) winv_acc: assert ({`WLK.HPTWLoadAccessFaultDelay, `WLK.HPTWStoreAmoAccessFaultDelay, `WLK.HPTWInstrAccessFaultDelay} == '0);
    if (~(Walker inside {WALKFAULT, WALKIDLE})) winv_page: assert (~InstrFaultDelay & (Walker == `WLK.InitialWalkerState & dut.lsu.PTE == '0 | ~DataFaultDelay));
    if (WalkRead) winv_save: assert (`WLK.hptwwrites.HPTWWriteAdr == `LS.IHAdrM[55:0]);
    if (Walking & ~WalkRead & Walker != WALKFAULT & dut.FlushDCacheM & dut.lsu.PTE != 0) winv_never: assert (~(`WLK.hptwwrites.HPTWWriteAdr >= 56'h02000000 & `WLK.hptwwrites.HPTWWriteAdr <= 56'h0200FFFF));
    // the data cache and the bus
    if (~Walking & InFlightD) winv_owner: assert (MemM | dut.FlushDCacheM);
    if (~Walking & InFlightD & ~Done) winv_good: assert (~`LS.SelfFaultM & ~MissM);
    if (Walking & DState inside {FETCH, WRITEBACK, WRITE_LINE}) winv_dmem: assert (WalkAccess & `LS.CacheableM & ~WalkBad);
    if (DState inside {FLUSH, FLUSH_WRITEBACK}) winv_dflush: assert (~Walking & dut.FlushDCacheM & (~Done | FenceWalked));
    if (Walking & LBus == DATA) winv_lmem: assert (WalkAccess & ~`LS.CacheableM & ~WalkBad);
    if (WalkAccess & LBus inside {DATA, MEM3}) winv_uncached: assert (~`LS.CacheableM);
    if (Walking & InFlightD & ~WalkAccess) winv_tail: assert (dut.lsu.PTE == '0 & Done & (DState == SETUP) != (LBus == MEM3) & DState inside {ACCESS, SETUP} & LBus inside {ADR, MEM3});
    if (Walking & (DState == SETUP | LBus == MEM3)) winv_end: assert (~WalkAccess | ~WalkBad);
    winv_asked: assert (~dut.lsu.bus.dcache.dcache.Asked);
    if (WalkRead) winv_stays0: assert (`ENVD.SelHPTWQ & `ENVD.SameSet & ~`ENVD.FlushCacheQ & ~`ENVD.ResetQ);
    if (WalkAccess & InFlightD) winv_stays: assert (`ENVD.SelHPTWQ & `ENVD.SameSet & ~`ENVD.FlushCacheQ);
    if (WalkWrite & DState == SETUP & WalkAtA) winv_merged: assert (DVal == dut.lsu.PTE);
    if (Done) winv_held: assert (StallMQ2 & (Walking | ~`LS.SelfFaultM & ~MissM));
    if (Done & dut.FlushDCacheM) winv_fencedone: assert (Walking | DState == SETUP | FenceWalked);
    if (FenceWalked) winv_fencewalked: assert (ValidM & dut.FlushDCacheM & StallMQ2 & ~FetchWalk & ~SpillF & FetchOn & CanonF &
      (HeldF | `TLBI.Filled & `TLBI.FillVPN == dut.PCSpillF[56:12] & `TLBI.FillASID == `LS.SATP_REGW[59:44] & ~MissF));
    // the answer of the data TLB for the access in M
    if (Done & DataOn & MemM) winv_kept: assert (`TLBD.Kept & `TLBD.KeptInputs == LookupM & `TLBD.KeptAnswer[60:58] == 3'b000 & CanonM);
    if (Walking & KeptM & DataOn & MemM) winv_keep2: assert (`TLBD.Kept & `TLBD.KeptInputs == LookupM & `TLBD.KeptAnswer[60] == 1'b0 & `TLBD.KeptAnswer[58] == 1'b0 & `TLBD.KeptAnswer[55:12] == KeepM.Adr[55:12]);
    if (Walking & MemM) winv_keep3: assert (KeepM.Adr[11:0] == `LS.IEUAdrExtM[11:0] & (DataOn | KeptM & KeepM.Adr == `LS.IEUAdrExtM[55:0]));
    if (Walking & DataWalk)  winv_missed: assert (~KeptM & `TLBD.Kept & (|{`TLBD.KeptAnswer[60], `TLBD.KeptAnswer[58]}) & `TLBD.KeptInputs == LookupM);
    // the fetch: a fault of the walker stays with it, and nothing starts for it
    if (FlushDQ & StallFQ) winv_flushes: assert (dut.FlushD);
    winv_stalls: assert (ResetQ | StallFQ == StallDQ2 & (StallDQ2 | ~StallEQ2) & (StallEQ2 | ~StallMQ2));
    if (HeldF) winv_heldf: assert (StallFQ & ~FetchWalk & FetchOn & CanonF & (MissF | dut.FlushD));
    if (SpillF & FetchOn) winv_halfadr: assert (HalfF.Adr[11:0] == PCF[11:0]);
    // a trap that waits for ExternalStall goes away only in the named cases Withdrawn and LostFault
    inv_rules:   assert (RuleEmptyD == mixd.Empty & RuleEmptyI == mixi.Empty & (RuleEmptyD | RuleModeD == mixd.FillMode) & (RuleEmptyI | RuleModeI == mixi.FillMode));
    // a translation keeps the offset in the page, for both lines of an instruction or access that crosses a line
    if (FetchOn & ValidD & ~DeadD & (&PCD[5:1]) & RawD[1:0] == 2'b11 & ~BadD) winv_offD2: assert (T2D.Adr[11:0] == PCD[11:0] + 12'd2);
    if (DeadD) winv_dead: assert (dut.hzu.FlushDCause & (dut.hzu.FlushECause | dut.hzu.StallECause));
    if (FetchOn & ValidE & (&PCE[5:1]) & RawE[1:0] == 2'b11 & ~BadE) winv_offE2: assert (T2E.Adr[11:0] == PCE[11:0] + 12'd2);
    if (FetchOn & ValidM & (&PCM[5:1]) & RawM[1:0] == 2'b11 & ~BadM) winv_offM2: assert (T2M.Adr[11:0] == PCM[11:0] + 12'd2);
    if (Commit & DutCSR.Satp[63:60] != 4'd0 & dut.PrivilegeModeW != P.M_MODE & (&SpecPC[5:1]) & RawM[1:0] == 2'b11 & ~FaultM) thm_offsetf2: assert (T2M.Adr[11:0] == SpecPC[11:0] + 12'd2);
    if (Commit & DataOn & MemM & ~TrapM & AlSpill) thm_offset2: assert (D2M.Adr[11:0] == {MemAdrM[11:6] + 6'd1, 6'b0});
    if (FetchOn & ValidD & ~T1D.PageFault & ~T1D.WalkFault) winv_offD: assert (T1D.Adr[11:0] == PCD[11:0]);
    if (FetchOn & ValidE & ~T1E.PageFault & ~T1E.WalkFault) winv_offE: assert (T1E.Adr[11:0] == PCE[11:0]);
    if (FetchOn & ValidM & ~T1M.PageFault & ~T1M.WalkFault) winv_offM: assert (T1M.Adr[11:0] == PCM[11:0]);
    if (Commit & DataOn & MemM & ~TrapM) thm_offset: assert (D1M.Adr[11:0] == MemAdrM[11:0]);
    if (Commit & DutCSR.Satp[63:60] != 4'd0 & dut.PrivilegeModeW != P.M_MODE & ~T1M.PageFault & ~T1M.WalkFault) thm_offsetf: assert (T1M.Adr[11:0] == SpecPC[11:0]);
    if (TrapWaitsQ) thm_dropped: assert (dut.TrapM);
    // Each cycle that the proofs of the MMU exclude is one that this proof excludes too: their own conditions, word for word, cannot come in a run that has not stopped
    thm_exmoves: assert (~(FetchWalk & ~dut.FlushD & ~dut.ifu.ITLBMissOrUpdateRawF));
    thm_exspill: assert (~(dut.FlushM & dut.StallM & (`ALN.SelSpillM | `ALN.ValidSpillM)));
    thm_exwfi:   assert (~(Walking & dut.priv.priv.pmd.TWTimeoutM));
    if (SpillF) winv_spillf: assert (StallFQ & ~FlushDQ & (~FetchOn | CanonPC));
    if (((dut.priv.priv.RetM | dut.CSRWriteFenceM) & StallMQ2) | (dut.BPWrongE & StallEQ2)) winv_pending: assert (FlushDQ);
    if ((HeldF | FetchWalk) & (~dut.FlushD | dut.FlushDCacheM & ~FenceWalked & StallMQ2)) winv_iquiet: assert (~InFlightI);
    if (InFlightI & FlushDQ) winv_iflushed: assert (IState == SETUP & IBus == ADR & StallFQ);
    if (dut.CommittedF) winv_icommit: assert (~dut.FlushD);
    // a privileged instruction writes no register, so nothing in D waits for it, and F moves when it enters M.  So SINVAL.VMA finds no finished line in the instruction cache
    if (dut.ieu.c.PrivilegedE) winv_privE: assert (ValidE & dut.ieu.c.ResultSrcE == 3'd0 & dut.MemRWE == 0 & ~dut.ieu.c.CSRReadE & ~dut.ieu.c.MDUE & ~dut.IntDivE);
    if (dut.PrivilegedM & ~StallMQ2) winv_privM: assert (~StallFQ);
    if (InFlightI) winv_istall: assert (StallFQ);
    if (InFlightI & (~dut.FlushD | dut.FlushDCacheM)) winv_ifill: assert (~MissF & ~HeldF & ~dut.ifu.InstrPageFaultRawF & ~dut.ifu.InstrAccessFaultRawF & `ENVI.FillLine == dut.ifu.PCPF[55:6] &
      (~FetchOn | `TLBI.Kept & `TLBI.KeptInputs == `TLBI.Inputs));
    if (IState == ACCESS & ~(FlushDQ & StallFQ)) winv_iset: assert (`ENVI.SetRead == dut.PCSpillF[11:6]);
  end

  ///////////////////////////////////////////
  // Progress: an instruction retires or traps within a bounded number of cycles
  ///////////////////////////////////////////
  // Waited counts the cycles since the last one retired in which the bus is ready, ExternalStall is low and the specification has no WFI that waits.
  // Rank bounds the counted cycles that are left, and falls in each.  No other wait is left out, and Go uses no stall signal of the RTL.
  // One walk takes at most WALK cycles: LEVEL for each of five levels, and UPDATE for the leaf and the write of its A and D bits
  localparam int LINE = 15, IMAX = 38, DMAX = 72, DIVMAX = 13, NORMAL = 3*IMAX + DMAX + 2*DIVMAX + 40, FENCEMAX = 3200, LEVEL = 33, UPDATE = 36, WALK = 5*LEVEL + UPDATE + 3;
  logic        Waits, Go, FetchDone, TokD, TokE, TokM;
  logic [13:0] Waited, Rank, Limit, CostI, CostD, CostStage, CostDiv, CostArb, CostWalk, CostAccess, CostAgain, WalkI, WalkD;
  logic        FetchMay, DataMay, DataFilled, FilledUpdate;
  logic [1:0]  FetchWalks, DataWalks;
  logic [2:0]  IBeat, DBeat;
  // the one instruction that may wait: the specification has a WFI in M, no interrupt ends its wait, and its time limit is not over
  assign Waits = ValidM & WfiM & ~FaultM & ~IntPendingM & ~(WfiLimitM & WaitCycles[P.WFI_TIMEOUT_BIT]);
  // TokD, TokE, TokM: the stage holds an instruction for which the IFU has finished a fetch.  A token moves on, retires or is flushed, and is never copied
  assign FetchDone = ~dut.StallF & ~dut.FlushD & ~dut.IFUStallF;
  always_ff @(posedge clk) begin
    TokD <= ~reset & (dut.StallD ? TokD : FetchDone);
    TokE <= ~reset & (dut.StallE ? TokE : TokD & ~dut.StallD & ~dut.FlushE);
    TokM <= ~reset & (dut.StallM ? TokM & ~Commit : TokE & ~dut.StallE & ~dut.FlushM);
  end
  logic [13:0] RoomQ;                                                // Limit - Rank in the last cycle, and 1 more if that counted
  logic        RoomValid;
  always_ff @(posedge clk) begin
    RoomQ     <= Limit - Rank + {13'b0, Go};
    RoomValid <= ~reset & ~Commit;
  end
  assign Go     = HREADY & ~ExternalStall & ~Waits;
  always_ff @(posedge clk)
    if (reset | Commit) Waited <= '0;
    else                Waited <= Waited + {13'b0, Go};
  assign IBeat = `IBI.BeatCountDelayed;
  assign DBeat = `DBI.BeatCountDelayed;
  // cycles until the cache has read or written the line that it works on
  function automatic logic [13:0] LineCost(input logic [3:0] State, input logic [2:0] Bus, Beat);
    case (State)
      ACCESS:     LineCost = 14'd31;
      WRITEBACK:  LineCost = 14'd16 + (Bus == CWRITE ? 14'd8 - Beat : 14'd11);
      FETCH:      LineCost = 14'd3 + (Bus == CFETCH ? 14'd8 - Beat : 14'd11);
      WRITE_LINE: LineCost = 14'd2;
      default:    LineCost = 14'd1;
    endcase
  endfunction
  // fetch: nothing waits for it while D is flushed; the second half of an instruction may be in another line
  assign CostI = dut.hzu.FlushDCause ? 14'd0 : (IState == ACCESS ? 14'd16 : IState == FETCH & IBus == ADR ? 14'd14 : LineCost(IState, IBus, IBeat)) + (SpillF ? 14'd0 : 14'd18);
  // the arbiter keeps the LSU off the bus for one cycle after a request of the IFU, and needs one to leave ARBITRATE (1)
  assign CostArb = dut.ebu.ebu.ebufsmarb.CurrState == 1'b1 ? 14'd2 : {13'b0, dut.ebu.ebu.ebufsmarb.IFUReqDelay};
  // A walk for the fetch behind FENCE.I makes the core flush the data cache once more.  FenceWalked: that walk is over
  assign CostAgain = FetchOn & ~FenceWalked ? 14'd3076 : 14'd0;
  always_comb
    if (~ValidM)                                        CostD = '0;
    else if (FenceIM)
      if (Walking)                                      CostD = 14'd3076;
      else
        case (DState)
          ACCESS:          CostD = CostAgain + 14'd3075;
          FLUSH:           CostD = CostAgain + 14'd2 + 14'd12 * (14'd256 - dut.lsu.bus.dcache.dcache.FlushCount);
          FLUSH_WRITEBACK: CostD = CostAgain + 14'd2 + 14'd12 * (14'd255 - dut.lsu.bus.dcache.dcache.FlushCount) + (LBus == CWRITE ? 14'd8 - DBeat : 14'd11);
          default:         CostD = CostAgain + 14'd1;
        endcase
    else if (Done)                                      CostD = '0;
    else if (Walking)                                   CostD = 14'd31 + (AlSpill ? 14'd0 : 14'd32);
    else if (LBus inside {DATA, MEM3})                  CostD = LBus == DATA ? 14'd2 : 14'd1;
    else CostD = LineCost(DState, LBus, DBeat) + (AlSpill ? 14'd0 : 14'd32);
  assign CostDiv = DivState == 2'd0 ? 14'd12 : DivState == 2'd1 ? 14'd11 - dut.fpu.fpu.step : 14'd1;
  // an advance of the pipeline without retirement brings a new fetch, and in the end the access in M
  assign CostStage = ValidM ? 14'd0 : ValidE ? 14'(DMAX + IMAX) + CostDiv + WalkD + WalkI : ValidD ? 14'(DMAX + 2*IMAX + DIVMAX) + WalkD + 14'd2*WalkI : 14'(DMAX + 3*IMAX + DIVMAX) + WalkD + 14'd3*WalkI;
  // The walk that runs, by the state of the walker: 0 to 9 are L0_ADR, L0_RD, L1_ADR, ..., L4_RD.  A walk for the fetch follows the one for the access in M
  assign CostAccess = LBus == DATA ? 14'd2 : LBus == MEM3 ? 14'd1 : LineCost(DState, LBus, DBeat);
  always_comb begin
    if (Walker < LEAF)             CostWalk = 14'(LEVEL) * Walker[3:1] + 14'(UPDATE) + (Walker[0] ? CostAccess : 14'(LEVEL));
    else if (Walker == LEAF)       CostWalk = `WLK.HPTWUpdateDA ? 14'(UPDATE) : 14'd2;
    else if (Walker == UPDATE_PTE) CostWalk = 14'd2 + CostAccess;
    else if (Walker == WALKFAULT)  CostWalk = 14'd1;
    else                           CostWalk = 14'd0;
    if (DataWalk & FetchWalk)      CostWalk = CostWalk + 14'(WALK);
  end
  // Walks that may still start: one for each half of the access in M that has none yet; for the fetch one for each half, and one more when a flush takes it back to the first
  assign FetchMay   = FetchOn & ~HeldF & MissF & ~FetchWalk;
  assign FetchWalks = {1'b0, FetchMay} + (~FetchOn ? 2'd0 : dut.hzu.FlushDCause ? {1'b0, SpillF} : 2'd1 + {1'b0, ~SpillF});
  assign DataMay    = Walking ? ~DataWalk & ~DataFilled & ~KeptM & ~DataFaultDelay : MissM;
  assign DataWalks  = ValidM & MemM & ~Done & DataOn ? {1'b0, DataMay} + {1'b0, ~AlSpill} : 2'd0;
  assign WalkI      = FetchOn ? 14'(3*WALK) : 14'd0;                 // for each fetch still to come
  assign WalkD      = DataOn ? 14'(2*WALK) : 14'd0;
  // DataFilled: the walk for this half of the access in M has written its entry.  FilledUpdate: that entry would have to set A or D
  always_ff @(posedge clk) DataFilled <= ~reset & dut.StallM & ~dut.lsu.zicclsm_align.align.SpillSaveM & (DataFilled | dut.lsu.DTLBWriteM);
  tlb_leaf #(P, 0) filled(.PTE(`TLBD.FillPTE), .PageType(`TLBD.FillType), .VAdr(`LS.IEUAdrExtM[63:0]), .STATUS_MXR(`LS.STATUS_MXR), .STATUS_SUM(`LS.STATUS_SUM), .ENVCFG_PBMTE(`LS.ENVCFG_PBMTE),
    .ENVCFG_ADUE(`LS.ENVCFG_ADUE), .EffectivePrivilegeModeW(DataPriv), .ReadAccess(dut.MemRWM[1]), .WriteAccess(dut.MemRWM[0]), .CMOpM(dut.CMOpM), .PageFault(), .UpdateDA(FilledUpdate), .PBMemoryType(), .PAdr());
  // a trap that waits for ExternalStall is taken as soon as that is low: the run stops if it goes away (Withdrawn, LostFault)
  assign Rank  = dut.TrapM ? 14'd0 : CostI + CostD + CostStage + CostArb + CostWalk + 14'(WALK)*FetchWalks + 14'(WALK)*DataWalks;
  // with translation off 252, and 3452 while a FENCE.I is in M
  assign Limit = 14'(NORMAL) + WalkD + 14'd4*WalkI + (ValidM & FenceIM ? 14'(FENCEMAX) + (FetchOn ? 14'(FENCEMAX) : 14'd0) : 14'd0);
  always_comb if (~reset) begin
    if (DivState == 2'd1) inv_step: assert (dut.fpu.fpu.step >= 5'd1 & dut.fpu.fpu.step <= 5'(P.FPDUR));
    if (IBus == CFETCH) inv_arb: assert (dut.ebu.ebu.ebufsmarb.CurrState == 1'b1 ? IBeat == 3'd0 : dut.ebu.ebu.ebufsmarb.IFUReqDelay | IBeat == 3'd7);
    if (dut.ebu.ebu.ebufsmarb.CurrState == 1'b1) inv_saved: assert (dut.ebu.ebu.IFUInput.HTRANSSave != 2'b00);
    // both bursts at once only while the arbiter holds the IFU at its first beat
    if (IBus == CFETCH & LBus inside {CFETCH, CWRITE} & DBeat != 3'd7) inv_excl: assert (dut.ebu.ebu.ebufsmarb.CurrState == 1'b1);
    inv_ibeats: assert (`IBI.BeatCount == (IBus == CFETCH ? IBeat + 3'd1 : 3'd0) & (IBus == CFETCH | IBeat == 3'd0));
    inv_dbeats: assert (`DBI.BeatCount == (LBus inside {CFETCH, CWRITE} ? DBeat + 3'd1 : 3'd0) & (LBus inside {CFETCH, CWRITE} | DBeat == 3'd0));
    // LostFault and Withdrawn need ExternalStall: without it a trap in M is taken at once
    if (dut.TrapM & dut.StallM) thm_trapwaits: assert (ExternalStall);
    inv_rank:     assert ({1'b0, Waited} + {1'b0, Rank} <= {1'b0, Limit});
    thm_progress: assert (Waited <= Limit);
    // The pipeline waits for an interrupt exactly where the specification lets it, and not at a bubble.  The bits of a faulted fetch may look like WFI while it traps: Go counts that
    if (~ValidM | ~FaultM) thm_waits: assert (dut.priv.priv.WaitM == Waits);
    // each retirement or trap uses up one finished fetch, so Waited cannot be cleared by a bubble or twice by one instruction
    inv_tokens:   assert ((~ValidD | TokD) & (~ValidE | TokE) & (~ValidM | TokM));
    if (Commit) thm_commit: assert (TokM & PCM == SpecPC);
    // with satp.MODE = Bare there is no walk, and the bounds are 252, and 3452 while a FENCE.I is in M
    if (DutCSR.Satp[63:60] == 4'd0) thm_bare: assert (Waited <= 14'(NORMAL) + (ValidM & FenceIM ? 14'(FENCEMAX) : 14'd0));
    // the rank falls: Limit - Rank grows in each counted cycle and never shrinks, until an instruction retires
    if (RoomValid) thm_falls: assert ({1'b0, Rank} + {1'b0, RoomQ} <= {1'b0, Limit});
    // the entry that the walk for the access in M has written answers its next lookup without another walk
    if (DataFilled) inv_filledm: assert (StallMQ2 & (Done | ValidM & MemM & DataOn & CanonM & ~DataWalk & (Walking | ~MissM)));
    if (DataFilled & ~Done & Walking) inv_filled2: assert (KeptM | `TLBD.Filled & `TLBD.FillVPN == `LS.IEUAdrExtM[56:12] & `TLBD.FillASID == `LS.SATP_REGW[59:44] & ~`TLBD.Kept & ~FilledUpdate);
    inv_filled3: assert (~(`TLBD.Filled & `TLBD.Emptied) & ~(`TLBI.Filled & `TLBI.Emptied));
    if (WalkAccess & DState == SETUP) inv_walksetup: assert (`LS.CacheableM);
    if (Walker == UPDATE_PTE) inv_updated: assert (dut.lsu.PTE[6] & (dut.lsu.PTE[7] | ~`WLK.hptwwrites.SetDirty));
  end

`include "covers.svh"
`include "translation.svh"
endmodule

// a TLB is used in another paging mode than that of its last write
module mode_mix import cvw::*; #(parameter cvw_t P) (
  input  logic       clk, reset,
  input  logic [3:0] Mode,
  input  logic [1:0] Priv,       // effective privilege: machine mode translates nothing
  input  logic       Write, FlushAll,
  output logic       Mix
);
  logic [3:0] FillMode;
  logic       Empty;
  always_ff @(posedge clk)
    if (reset | FlushAll) Empty <= 1'b1;
    else if (Write)       {Empty, FillMode} <= {1'b0, Mode};
  assign Mix = ~reset & ~Empty & Mode != 4'd0 & Mode != FillMode & (Priv != P.M_MODE | Write);
endmodule
