///////////////////////////////////////////
// lsu_walk.sv
//
// Purpose: Prove that lsu.sv gives the page-table walker the entries that memory holds, and that a walk keeps the rules of the data cache and the bus
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////


// Real: lsu.sv, hptw.sv, mmu.sv, pmachecker.sv, hazard.sv, cachefsm.sv, ahbcacheinterface.sv.  Models: the arrays of the cache
// (../cache/cache_model.sv), the TLB (tlb_on_model.sv) and the PMP checker (pmp_any.sv).  Any instruction may be in E, with any address.

`include "config.vh"
import cvw::*;
`include "parameter-defs.vh"

`define DBI dut.bus.dcache.ahbcacheinterface
`define DC  dut.bus.dcache.dcache
`define TLB dut.dmmu.dmmu.tlb.tlb
`define PMP dut.dmmu.dmmu.pmp.pmpchecker

module lsu_walk (
  input logic              clk, reset,
  // the instruction in E
  input logic [1:0]        MemRWE, AtomicE,
  input logic [2:0]        Funct3E,
  input logic [6:0]        Funct7E,
  input logic [3:0]        CMOpE,
  input logic              FlushDCacheE, FpLoadStoreE,
  input logic [P.XLEN-1:0] IEUAdrE, WriteDataE,
  input logic [P.FLEN-1:0] FWriteDataE,
  // the rest of the pipeline
  input logic              BPWrongE, CSRWriteFenceM, RetM, sfencevmaM, sfencevmaAllM, BPRedirectD, StructuralStallD, IFUStallF, FPUStallD, DivBusyE, FDivBusyE, WaitM,
  input logic              OtherExceptionM, WfiLimitM, AnyInterruptM, CommittedF, ITLBMissOrUpdateAF, ExternalStall, BigEndianM, LSUPrefetchM,
  input logic [P.XLEN-1:0] PCSpillF, SATP_REGW,
  input logic [1:0]        PrivilegeModeW, STATUS_MPP,
  input logic              STATUS_MXR, STATUS_SUM, STATUS_MPRV, ENVCFG_PBMTE, ENVCFG_ADUE,
  input logic [7:0]        PmpVersion,                 // stands for the contents of the PMP registers
  input logic [P.XLEN-1:0] HRDATA,
  input logic              LSUHREADY, IFUHREADY, HREADY, FetchBusy,
  input logic [P.PA_BITS-1:3] AnyA
);
  logic                    Started = 1'b0, ResetQ = 1'b0;
  logic [P.PA_BITS-1:3]    A;                          // the tracked doubleword of memory, any one
  always_ff @(posedge clk) begin
    if (~Started) A <= AnyA;
    {Started, ResetQ} <= {1'b1, reset};
  end

  logic                    StallF, StallD, StallE, StallM, StallW, FlushD, FlushE, FlushM, FlushW, LSUStallM, TrapM, ExceptionM, MemOpM;
  logic [1:0]              MemRWM, AtomicM;
  logic [2:0]              Funct3M;
  logic [6:0]              Funct7M;
  logic [3:0]              CMOpM;
  logic                    FlushDCacheM, FpLoadStoreM;
  logic [P.XLEN-1:0]       IEUAdrM, WriteDataM, IEUAdrxTvalM, PTE, LSUHWDATA;
  logic [P.FLEN-1:0]       FWriteDataM;
  logic [P.LLEN-1:0]       ReadDataW;
  logic                    CommittedM, SquashSCW, DCacheMiss, DCacheAccess, DCacheStallM, LoadPageFaultM, StoreAmoPageFaultM, LoadMisalignedFaultM;
  logic                    LoadAccessFaultM, HPTWInstrAccessFaultF, HPTWInstrPageFaultF, StoreAmoMisalignedFaultM, StoreAmoAccessFaultM;
  logic [P.PA_BITS-1:0]    LSUHADDR;
  logic                    LSUHWRITE, ITLBWriteF, SelHPTW;
  logic [2:0]              LSUHSIZE, LSUHBURST, PageType;
  logic [1:0]              LSUHTRANS;
  logic [P.XLEN/8-1:0]     LSUHWSTRB;
  logic [7:0]              PMPCFG_ARRAY_REGW[P.PMP_ENTRIES-1:0];
  logic [P.PA_BITS-3:0]    PMPADDR_ARRAY_REGW[P.PMP_ENTRIES-1:0];
  for (genvar i = 0; i < P.PMP_ENTRIES; i++) begin : pmp
    assign PMPCFG_ARRAY_REGW[i]  = i == 0 ? PmpVersion : '0;
    assign PMPADDR_ARRAY_REGW[i] = '0;
  end

  flopenrc #(20) controlreg(clk, reset, FlushM, ~StallM, {MemRWE, AtomicE, Funct3E, Funct7E, CMOpE, FlushDCacheE, FpLoadStoreE},
                                                         {MemRWM, AtomicM, Funct3M, Funct7M, CMOpM, FlushDCacheM, FpLoadStoreM});
  flopen #(P.XLEN + P.FLEN) datareg(clk, ~StallM, {WriteDataE, FWriteDataE}, {WriteDataM, FWriteDataM});
  hazard hazard(.*);
  // trap.sv
  assign ExceptionM = OtherExceptionM | LoadMisalignedFaultM | StoreAmoMisalignedFaultM | LoadPageFaultM | StoreAmoPageFaultM | LoadAccessFaultM | StoreAmoAccessFaultM;
  assign TrapM      = (ExceptionM & ~CommittedF) | (AnyInterruptM & ~CommittedM & ~CommittedF);
  lsu #(P) dut(.*);

  ///////////////////////////////////////////
  // Requirements on the rest of the core
  ///////////////////////////////////////////
  logic                    Clint, StallMQ;             // the address is in the CLINT; M was stalled in the last cycle
  logic                    SelHPTWQ, Hold, OtherQ, FenceWalked, TrapWaits, IntQ, WalkFaultQ; // a walk is accepted or goes on; an exception waits
  logic [63:0]             LastPC;
  logic [3:0]              Kinds;
  assign MemOpM = (|MemRWM) | (|CMOpM);
  logic                    AliasNow, AliasEver = 1'b0, OtherStore = 1'b0;                          // OtherStore: an uncached store to another doubleword of the RAM
  assign AliasNow = LSUHTRANS[1] & LSUHWRITE & ~`DBI.Cacheable & LSUHADDR[P.PA_BITS-1:3] == A & ~reset;
  always_ff @(posedge clk) begin
    AliasEver  <= AliasEver | AliasNow;
    OtherStore <= ~reset & (OtherStore | LSUHTRANS[1] & LSUHWRITE & ~`DBI.Cacheable & LSUHADDR[31] & ~SelHPTW & LSUHADDR[P.PA_BITS-1:3] != A);
    IntQ       <= AnyInterruptM;
    WalkFaultQ <= SelHPTW & (LoadPageFaultM | StoreAmoPageFaultM | LoadAccessFaultM | StoreAmoAccessFaultM);
    Hold     <= ~reset & ~FlushW & dut.HPTWStall;
    SelHPTWQ <= SelHPTW;
  end
  // the decoder, the CSRs and traps: core_ctl.sv proves these rules for the RTL
  core_rules core(.*, .BPWrongE(1'b0), .Pmp(PmpVersion));
  core_op op(.*);
  assign {OtherQ, StallMQ} = {core.OtherQ, core.StallMQ};
  // the interface between the IFU, the walker and the LSU (walk_rules.sv).  StartWalkF: the walker accepts a request of the fetch
  logic                    StartWalkF, Busy, Walking, WalkFirst, WalkEnd, HPTWStall;
  assign StartWalkF = dut.hptw.hptw.StartWalk & dut.hptw.hptw.ITLBReq;
  assign HPTWStall  = dut.HPTWStall;
  walk_state  state(.*, .FenceM(FlushDCacheM));
  fetch_rules fetch(.*);
  logic [3:0]              FetchAge;
  logic [4:0]              Taken;
  logic                    LSUBusy;
  fetch_time  fetchtime(.*);
  bus_rules   bus(.*);
  pmp_rules #(0) pmpports(.reset, .ExecuteAccessF(`PMP.ExecuteAccessF), .WriteAccessM(`PMP.WriteAccessM), .ReadAccessM(`PMP.ReadAccessM), .CMOpM(`PMP.CMOpM));
  walker_rules #(0) walker(.*, .FenceM(FlushDCacheM));
  mode_rule t5(.clk, .reset, .TLBWrite(`TLB.TLBWrite), .TLBFlush(`TLB.TLBFlush), .TLBFlushAll(`TLB.TLBFlushAll), .SATP_MODE(`TLB.SATP_MODE),
    .EffectivePrivilegeModeW(`TLB.EffectivePrivilegeModeW), .Empty(), .FillMode());                         // tlb_on_model.sv needs T5
  tlb_rules #(0, 0) ports(.reset, .ReadAccess(`TLB.ReadAccess), .WriteAccess(`TLB.WriteAccess), .TLBWrite(`TLB.TLBWrite), .TLBFlush(`TLB.TLBFlush), .TLBFlushAll(`TLB.TLBFlushAll),
    .SATP_MODE(`TLB.SATP_MODE), .CMOpM(`TLB.CMOpM), .EffectivePrivilegeModeW(`TLB.EffectivePrivilegeModeW), .VAdr(`TLB.VAdr));
  hptw_rules #(0) hptw(.*, .InFault(dut.hptw.hptw.WalkerState == 13), .DTLBMissOrUpdateDAM(dut.DTLBMissOrUpdateDAM), .PreLSURWM(dut.PreLSURWM), .IEUAdrExtM(dut.IEUAdrExtM),
    .LSULoadAccessFaultM(dut.LSULoadAccessFaultM), .LSUStoreAmoAccessFaultM(dut.LSUStoreAmoAccessFaultM));
  always_comb begin
    first_reset: assume (reset | Started);
    if (ResetQ & Started) req_reset: assume (reset | dut.bus.dcache.dcache.env.ResetQQ);       // R1: two cycles or more
    // The IFU's promises are in fetch_rules.  A fetch that faulted keeps the bits that the I$ or the fetch buffer had, so it can look like a store:
    // its trap must come at once (req_first).  With ExternalStall FENCE.I can flush again after its one walk, which must not be taken away (req_once)
    // SpillLost, a known bug of align.sv: a trap in a split access while ExternalStall holds M.  The core proof excludes the same (rv64gc_refine.sv)
    req_spilllost: assume (~(FlushM & StallM & (dut.zicclsm_align.align.SelSpillM | dut.zicclsm_align.align.ValidSpillM)));
    // Alias: the first uncached store to the tracked doubleword.  cache_model.sv does not see it (AliasEver in ../cache/dcache_model.svh)
    if (AliasEver) req_alias: assume (1'b0);
    // WfiLimit, a named case of W3: the time limit of wfi (mstatus.TW) ends in the middle of a walk
    if (SelHPTW & WfiLimitM) req_wfilimit: assume (1'b0);
  end

  ///////////////////////////////////////////
  // The rules of the bus interface; cache_model.sv has those of the cache (req_*)
  ///////////////////////////////////////////
  // during FENCE.I the walker's update of an entry faults, for example in the boot ROM: an exception in U1, and flushed
  logic                    FlushedWrite;
  assign FlushedWrite = SelHPTW & dut.PreLSURWM[0] & FlushDCacheM & ~dut.CacheableM & (dut.LSULoadAccessFaultM | dut.LSUStoreAmoAccessFaultM);
  bus_env #(P.PA_BITS, 0) dbusenv(.clk, .reset, .Stall(`DBI.Stall), .Flush(`DBI.Flush), .CacheRequest((|`DC.CacheRW) | (|`DC.CMOpM) | `DC.FlushCache),
    .BusRW(`DBI.BusRW), .BusAtomic(`DBI.BusAtomic), .BusCMOZero(`DBI.BusCMOZero), .Cacheable(`DBI.Cacheable), .Size(`DBI.Size), .PAdr(`DBI.PAdr),
    .BusStall(`DBI.BusStall), .BusCommitted(`DBI.BusCommitted), .CacheHolds(1'b0), .SelHPTW);

  ///////////////////////////////////////////
  // Theorem
  ///////////////////////////////////////////
  localparam logic [3:0]   ACCESS = 0, FETCH = 1, WRITEBACK = 2, WRITE_LINE = 3, SETUP = 4;      // cachefsm.sv
  localparam logic [2:0]   ADR = 0, DATA = 1, MEM3 = 4, CFETCH = 5, CWRITE = 6;                  // buscachefsm.sv
  localparam logic [3:0]   LEAF = 10, IDLE = 11, UPDATE_PTE = 12, FAULT = 13;                    // hptw.sv
  logic [3:0]              Walker, DState;
  logic [2:0]              LBus;
  logic                    BusDone, ReadNow, WriteNow, Faults, WroteA, WriteNowQ, LastSFence, FenceFault;
  logic [63:0]             BusWord, WrittenA, LastVal;
  assign Walker   = dut.hptw.hptw.WalkerState;
  assign DState   = `DC.State;
  assign LBus     = `DBI.AHBBuscachefsm.CurrState;
  flush_rule #(0) burst(.reset, .Flush(`DBI.AHBBuscachefsm.Flush), .State(LBus));           // LSUFlushW: also the flushes of the walker and of a fault
  assign ReadNow  = SelHPTW & dut.PreLSURWM[1];
  assign WriteNow = SelHPTW & dut.PreLSURWM[0];
  assign Faults   = dut.LSULoadAccessFaultM | dut.LSUStoreAmoAccessFaultM;
  assign Clint    = dut.PAdrM >= 56'h02000000 & dut.PAdrM <= 56'h0200FFFF;
  always_ff @(posedge clk) begin
    if (LBus == DATA & LSUHREADY & ~LSUHWRITE) BusWord <= HRDATA;
    WroteA   <= ~reset & WriteNow & ~Faults & ~dut.DCacheBusStallM & dut.CacheableM & dut.PAdrM[55:3] == A;
    WrittenA <= PTE;
    WriteNowQ  <= WriteNow & dut.PAdrM[55:3] == A;
    LastVal    <= `DC.Val;
    LastSFence <= sfencevmaM;
    BusDone    <= ~reset & StallM & ~FlushM & (BusDone | ~SelHPTW & LBus == MEM3);
    FenceFault <= ~reset & StallF & (FenceFault | (FlushDCacheM & (HPTWInstrAccessFaultF | HPTWInstrPageFaultF)));
  end
  always_comb if (~reset) begin
    // the walker's accesses are not translated, and go where it wants
    if (ReadNow | WriteNow) thm_check: assert (dut.LSUAtomicM == 0 & dut.LSUCMOpM == 0 & dut.dmmu.dmmu.EffectivePrivilegeModeW inside {0, 1} & dut.dmmu.dmmu.PBMemoryType == 0);
    if (ReadNow | WriteNow) thm_padr: assert (dut.PAdrM == dut.IHAdrM[55:0] & dut.LSUSizeM == 3 & dut.PAdrM[2:0] == 0 & ~(LoadMisalignedFaultM | StoreAmoMisalignedFaultM));
    // A read that ends without a fault returns what memory holds: the cache's value, or the word from the bus
    if (ReadNow & ~Faults & ~dut.DCacheBusStallM) begin
      if (dut.CacheableM & dut.PAdrM[55:3] == A) thm_read:   assert (dut.ReadDataM == `DC.Val);
      if (~dut.CacheableM & ~FlushDCacheM)       thm_device: assert (dut.ReadDataM == BusWord & LBus == MEM3);
      // the walk during FENCE.I (cache contract): only the CLINT, and the cache is idle
      if (~dut.CacheableM)                       thm_clint:  assert (Clint & DState == ACCESS);
    end
    // the walker stores uncached only in the CLINT, which is never cached.  So its update of A or D is no alias of cacheable memory
    if (WriteNow & ~dut.CacheableM & ~Faults) thm_walkstore: assert (Clint);
    if (SelHPTW & FlushDCacheM) thm_fencei: assert (~WriteNow | dut.CacheableM | Faults | Clint);
    // the CLINT is never requested as cached
    if ((|`DC.CacheRW) & ~`DC.FlushStage & Clint) thm_nevercached: assert (1'b0);
    // an instruction with another fault never starts its access
    if (OtherExceptionM & (MemOpM | FlushDCacheM)) thm_noaccess: assert (DState == ACCESS & LBus == ADR & LSUHTRANS == 0 & `DC.FlushStage);
    // a trap that waits for ExternalStall goes away only if an interrupt is withdrawn, or after the fault of a data walk: Withdrawn and LostFault in ifu_walk.sv
    if (TrapWaits & ~TrapM) thm_dropped: assert (IntQ & ~AnyInterruptM | WalkFaultQ & MemOpM);
    // an uncached access, or an uncached cbo.zero, that has ended goes on the bus once, however long M is held
    if (BusDone & ~SelHPTW) thm_busonce: assert (LSUHTRANS == 0 & LBus inside {ADR, MEM3});
    if (FlushedWrite) thm_flushed: assert (`DBI.Flush & LBus == ADR & LSUHTRANS == 0 & `DC.CacheRW == 0);
    // Memory does not change during a walk, except by the walker's own write: all entries are read at one moment
    if (SelHPTW & SelHPTWQ & ~WriteNowQ) thm_frozen: assert (`DC.Val == LastVal);
    // A write that ends without a fault changes the entry, all of it
    if (WroteA) thm_write: assert (`DC.Val == WrittenA);
    // W1 of CONTRACT.md; what hptw_refine.sv requires is in hptw_rules
    if (Hold)   thm_hold:  assert (dut.HPTWStall | StallW | ~SelHPTW);
    if (dut.DTLBWriteM) thm_nosfence:  assert (~sfencevmaM);                                      // T2
    if (ITLBWriteF)     thm_nosfencei: assert (~(sfencevmaM & ~StallMQ));                         // T2, with the pulse that ifu.sv makes
    if (StallMQ)        thm_pulse:     assert (sfencevmaM == LastSFence);                         // every fence reaches the ITLB, in its first cycle
    // a fetch fault of a walk during FENCE.I is flushed: the fence is in M until the fetch leaves F, and FlushD is 1 then
    if (FenceFault)     thm_fencefault: assert (FlushDCacheM & FlushD);
  end
  // the pipeline holds the instruction, its address and the CSRs while a walk goes on (W1)
  logic [105:0]            Held, LastHeld;
  assign Held = {dut.IEUAdrExtM[63:0], MemRWM, CMOpM, AtomicM, Funct3M, FlushDCacheM, sfencevmaM, STATUS_MPRV, STATUS_MPP, PrivilegeModeW, STATUS_SUM, STATUS_MXR, 21'b0};
  always_ff @(posedge clk) LastHeld <= Held;
  always_comb if (~reset & Hold) thm_held: assert (Held == LastHeld);

  ///////////////////////////////////////////
  // Helper invariants
  ///////////////////////////////////////////
  localparam logic [3:0]   CFLUSH = 5, CFLUSHWB = 6;
  localparam logic [2:0]   AREAD = 2, AWRITE = 3;
  logic                    WalkFaultNow;
  assign WalkFaultNow = SelHPTW & (LoadPageFaultM | StoreAmoPageFaultM | LoadAccessFaultM | StoreAmoAccessFaultM) & ~CommittedF;
  logic                    InFlight, WalkAccess, Translating, DataWalk, FetchWalk, Spill, MissM, FaultM, CacheOpM, DataCanonical, DataFaultDelay, InstrFaultDelay;
  assign Translating = SATP_REGW[63:60] != 0 & (STATUS_MPRV ? STATUS_MPP : PrivilegeModeW) != 3;
  assign WalkAccess  = ReadNow | WriteNow;
  assign InFlight    = DState != ACCESS | LBus != ADR;
  assign DataWalk    = dut.hptw.hptw.DTLBWalkPending;
  assign FetchWalk   = dut.hptw.hptw.ITLBWalkPending;
  assign DataCanonical = SATP_REGW[63:60] == 8 ? dut.IEUAdrExtM[63:39] == {25{dut.IEUAdrExtM[38]}} : SATP_REGW[63:60] == 9 ? dut.IEUAdrExtM[63:48] == {16{dut.IEUAdrExtM[47]}} : dut.IEUAdrExtM[63:57] == {7{dut.IEUAdrExtM[56]}};
  assign Spill       = dut.zicclsm_align.align.SelSpillM;
  assign MissM       = dut.DTLBMissOrUpdateDAM;
  assign FaultM      = dut.SelfFaultM;
  assign DataFaultDelay = |{dut.hptw.hptw.HPTWLoadAccessFaultDelay, dut.hptw.hptw.HPTWStoreAmoAccessFaultDelay, dut.hptw.hptw.HPTWLoadPageFaultDelay, dut.hptw.hptw.HPTWStoreAmoPageFaultDelay};
  assign InstrFaultDelay = dut.hptw.hptw.HPTWInstrAccessFaultDelay | dut.hptw.hptw.HPTWInstrPageFaultDelay;
  assign CacheOpM    = (|`DC.CacheRW) | (|`DC.CMOpM) | `DC.FlushCache;

  // Who made the access in flight: the walker, or the instruction in M.  An access starts in a cycle in which nothing is in flight
  logic                    Owner, OwnerQ, OwnEndNow, OwnEnd, Own, DoneQ;
  assign Owner     = InFlight ? OwnerQ : SelHPTW;
  assign OwnEndNow = InFlight & ~Owner & ~dut.DCacheBusStallM & (MemOpM | FlushDCacheM);
  always_ff @(posedge clk) begin
    OwnerQ <= Owner;
    DoneQ  <= ~reset & dut.MemAccessDoneM;
    OwnEnd <= ~reset & OwnEndNow;                                              // in the last cycle, an access of the program was finished
    Own    <= ~reset & StallM & ~FlushW & (Own | OwnEndNow);                   // since this instruction came to M
  end

  // Time of a walk, from the cycle in which it is accepted (walk_rank.sv).  Both: a walk for M, and then one for the fetch
  // Waited counts the cycles in which the bus is ready for the LSU, and Cycles those in which it is ready at all (HREADY)
  assign LSUBusy = LBus != ADR | LSUHTRANS != 0;
  logic                    Accept, Ready, ReadyQ, Both, OnlyM;
  logic [8:0]              Cycles;
  logic [4:0]              TakenNow;                   // data phases of a fetch during the walk
  logic [8:0]              Rank, RankQ, Walk, Waited;
  assign Accept = dut.hptw.hptw.AcceptReq;
  assign Ready  = Walker == FAULT & CommittedF ? IFUHREADY : LSUHREADY;
  walk_rank rank(.Walker, .First(dut.hptw.hptw.InitialWalkerState), .DTLBWalkPending(DataWalk), .ITLBWalkPending(FetchWalk), .UpdateDA(dut.hptw.hptw.HPTWUpdateDA),
    .Valid(PTE[0]), .DState, .LBus, .Beat(`DBI.BeatCountDelayed), .CommittedF, .FetchAge, .Walk, .Rank);
  always_ff @(posedge clk) begin
    {RankQ, ReadyQ} <= {Rank, Ready};
    if (reset | FlushW | ~SelHPTW & ~Accept) {Waited, Cycles, TakenNow} <= '0;
    else begin
      Waited   <= (Accept ? 9'd0 : Waited) + 9'(Ready);
      Cycles   <= (Accept ? 9'd0 : Cycles) + 9'(HREADY);
      TakenNow <= (Accept ? 5'd0 : TakenNow) + 5'(FetchBusy & IFUHREADY);
    end
    if (Accept) {Both, OnlyM} <= {dut.hptw.hptw.DTLBReq & dut.hptw.hptw.ITLBReq, ~dut.hptw.hptw.ITLBReq};
  end

  // Walks for the instruction in M.  FaultLost: ExternalStall was 1 in the one cycle in which a data walk reported its fault (LostFault)
  logic                    FaultLost, DataFilled, FilledUpdate;
  logic [1:0]              DataWalks;
  always_ff @(posedge clk) begin
    if (reset | ~StallM) {FaultLost, DataFilled, DataWalks} <= '0;
    else begin
      FaultLost  <= FaultLost | WalkFaultNow;
      DataFilled <= ~dut.zicclsm_align.align.SpillSaveM & (DataFilled | dut.DTLBWriteM);
      if (Accept & dut.hptw.hptw.DTLBReq & ~FlushW & DataWalks != 3) DataWalks <= DataWalks + 2'd1;
    end
  end
  tlb_leaf #(P, 0) filled(.PTE(`TLB.FillPTE), .PageType(`TLB.FillType), .VAdr(dut.IEUAdrExtM[63:0]), .STATUS_MXR, .STATUS_SUM, .ENVCFG_PBMTE, .ENVCFG_ADUE,
    .EffectivePrivilegeModeW(STATUS_MPRV ? STATUS_MPP : PrivilegeModeW), .ReadAccess(MemRWM[1]), .WriteAccess(MemRWM[0]), .CMOpM, .PageFault(), .UpdateDA(FilledUpdate), .PBMemoryType(), .PAdr());
  always_comb if (~reset) begin
    // what tlb_refine.sv requires of a write into the DTLB (T1, T2)
    if (dut.DTLBWriteM) thm_dtlbwrite: assert (Translating & DataCanonical & ~`TLB.TLBFlush & `TLB.VAdr == dut.IEUAdrExtM[63:0]);
    // MemAccessDoneM says that the program's own access has finished.  An access of the walker never sets it
    if (dut.MemAccessDoneM & ~DoneQ) thm_doneset: assert (OwnEnd);
    if (dut.MemAccessDoneM)          thm_done:    assert (Own & (MemOpM | FlushDCacheM));
    // Every walk ends
    if (SelHPTW)            thm_walktime:  assert (Waited < 9'd1 + Walk + (Both ? Walk : 9'd0));
    if (SelHPTW)            thm_walkcycles: assert (Cycles < 10'd1 + 10'(Walk) + (Both ? 10'(Walk) : OnlyM ? 10'd16 : 10'd0));
    if (SelHPTW & SelHPTWQ) thm_walkfalls: assert (Rank != 0 & Rank + 9'(ReadyQ) <= RankQ);
    // and the instruction in M starts one for each half of its access at most, if no fault was lost
    if (~FaultLost)            thm_datawalks: assert (DataWalks <= (Spill ? 2'd2 : 2'd1));
    if (DataFilled & ~SelHPTW) thm_onewalk:   assert (~MissM);
    if (WalkFaultNow)          thm_walktrap:  assert (TrapM & (ExternalStall | ~StallM));
    // Walking of walk_rules.sv is the walker's own record of the fetch, so in a walk for the fetch the PC can differ only in the first cycle
    thm_walking: assert (Walking == FetchWalk);
    if (Hold & SelHPTWQ & FetchWalk) thm_pcwalk: assert (PCSpillF == LastPC);
  end
  // the checks of pmachecker.sv and mmu.sv again, for the pipeline's access while the walker has the MMU
  logic                    DonePma, DonePmaLoad, DonePmaStore, DoneCacheable, DoneIdem, DoneMis, DoneFault;
  pmachecker #(P) donepma(.PhysicalAddress({Translating ? `TLB.KeptAnswer[55:12] : dut.IEUAdrExtM[55:12], dut.IEUAdrExtM[11:0]}), .PAOutOfRange(~Translating & (|dut.IEUAdrExtM[63:56])),
    .Size({1'b0, Funct3M[1:0]}), .CMOpM, .AtomicAccessM(|AtomicM), .ExecuteAccessF(1'b0), .WriteAccessM(MemRWM[0]), .ReadAccessM(MemRWM[1]),
    .PBMemoryType(Translating ? `TLB.KeptAnswer[P.PA_BITS+1:P.PA_BITS] : 2'b00), .Cacheable(DoneCacheable), .Idempotent(DoneIdem), .SelTIM(),
    .PMAInstrAccessFaultF(DonePma), .PMALoadAccessFaultM(DonePmaLoad), .PMAStoreAmoAccessFaultM(DonePmaStore));
  assign DoneMis   = (|MemRWM) & (Funct3M[1:0] == 1 & dut.IEUAdrExtM[0] | Funct3M[1:0] == 2 & (|dut.IEUAdrExtM[1:0]) | Funct3M[1:0] == 3 & (|dut.IEUAdrExtM[2:0]));
  assign DoneFault = DonePmaLoad | DonePmaStore | DoneMis & ((|AtomicM) | ~DoneIdem | ~DoneCacheable);
  always_comb if (Started)
    inv_hist: assert ({`DC.Started, `DC.env.Started, `DC.env.ResetQ, dbusenv.Started, dbusenv.ResetQ, `DC.cachefsm.resetDelay} == {3'b110 | {2'b00, ResetQ}, 1'b1, ResetQ, ResetQ});
  else
    inv_start: assert (~ResetQ & ~`DC.Started & ~`DC.env.Started & ~dbusenv.Started);
  always_comb if (ResetQ & Started) begin
    inv_rstfsm: assert (DState == ACCESS & LBus == ADR & Walker == IDLE & ~Spill & ~dut.MemAccessDoneM);
    inv_rstm:   assert ({MemRWM, CMOpM, AtomicM, FlushDCacheM} == 0);
  end
  always_comb if (~reset) begin
    // the instruction in M is one that the decoder makes
    inv_kind:   assert ($onehot0({|MemRWM, CMOpM, FlushDCacheM, sfencevmaM}));
    inv_atomic: assert (AtomicM == 2'b00 ? MemRWM != 2'b11 : AtomicM == 2'b10 ? MemRWM == 2'b11 : AtomicM == 2'b01 & MemRWM inside {2'b01, 2'b10});
    inv_size:   assert ((AtomicM == 0 & CMOpM == 0 | ~FpLoadStoreM & (CMOpM != 0 | Funct3M inside {2, 3})) & (~FpLoadStoreM | Funct3M inside {1, 2, 3} | ~MemOpM));
    // state machines
    inv_dstate: assert (DState <= CFLUSHWB & LBus <= CWRITE);
    inv_dbus:   assert (LBus == ADR | LBus == CFETCH & DState == FETCH | LBus == CWRITE & (DState inside {WRITEBACK, CFLUSHWB} | DState == ACCESS & CMOpM[3]) | LBus inside {DATA, AREAD, AWRITE, MEM3} & DState == ACCESS);
    if (LBus inside {ADR, DATA, AREAD, AWRITE}) inv_beat: assert (`DBI.BeatCount == 0 & `DBI.BeatCountDelayed == 0);
    // whose access is in flight
    if (~SelHPTW & InFlight)  inv_owner: assert (MemOpM | FlushDCacheM);
    if (~SelHPTW & InFlight & ~dut.MemAccessDoneM) inv_good: assert (~FaultM & ~MissM);
    // an access never starts with a fault of its own, or while the TLB has no answer or A or D has to be set
    if (~SelHPTW & MemOpM & (FaultM | MissM)) thm_ownfault: assert (DState == ACCESS & LBus == ADR & LSUHTRANS == 0 & (`DC.FlushStage | `DC.CacheRW == 0 & `DC.CMOpM == 0));
    if (DState inside {FETCH, WRITEBACK, WRITE_LINE}) inv_dmem: assert (SelHPTW ? WalkAccess & dut.CacheableM & ~Faults : ~dut.MemAccessDoneM & ((|`DC.CacheRW) | (|`DC.CMOpM)));
    if (DState inside {CFLUSH, CFLUSHWB})  inv_dflush: assert (~SelHPTW & FlushDCacheM & (~dut.MemAccessDoneM | FenceWalked));
    if (LBus inside {DATA, AREAD, AWRITE} | LBus == CWRITE & DState == ACCESS) inv_lmem: assert (SelHPTW ? WalkAccess & ~dut.CacheableM & ~Faults : ~dut.MemAccessDoneM & ((|`DBI.BusRW) | `DBI.BusCMOZero));
    if (~SelHPTW & LBus != ADR & DState == ACCESS) inv_ownbus:   assert (~dut.CacheableM & ((|MemRWM) | CMOpM[3]) & ~FaultM);
    if (~SelHPTW & DState != ACCESS)               inv_owncache: assert (((dut.CacheableM & ((|MemRWM) | CMOpM[3])) | (|CMOpM[2:0]) | FlushDCacheM) & ~FaultM);
    if (LBus == CWRITE & DState == ACCESS)         inv_zero:     assert (~SelHPTW & CMOpM[3]);
    if (LBus inside {AREAD, AWRITE})       inv_lamo: assert (~SelHPTW & `DBI.BusAtomic);
    if (SelHPTW & InFlight & ~WalkAccess)  inv_tail: assert (PTE == 0 & dut.MemAccessDoneM & (DState == SETUP) != (LBus == MEM3) & DState inside {ACCESS, SETUP} & LBus inside {ADR, MEM3});
    if (DState == SETUP | LBus == MEM3)    inv_end:  assert (SelHPTW ? ~WalkAccess | ~Faults : 1'b1);
    if (~SelHPTW & (DState == SETUP | LBus == MEM3) & ~dut.MemAccessDoneM) inv_fresh: assert (CacheOpM | (|`DBI.BusRW) | `DBI.BusCMOZero);
    inv_emptied: assert (~(`TLB.Emptied & `TLB.Filled));
    if (dut.MemAccessDoneM)   inv_done: assert ((MemOpM | FlushDCacheM) & ~DataWalk & (SelHPTW | ~MissM));
    if (dut.MemAccessDoneM & Translating & MemOpM) inv_kept: assert (`TLB.Kept & `TLB.KeptInputs == {SATP_REGW[63:60], SATP_REGW[59:44], STATUS_MXR, STATUS_SUM, ENVCFG_PBMTE, ENVCFG_ADUE,
      STATUS_MPRV ? STATUS_MPP : PrivilegeModeW, MemRWM, CMOpM, 1'b0, 1'b0, dut.IEUAdrExtM[63:0]} & `TLB.KeptAnswer[P.PA_BITS+4:P.PA_BITS+2] == 0 & DataCanonical);
    if (dut.MemAccessDoneM & (|MemRWM) & dut.zicclsm_align.align.MisalignedM & dut.zicclsm_align.align.PotentialSpillM) inv_bothhalves: assert (Spill);
    if (Spill)                inv_spill: assert (|MemRWM & dut.zicclsm_align.align.MisalignedM & dut.zicclsm_align.align.PotentialSpillM);
    // the walker
    inv_walker: assert (Walker <= FAULT & (~SelHPTW | dut.HPTWStall));
    if (SelHPTW & Walker != FAULT) inv_which: assert (DataWalk | FetchWalk);
    if (SelHPTW & DataWalk)   inv_datawalk: assert (Translating & $onehot({CMOpM, |MemRWM}) & ~dut.MemAccessDoneM);
    if (SelHPTW & FetchWalk)  inv_fetchwalk: assert (PrivilegeModeW inside {0, 1} & SATP_REGW[63:60] != 0);
    if (~SelHPTW)             inv_nowalk: assert (~DataWalk & ~FetchWalk);
    if (dut.MemAccessDoneM & FlushDCacheM) inv_fencedone: assert (SelHPTW | DState == SETUP | FenceWalked);   // SETUP: it waits for StallW
    if (FenceWalked)          inv_fencewalked: assert (FlushDCacheM & StallMQ);
    if (dut.MemAccessDoneM & MemOpM) inv_donefault: assert (~DoneFault);
    // a request with another set than the cache has read: only after a late page fault, and its own fault flushes it, not just the trap
    if (`DC.env.SetBad) inv_setbad: assert (~SelHPTW & FaultM);
    if (`DC.env.SetBadQ & StallMQ & ~SelHPTW) inv_setbadq: assert (FaultM);
    // which fault waits
    if (Walker == FAULT) inv_faultreg: assert (DataWalk ? DataFaultDelay & ~InstrFaultDelay : FetchWalk ? ~DataFaultDelay & InstrFaultDelay : DataFaultDelay != InstrFaultDelay);
    if (SelHPTW & DataFaultDelay) inv_latefault: assert (MemOpM & ~dut.MemAccessDoneM & (Walker == FAULT | ~DataWalk & FetchWalk & Walker == dut.hptw.hptw.InitialWalkerState & `TLB.Filled & ~`TLB.Kept) &
      (MemRWM == 2'b10 ? ~dut.hptw.hptw.HPTWStoreAmoAccessFaultDelay & ~dut.hptw.hptw.HPTWStoreAmoPageFaultDelay : ~dut.hptw.hptw.HPTWLoadAccessFaultDelay & ~dut.hptw.hptw.HPTWLoadPageFaultDelay));
    if (SelHPTW & WalkAccess & InFlight) inv_walkstays: assert (`DC.env.SelHPTWQ & `DC.env.SameSet & ~`DC.env.FlushCacheQ & ~ResetQ);
    if (SelHPTW & Walker != FAULT) inv_nofetchfault: assert (~InstrFaultDelay);
    if (WalkAccess) inv_goodpointer: assert (~dut.hptw.hptw.DAUFaultM & ~dut.hptw.hptw.NonLeafReservedFaultM);     // the state before it reports those
    if (Walker == FAULT) inv_onefault: assert (~(dut.hptw.hptw.HPTWInstrAccessFaultDelay & dut.hptw.hptw.HPTWInstrPageFaultDelay));
    if (LBus inside {CFETCH, CWRITE}) inv_beats: assert (`DBI.BeatCount == `DBI.BeatCountDelayed + 3'd1);
    if (SelHPTW)  inv_cycles: assert (10'(Cycles) <= 10'(Waited) + 10'(TakenNow) & (OnlyM ? ~FetchWalk & ~Both & TakenNow <= Taken : Walking & TakenNow == 0));
    if (InFlight) inv_owner2: assert (OwnerQ == (SelHPTW & WalkAccess));
    if (SelHPTW)  inv_rank:   assert (Waited + Rank <= 9'd1 + Walk + (Both ? Walk : 9'd0) & (Both | ~(DataWalk & FetchWalk)));
    if (DataFilled) inv_filled: assert (StallMQ & MemOpM & ~DataWalk & Translating);
    if (DataFilled) inv_filled2: assert (`TLB.Filled & `TLB.FillVPN == dut.IEUAdrExtM[56:12] & `TLB.FillASID == SATP_REGW[59:44] & ~FilledUpdate);
    if (DataFilled & `TLB.Kept) inv_filled3: assert (~`TLB.KeptAnswer[P.PA_BITS+4] & ~`TLB.KeptAnswer[P.PA_BITS+2] & `TLB.KeptInputs == {SATP_REGW[63:60], SATP_REGW[59:44], STATUS_MXR, STATUS_SUM, ENVCFG_PBMTE, ENVCFG_ADUE,
      STATUS_MPRV ? STATUS_MPP : PrivilegeModeW, MemRWM, CMOpM, 1'b0, 1'b0, dut.IEUAdrExtM[63:0]});
    if (WalkAccess & DState == SETUP) inv_walksetup: assert (dut.CacheableM);
    if (Walker == UPDATE_PTE) inv_updated: assert (PTE[6] & (PTE[7] | ~dut.hptw.hptw.hptwwrites.SetDirty));
    if (~FaultLost & ~DataFilled & ~(SelHPTW & (DataWalk | DataFaultDelay))) inv_walks0: assert (DataWalks <= (Spill ? 2'd1 : 2'd0));
    inv_neverasked: assert (~`DC.Asked);
    if (BusDone)              inv_busdone: assert (dut.MemAccessDoneM);
    if (OtherExceptionM) inv_traps: assert (~SelHPTW & (~OtherQ | TrapWaits | ~(MemOpM | FlushDCacheM)));  // it traps before a walk can start
    if (dut.MemAccessDoneM)   inv_held: assert (StallMQ & ~OtherQ & ~OtherExceptionM & (SelHPTW | ~FaultM));
    // a data walk is for a lookup that missed, and still does if the walk ends with a fault.  With ExternalStall the access can come back after that fault
    if (SelHPTW & DataWalk) inv_missed: assert (DataCanonical & `TLB.Kept & (|{`TLB.KeptAnswer[P.PA_BITS+4], `TLB.KeptAnswer[P.PA_BITS+2]}) & `TLB.KeptInputs == {SATP_REGW[63:60], SATP_REGW[59:44], STATUS_MXR, STATUS_SUM, ENVCFG_PBMTE, ENVCFG_ADUE,
      STATUS_MPRV ? STATUS_MPP : PrivilegeModeW, MemRWM, CMOpM, 1'b0, 1'b0, dut.IEUAdrExtM[63:0]});
    if (SelHPTW & ~DataWalk & DataFaultDelay) inv_lateentry: assert (`TLB.Filled & ~`TLB.Kept ? `TLB.FillVPN == dut.IEUAdrExtM[56:12] & `TLB.FillASID == SATP_REGW[59:44] & `TLB.FillPTE[3:0] == 1 & Translating & DataCanonical :
      `TLB.Kept & (|{`TLB.KeptAnswer[P.PA_BITS+4], `TLB.KeptAnswer[P.PA_BITS+2]}) & `TLB.KeptInputs == {SATP_REGW[63:60], SATP_REGW[59:44], STATUS_MXR, STATUS_SUM, ENVCFG_PBMTE, ENVCFG_ADUE,
      STATUS_MPRV ? STATUS_MPP : PrivilegeModeW, MemRWM, CMOpM, 1'b0, 1'b0, dut.IEUAdrExtM[63:0]});
    // the PMP answer for the finished access, for the time after a fetch walk
    if (dut.MemAccessDoneM & MemOpM) inv_pmp: assert (~`PMP.KeptFault & `PMP.KeptInputs == {Translating ? `TLB.KeptAnswer[55:12] : dut.IEUAdrExtM[55:12], dut.IEUAdrExtM[11:6], STATUS_MPRV ? STATUS_MPP : PrivilegeModeW,
      PmpVersion, 1'b0, MemRWM[0], MemRWM[1], CMOpM});
    if (~SelHPTW | Walker == 8) inv_ptezero: assert (PTE == 0);                                  // 8: L4_ADR, always the first
    if (Walker == UPDATE_PTE) inv_update: assert (PTE[0] & (|PTE[3:1]));
    // a data walk that ends at a malformed level 0 pointer reports its page fault in the first cycle of the fetch walk that follows (cov_late in hptw_refine.sv)
    if (~(Walker inside {FAULT, IDLE})) inv_accfaults: assert ({dut.hptw.hptw.HPTWLoadAccessFaultDelay, dut.hptw.hptw.HPTWStoreAmoAccessFaultDelay, dut.hptw.hptw.HPTWInstrAccessFaultDelay} == 0);
    if (~(Walker inside {FAULT, IDLE}) & (PTE != 0 | WalkAccess)) inv_faults: assert ({dut.hptw.hptw.HPTWLoadAccessFaultDelay, dut.hptw.hptw.HPTWStoreAmoAccessFaultDelay, dut.hptw.hptw.HPTWInstrAccessFaultDelay,
      dut.hptw.hptw.HPTWLoadPageFaultDelay, dut.hptw.hptw.HPTWStoreAmoPageFaultDelay, dut.hptw.hptw.HPTWInstrPageFaultDelay} == 0);
    if (SelHPTW & ~ReadNow & Walker != FAULT & FlushDCacheM & PTE != 0) inv_never: assert (~(dut.hptw.hptw.hptwwrites.HPTWWriteAdr >= 56'h02000000 & dut.hptw.hptw.hptwwrites.HPTWWriteAdr <= 56'h0200FFFF));
    if (ReadNow) inv_save: assert (dut.hptw.hptw.hptwwrites.HPTWWriteAdr == dut.IHAdrM[55:0]);
    if (WriteNow & DState == SETUP & dut.PAdrM[55:3] == A) inv_merged: assert (`DC.Val == PTE);
    if (LBus == MEM3 & ReadNow) inv_busword: assert (dut.bus.dcache.FetchBuffer[63:0] == BusWord);
    if (WalkAccess & LBus != ADR & LBus != CFETCH & LBus != CWRITE) inv_uncached: assert (~dut.CacheableM);
  end

  logic LastLost;                                                                              // a walk has ended in a data fault while M was held
  logic                    Moved;                      // after the first cycle of this walk, which is only for M
  always_ff @(posedge clk) Moved <= ~reset & SelHPTW & ~FetchWalk & (Moved | SelHPTWQ & PCSpillF != LastPC);
  always_ff @(posedge clk) LastLost <= ~reset & StallM & (LastLost | (LoadPageFaultM | StoreAmoPageFaultM) & SelHPTW);
  always_comb if (~reset) begin
    cov_badfetch: cover (OtherExceptionM & MemRWM[0] & dut.CacheableM & ~FaultM & ~MissM);
    cov_hit:    cover (ReadNow & ~Faults & ~dut.DCacheBusStallM & dut.CacheableM & dut.PAdrM[55:3] == A & DState == ACCESS & Walker == 1);
    cov_miss:   cover (ReadNow & ~Faults & ~dut.DCacheBusStallM & dut.CacheableM & dut.PAdrM[55:3] == A & DState == SETUP);
    cov_device: cover (ReadNow & ~Faults & ~dut.DCacheBusStallM & ~dut.CacheableM & ~FlushDCacheM);
    cov_fencei: cover (ReadNow & ~Faults & ~dut.DCacheBusStallM & ~dut.CacheableM & FlushDCacheM);
    cov_update: cover (WroteA);
    cov_replay: cover (dut.DTLBWriteM & MemRWM == 2'b11 & dut.PageType == 1);
    cov_defer:  cover (ITLBMissOrUpdateAF & dut.MemAccessInFlightM & ~dut.CacheableM);
    cov_flushed: cover (FlushedWrite);
    cov_pcmoves: cover (dut.DTLBWriteM & Moved & ~sfencevmaM);                                 // the fetch moved during a walk that is only for M
    cov_othernc: cover (OtherStore & ReadNow & ~Faults & ~dut.DCacheBusStallM & dut.CacheableM & dut.PAdrM[55:3] == A);   // NC and IO pages stay in the claim
    cov_alias:   cover (AliasNow & ~SelHPTW & LSUHADDR[31]);                                    // a program can do it, through a page with PBMT != 0
    cov_clint:   cover (AliasNow & SelHPTW);                                                   // the walker can update an entry in the CLINT
    cov_twowalks: cover (DataWalks == 2 & Walker == LEAF & ~FaultLost);                        // a split access on two pages
    cov_waitfault: cover (Walker == FAULT & CommittedF & ~LSUHREADY & Waited != 0);
    cov_both:    cover (Hold & SelHPTWQ & DataWalk & FetchWalk & dut.DTLBWriteM);              // a walk for M, and then one for the fetch
    // cases that need ExternalStall
    cov_trapwaits: cover (TrapM & StallW & FaultM & ~SelHPTW & Walker == IDLE & StallMQ);      // a trap waits
    cov_refence:   cover (FenceWalked & DState == CFLUSH);                                     // FENCE.I flushes after a walk
    cov_replayed:  cover (SelHPTW & SelHPTWQ & DataWalk & LastLost);                           // a page fault was lost, and the access walks again
    cov_busheld:   cover (BusDone & ~SelHPTW & LBus == ADR & StallM & MemRWM[1]);              // a device read has ended and waits
    cov_setbad:    cover (`DC.env.SetBad);                                                     // the weaker rule for flushed requests is needed
    cov_done:   cover (SelHPTW & dut.MemAccessDoneM & MemRWM[0]);
  end
endmodule
