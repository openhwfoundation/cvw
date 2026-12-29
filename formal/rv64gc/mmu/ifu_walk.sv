///////////////////////////////////////////
// ifu_walk.sv
//
// Purpose: Prove what the walker and lsu_walk.sv expect of ifu.sv, and that a fetch uses the ITLB's answer for the present PC, or reports the fault of its walk
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////


// Real: ifu.sv, spill.sv, mmu.sv, pmachecker.sv, hazard.sv, cachefsm.sv, ahbcacheinterface.sv.  Models: the arrays of the I$ (../cache/cache_model.sv),
// the ITLB (tlb_on_model.sv), the PMP checker (pmp_any.sv) and the branch predictor (bpred_any.sv).  The walker is any that keeps hptw_refine.sv and lsu_walk.sv.

`include "config.vh"
import cvw::*;
`include "parameter-defs.vh"
`define DBI dut.bus.icache.ahbcacheinterface
`define IC  dut.bus.icache.icache
`define TLB dut.immu.immu.tlb.tlb
`define PMP dut.immu.immu.pmp.pmpchecker

module ifu_walk (
  input logic              clk, reset,
  input logic [P.XLEN-1:0] HRDATA, IEUAdrE, IEUAdrM, EPCM, TrapVectorM, PTE, SATP_REGW,
  input logic              IFUHREADY, PCSrcE, RetM, CSRWriteFenceM, InvalidateICacheM, sfencevmaM, sfencevmaAllM,
  input logic              InstrValidD, InstrValidE, BranchD, BranchE, JumpD, JumpE, IllegalBaseInstrD, IllegalFPUInstrD,
  input logic              StructuralStallD, LSUStallM, FPUStallD, DivBusyE, FDivBusyE, WaitM, WantTrapM, ExternalStall,
  input logic [1:0]        PrivilegeModeW, STATUS_MPP,
  input logic              STATUS_MXR, STATUS_SUM, STATUS_MPRV, ENVCFG_PBMTE, ENVCFG_ADUE,
  input logic [7:0]        PmpVersion,                 // stands for the contents of the PMP registers
  input logic              StartWalkF, ITLBWriteF, HPTWInstrAccessFaultF, HPTWInstrPageFaultF,
  input logic [2:0]        PageType,
  input logic [P.PA_BITS-1:3] AnyA
);
  logic                    Started = 1'b0, ResetQ = 1'b0;
  logic [P.PA_BITS-1:3]    A;                          // the tracked doubleword of memory, any one
  always_ff @(posedge clk) begin
    if (~Started) A <= AnyA;
    {Started, ResetQ} <= {1'b1, reset};
  end
  logic                    StallF, StallD, StallE, StallM, StallW, FlushD, FlushE, FlushM, FlushW, IFUStallF, TrapM, SelHPTW;
  logic [P.PA_BITS-1:0]    IFUHADDR;
  logic                    IFUHWRITE, BPWrongE, BPRedirectD, BPWrongM, CommittedF, BPDirWrongM, BTAWrongM, RASPredPCWrongM, IClassWrongM, ICacheStallF;
  logic [2:0]              IFUHSIZE, IFUHBURST;
  logic [1:0]              IFUHTRANS;
  logic [P.XLEN-1:0]       PCSpillF, PCLinkE, PCE, PCM, PCSpillM;
  logic [31:0]             InstrD, InstrM, InstrOrigM;
  logic [3:0]              IClassM;
  logic                    InstrPageFaultF, IllegalIEUFPUInstrD, InstrMisalignedFaultM, ITLBMissOrUpdateAF, HPTWInstrAccessFaultHeldF, HPTWInstrPageFaultHeldF;
  logic                    InstrAccessFaultF, ICacheAccess, ICacheMiss;
  logic [7:0]              PMPCFG_ARRAY_REGW[P.PMP_ENTRIES-1:0];
  logic [P.PA_BITS-3:0]    PMPADDR_ARRAY_REGW[P.PMP_ENTRIES-1:0];
  for (genvar i = 0; i < P.PMP_ENTRIES; i++) begin : pmp
    assign PMPCFG_ARRAY_REGW[i]  = i == 0 ? PmpVersion : '0;
    assign PMPADDR_ARRAY_REGW[i] = '0;
  end
  assign SelHPTW = 1'b0;                                                    // for pmp_any.sv; the IFU keeps its address during a walk
  assign TrapM   = WantTrapM & ~CommittedF;                                 // trap.sv
  hazard hazard(.*);
  ifu #(P) dut(.*);

  ///////////////////////////////////////////
  // Requirements
  ///////////////////////////////////////////
  logic                    StallMQ, StallEQ, StallDQ, TrapWaits, FenceWalked, WalkFirst, SpillQ, Walking, Busy, WalkEnd, WalkMoves, MovesQ, SinvalQ;
  logic                    Frozen;                     // no redirection of the fetch by M in the last cycle
  logic [P.XLEN-1:0]       LastPC;
  always_ff @(posedge clk) begin
    SpillQ     <= dut.Spill.spill.SelSpillF;
    MovesQ     <= ~reset & (MovesQ | WalkMoves);
    SinvalQ    <= sfencevmaM & ~StallMQ & ~CSRWriteFenceM & ~sfencevmaAllM;                      // the first cycle of SINVAL.VMA with rs2 (thm_which in core_ctl.sv)
  end
  // after a trap that went away, the fetch in F is wrong until it leaves F.  Lost is always 0 without DROPPED
  logic                    Lost, LostQ;
  assign Lost = LostQ | TrapWaits & ~WantTrapM;
  always_ff @(posedge clk) LostQ <= ~reset & StallF & Lost;
  // the interface to the walker, the same text as in lsu_walk.sv and hptw_refine.sv
  logic                    FillPage, FillUpdate;
  logic [1:0]              FillType;
  logic [P.PA_BITS-1:0]    FillPAdr;
  walk_state  state(.*, .FenceM(InvalidateICacheM));
  fetch_rules #(0) fetch(.*);
  logic                    FetchBusy;
  logic [3:0]              FetchAge;
  logic [4:0]              Taken;
  fetch_time #(0) fetchtime(.*);
  pmp_rules #(0) pmpports(.reset, .ExecuteAccessF(`PMP.ExecuteAccessF), .WriteAccessM(`PMP.WriteAccessM), .ReadAccessM(`PMP.ReadAccessM), .CMOpM(`PMP.CMOpM));
  walker_rules walker(.*, .FenceM(InvalidateICacheM));
  fill_rules #(P) fill(.*);
  mode_rule t5(.clk, .reset, .TLBWrite(`TLB.TLBWrite), .TLBFlush(`TLB.TLBFlush), .TLBFlushAll(`TLB.TLBFlushAll), .SATP_MODE(`TLB.SATP_MODE),
    .EffectivePrivilegeModeW(`TLB.EffectivePrivilegeModeW), .Empty(), .FillMode());                         // tlb_on_model.sv needs T5
  tlb_rules #(0, 1) ports(.reset, .ReadAccess(`TLB.ReadAccess), .WriteAccess(`TLB.WriteAccess), .TLBWrite(`TLB.TLBWrite), .TLBFlush(`TLB.TLBFlush), .TLBFlushAll(`TLB.TLBFlushAll),
    .SATP_MODE(`TLB.SATP_MODE), .CMOpM(`TLB.CMOpM), .EffectivePrivilegeModeW(`TLB.EffectivePrivilegeModeW), .VAdr(`TLB.VAdr));
  // the CSRs, the signals of M and the branch in E: core_ctl.sv proves these rules for the RTL
  core_rules core(.*, .MemOpM(1'b0), .FlushDCacheM(InvalidateICacheM), .OtherExceptionM(1'b0), .WfiLimitM(1'b0), .Pmp(PmpVersion));
  assign {Frozen, StallDQ, StallEQ, StallMQ} = {core.Kept, core.StallDQ, core.StallEQ, core.StallMQ};
  assign WalkMoves = Walking & ~FlushD & ~dut.ITLBMissOrUpdateRawF;
  always_comb begin
    first_reset: assume (reset | Started);
    if (ResetQ & Started) req_reset: assume (reset | `IC.env.ResetQQ & `IC.env.ResetQQQ);                      // three cycles or more
    // M mode and no locked entry (thm_corereset and thm_unlocked in core_ctl.sv): the PMP allows everything
    if (~reset & ResetQ)       req_unlocked: assume (~dut.immu.immu.pmp.pmpchecker.PMPInstrAccessFaultF);
    // Withdrawn and LostFault, problems of the RTL: while ExternalStall holds M, the trap goes away because an interrupt is withdrawn, or because it was
    // the fault of a data walk, a pulse.  There is no other reason (thm_dropped in lsu_walk.sv).  Then the I$ has read the set of the trap vector, not of PCF
`ifdef DROPPED
    if (TrapWaits & ~WantTrapM) req_dropped: assume (core.MStage == 0);                              // the rest holds then too, but for that rule of the I$
`else
    if (TrapWaits)             req_withdrawn: assume (WantTrapM);
`endif
    // WalkMoves, a problem of the RTL: a walk for the fetch goes on, the fetch is not flushed, and its lookup no longer misses.  SINVAL.VMA with rs2 does
    // it (thm_moves): the ITLB misses in the cycle of the flush, that starts a walk, and then a global entry answers again
`ifdef MOVES
    if (MovesQ)                req_walkmoves: assume (1'b0);                                      // one cycle later, to see where it comes from
`else
    if (WalkMoves)             req_walkmoves: assume (1'b0);
`endif
  end
  bus_env #(P.PA_BITS, 1) ibusenv(.clk, .reset, .Stall(`DBI.Stall), .Flush(`DBI.Flush), .CacheRequest(|`IC.CacheRW), .BusRW(`DBI.BusRW), .BusAtomic(1'b0), .BusCMOZero(1'b0),
    .Cacheable(`DBI.Cacheable), .Size(`DBI.Size), .PAdr(`DBI.PAdr), .BusStall(`DBI.BusStall), .BusCommitted(`DBI.BusCommitted), .CacheHolds(1'b0), .SelHPTW);

  ///////////////////////////////////////////
  // Theorem
  ///////////////////////////////////////////
  localparam logic [2:0]   ADR = 0, DATA = 1, MEM3 = 4, CFETCH = 5;                              // buscachefsm.sv
  localparam logic [3:0]   ACCESS = 0, FETCH = 1, WRITE_LINE = 3, SETUP = 4;                     // cachefsm.sv
  logic [3:0]              CState;
  logic [2:0]              IBus;
  logic                    FlushDQ, Translating, Canonical, Request, Held, FaultHeld;
  assign CState      = `IC.State;
  assign IBus        = `DBI.AHBBuscachefsm.CurrState;
  flush_rule #(0) burst(.reset, .Flush(`DBI.AHBBuscachefsm.Flush), .State(IBus));
  assign FetchBusy   = IBus inside {DATA, CFETCH};
  assign Translating = SATP_REGW[63:60] != 0 & PrivilegeModeW != 3;
  assign Canonical   = SATP_REGW[63:60] == 8 ? PCSpillF[63:39] == {25{PCSpillF[38]}} : SATP_REGW[63:60] == 9 ? PCSpillF[63:48] == {16{PCSpillF[47]}} : PCSpillF[63:57] == {7{PCSpillF[56]}};
  assign Request     = (|`IC.CacheRW) | (|`DBI.BusRW);
  assign FaultHeld   = HPTWInstrAccessFaultHeldF | HPTWInstrPageFaultHeldF;
  always_ff @(posedge clk) Held <= ~reset & StallF & FaultHeld;
  always_comb if (~reset) begin
    // what lsu_walk.sv and hptw_refine.sv assume: thm_* of fetch_rules.  And a fault that is held keeps the fetch from asking again
    if (ITLBMissOrUpdateAF) thm_nofault:   assert (~FaultHeld);
    // W1.  The address can change once, before the walker reads anything: an instruction that redirects the fetch reaches M while the second half
    // of a fetch waits, the ITLB misses because of the fence, and the flush takes the fetch back to its first half
    if (Walking & PCSpillF != LastPC) thm_pcfirst: assert (WalkFirst & FlushD & SpillQ);
    // The fetch waits for its walk.  Except when it is flushed: SFENCE.VMA makes the ITLB miss in its first cycle, also for a global entry that it leaves,
    // and the first half of the fetch can be on a page that the ITLB has.  And except WalkMoves, which only SINVAL.VMA with rs2 makes, in the first cycle of a walk
`ifdef MOVES
    if (WalkMoves)          thm_moves:     assert (WalkFirst & SinvalQ);
`endif
    if (Walking)            thm_wait:      assert (ITLBMissOrUpdateAF | FaultHeld | FlushD);
    // what tlb_refine.sv assumes of the ITLB (T2)
    if (ITLBWriteF)         thm_write:     assert (Translating & Canonical & ~`TLB.TLBFlush & `TLB.VAdr == PCSpillF);
    // A fetch starts only with a hit without fault, at the address that the ITLB gives
    if (Request)            thm_request:   assert (~dut.ITLBMissF & ~dut.InstrUpdateAF & ~InstrPageFaultF & ~InstrAccessFaultF & ~FaultHeld &
                                                   dut.PCPF == {Translating ? `TLB.TLBPAdr[55:12] : PCSpillF[55:12], PCSpillF[11:0]});
    // the fault of a walk goes with the fetch that it was for, and with no other
    if (Held)               thm_held:      assert (FaultHeld & (PCSpillF == LastPC | FlushDQ | Lost) & ~ITLBMissOrUpdateAF);
    if (FaultHeld & ~FlushD & ~Lost) thm_nospill:  assert (~dut.SelSpillNextF);
    thm_readonly: assert (~`DBI.BusRW[0]);                                                                // bus_time.sv
    // instructions fetched after a fence, a CSR write or a return in E are not used
    if (CSRWriteFenceM | RetM | TrapM) thm_refetch: assert (FlushD & FlushE & FlushM);
  end

  ///////////////////////////////////////////
  // Helper invariants
  ///////////////////////////////////////////
  logic InFlight, EntryPage, EntryUpdate;
  logic [1:0] EntryType;
  logic [P.PA_BITS-1:0] EntryPAdr;
  tlb_leaf #(P, 1) entry(.PTE(`TLB.FillPTE), .PageType(`TLB.FillType), .VAdr(PCSpillF), .STATUS_MXR, .STATUS_SUM, .ENVCFG_PBMTE, .ENVCFG_ADUE, .EffectivePrivilegeModeW(PrivilegeModeW),
    .ReadAccess(1'b1), .WriteAccess(1'b0), .CMOpM(4'b0), .PageFault(EntryPage), .UpdateDA(EntryUpdate), .PBMemoryType(EntryType), .PAdr(EntryPAdr));
  logic StallFQ;
  assign InFlight = CState != ACCESS | IBus != ADR;
  always_ff @(posedge clk) {FlushDQ, StallFQ} <= {~reset & FlushD, StallF};
  always_comb if (Started)
    inv_hist: assert ({`IC.Started, `IC.env.Started, `IC.env.ResetQ, ibusenv.Started, ibusenv.ResetQ, `IC.cachefsm.resetDelay} == {3'b110 | {2'b00, ResetQ}, 1'b1, ResetQ, ResetQ});
  else
    inv_start: assert (~ResetQ & ~`IC.Started & ~`IC.env.Started & ~ibusenv.Started);
  always_comb if (ResetQ & Started) inv_rst: assert (CState == ACCESS & IBus == ADR & ~Walking & ~Held & dut.PCF == P.RESET_VECTOR[63:0] & ~dut.Spill.spill.SelSpillF);
  // Walks for the fetch in F since the last trap or flush of the ITLB.  That flush is one cycle for each SFENCE.VMA or SINVAL.VMA that comes to M.
  // HalfWalked: one has ended for this half of the instruction.  WasFlushed: a redirection waits for F
  logic                    HalfWalked, WasFlushed;
  logic [1:0]              FetchWalks;
  always_ff @(posedge clk)
    if (reset | ~StallF | TrapM) {HalfWalked, WasFlushed, FetchWalks} <= '0;
    else begin
      WasFlushed <= WasFlushed | FlushD;
      HalfWalked <= (HalfWalked | WalkEnd) & ~`TLB.TLBFlush & ~(FlushD ? dut.Spill.spill.SelSpillF : ~dut.Spill.spill.SelSpillF & dut.Spill.spill.TakeSpillF);
      FetchWalks <= (`TLB.TLBFlush ? 2'd0 : FetchWalks) + 2'(StartWalkF & (`TLB.TLBFlush | FetchWalks != 3));
    end
  logic [2:0]              WalksLeft;
  assign WalksLeft = (HalfWalked | Walking ? 3'd0 : 3'd1) + (WasFlushed ? 3'd0 : dut.Spill.spill.SelSpillF ? 3'd1 : 3'd2);
  always_comb if (~reset) begin
    if (WasFlushed) inv_wasflushed: assert (FlushD & FlushDQ & StallFQ & ~dut.Spill.spill.SelSpillF);
    thm_fetchwalks: assert (3'(FetchWalks) + WalksLeft <= 3);                                    // at most three walks, and never one again for the same half
    if (HalfWalked & ~`TLB.TLBFlush) thm_onewalk: assert (~ITLBMissOrUpdateAF);
    if (HalfWalked) inv_halfwalked: assert (StallFQ & ~Walking & Translating & Canonical & (FaultHeld | (`TLB.Filled & `TLB.FillVPN == PCSpillF[56:12] & `TLB.FillASID == SATP_REGW[59:44] & ~EntryUpdate)));
    cov_threewalks: cover (FetchWalks == 3 & ITLBWriteF);
  end

  always_comb if (ResetQ & `IC.env.ResetQQ & Started) inv_rstset: assert (`IC.env.SetRead == P.RESET_VECTOR[11:6] | ~`IC.env.Started);
  always_comb if (~reset) begin
    inv_state:  assert (CState inside {ACCESS, FETCH, WRITE_LINE, SETUP} & IBus inside {ADR, DATA, MEM3, CFETCH});
    inv_bus:    assert (IBus == ADR | (IBus == CFETCH & CState == FETCH) | (IBus inside {DATA, MEM3} & CState == ACCESS));
    // data phases that the instruction in F can still have: this half, and the second one
    if (StallM & ~FlushD) inv_taken: assert (6'(Taken) + (dut.Spill.spill.SelSpillF ? 6'd0 : 6'd8) + (IBus == CFETCH ? 6'd8 - 6'(`DBI.BeatCountDelayed) : IBus == DATA ? 6'd1 :
      IBus == MEM3 | CState inside {WRITE_LINE, SETUP} ? 6'd0 : 6'd8) <= 6'd16);
    if (StallM & FlushD)  inv_taken2: assert (Taken <= 16 & ~FetchBusy);
    // counted cycles after this one in which the fetch still holds back a trap: the beats of the burst, and WRITE_LINE
    if (CommittedF) inv_fetchage: assert (5'(FetchAge) + (CState == FETCH ? (IBus == CFETCH ? 5'd8 - 5'(`DBI.BeatCountDelayed) : 5'd9) : 5'd0) <= 5'd9);
    if (IBus == CFETCH)          inv_beats: assert (`DBI.BeatCount == `DBI.BeatCountDelayed + 3'd1);
    if (IBus != CFETCH)          inv_beat: assert (`DBI.BeatCount == 0 & `DBI.BeatCountDelayed == 0);
    if (InFlight & ~FlushD)      inv_owner: assert (Request & (dut.CacheableF ? CState != ACCESS & IBus inside {ADR, CFETCH} : CState == ACCESS));
    if (FlushDQ & StallFQ)       inv_flushes: assert (FlushD | Lost);                                   // a redirection stays until the fetch moves
    if (~ResetQ) inv_stalls: assert (StallFQ == StallDQ & (StallDQ | ~StallEQ) & (StallEQ | ~StallMQ));
    inv_pulse:  assert (dut.immu.StallMQ == StallMQ);
    if (Walking) inv_walkstall: assert (StallMQ);
    if (Held)    inv_heldstall: assert (StallFQ);
    if (dut.Spill.spill.SelSpillF) inv_spillstall: assert (StallFQ);
    if (((RetM | CSRWriteFenceM) & StallMQ) | (BPWrongE & StallEQ)) inv_pending: assert (FlushDQ);
    if (dut.Spill.spill.SelSpillF) inv_plus2: assert (~FlushDQ & dut.Spill.spill.PCPlus2F == dut.PCF + 2);
    if (CState == ACCESS & ~(FlushDQ & StallFQ)) inv_set: assert (`IC.env.SetRead == PCSpillF[11:6] | Lost);
`ifndef DROPPED
                                 inv_lost:  assert (~LostQ);
`endif
    if (CState != ACCESS & ~FlushD) inv_fill:  assert (`IC.env.FillLine == dut.PCPF[55:6]);
    if (StallMQ & InvalidateICacheM) inv_inv: assert (`IC.env.InvQ | TrapWaits);
    if (Walking | FaultHeld)     inv_miss:  assert ((dut.ITLBMissOrUpdateRawF | FlushD) & Translating & Canonical | Lost & ~Walking);
    if (InFlight & ~FlushDQ)     inv_same:  assert (Frozen & PCSpillF == LastPC);
    if (CommittedF)              inv_noflush: assert (~FlushD);
    if (InFlight & FlushDQ)      inv_flushed: assert (CState == SETUP & IBus == ADR & StallFQ);
    if (Walking)                 inv_walk: assert (~InFlight | FlushD);
    inv_heldreg: assert (Held == (dut.immu.ITLBWalkFaultHeldF != 0) & ~(Held & Walking));
    if (ibusenv.Busy & ~FlushD)  inv_busy: assert (dut.bus.icache.BusRW != 0 & IBus != CFETCH & ibusenv.FinAdr == {dut.PCPF[55:3], 3'b0});
    if (IBus inside {DATA, MEM3} & ~FlushD) inv_busy0: assert (ibusenv.Busy);
    if (dut.Spill.spill.SelSpillF & Translating) inv_canonical: assert (SATP_REGW[63:60] == 8 ? dut.PCF[63:39] == {25{dut.PCF[38]}} : SATP_REGW[63:60] == 9 ? dut.PCF[63:48] == {16{dut.PCF[47]}} : dut.PCF[63:57] == {7{dut.PCF[56]}});
    if (FenceWalked) inv_walked: assert (StallMQ & InvalidateICacheM & ~Walking & ~dut.Spill.spill.SelSpillF & Translating & Canonical & (Held | (`TLB.Filled & `TLB.FillVPN == PCSpillF[56:12] & `TLB.FillASID == SATP_REGW[59:44] & ~EntryUpdate)));
    if (FaultHeld)               inv_fault: assert (~InFlight | FlushD);
  end

  always_comb if (~reset) begin
    // cases that need ExternalStall
    cov_taken:     cover (Taken == 16);                                                          // and of thm_taken
    cov_fetchtime: cover (FetchAge == 9);                                                        // so the limit of thm_fetchtime is exact
    cov_waits:   cover (TrapWaits & TrapM & StallMQ & FlushDQ);
    cov_walked:  cover (FenceWalked & StallMQ);
`ifdef DROPPED
    cov_lost:    cover (Lost & ~FlushD & ~StallF);
    cov_lostfault: cover (Lost & FaultHeld & ~FlushD);
`endif
    cov_fetch:   cover (Translating & CState == SETUP & ~IFUStallF);
    cov_device:  cover (Translating & IBus == MEM3 & ~IFUStallF);
    cov_fault:   cover (Held & ~StallF & ~FlushD & HPTWInstrPageFaultHeldF);
    cov_replay:  cover (Translating & Request & dut.Spill.spill.SelSpillF & LastPC[11:0] == 0 & ~IFUStallF);  // the second half is on another page
    cov_fence:   cover (Walking & CSRWriteFenceM & sfencevmaM & ITLBWriteF);
    // SINVAL.VMA with rs2 and without, and SFENCE.W.INVAL: they do not flush the fetch, and it waits for a new walk
    cov_sinval:    cover (Walking & sfencevmaM & ~CSRWriteFenceM & ~sfencevmaAllM & ~FlushD & ITLBWriteF);
    cov_sinvalall: cover (Walking & sfencevmaM & ~CSRWriteFenceM & sfencevmaAllM & ~FlushD & ITLBWriteF & dut.Spill.spill.SelSpillF);
`ifdef MOVES
    cov_moves:     cover (WalkMoves & dut.SelSpillNextF);                                           // the address changes in the walk
    cov_request:   cover (WalkMoves & Request);                                                    // the fetch starts beside the walk
`endif
    cov_spillmoves: cover (~Busy & Translating & LSUStallM & StallFQ & ~FlushD & PCSpillF != LastPC);              // the fetch goes on while the LSU stalls F
    cov_invalid: cover (Walking & InvalidateICacheM & HPTWInstrAccessFaultF);
  end
endmodule
