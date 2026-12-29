///////////////////////////////////////////
// walk_rules.sv
//
// Purpose: What the IFU, the page-table walker and the LSU promise each other.  Both sides use this text: one assumes it (req_*), the other proves it (thm_*)
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

//                assumed in                 proved in
// fetch_rules    lsu_walk, hptw_refine      ifu_walk
// fetch_time     lsu_walk                   ifu_walk
// bus_rules      lsu_walk                   bus_time
// flush_rule     bus_time, for both buses   lsu_walk, ifu_walk
// pmp_rules      pmp_any_refine             lsu_walk, ifu_walk
// walker_rules   ifu_walk                   lsu_walk
// fill_rules     ifu_walk                   hptw_refine
// hptw_rules     hptw_refine                lsu_walk
// tlb_rules      tlb_refine                 lsu_walk for the DTLB, ifu_walk for the ITLB
// entry_rules    tlb_refine                 hptw_refine
// mode_rule      tlb_refine, lsu_walk, ifu_walk, join_equiv: T5, an assumption about software

// Is there a walk for the fetch?  A walk that is only for M leaves Walking at 0, and the fetch may move then
module walk_state (
  input  logic        clk, reset, StallM, TrapM, FenceM,                    // FenceM: FENCE.I in M
  input  logic        StartWalkF,                                           // the walker accepts a request of the fetch, perhaps with one of M
  input  logic        ITLBWriteF, HPTWInstrAccessFaultF, HPTWInstrPageFaultF,
  input  logic [63:0] PCSpillF,
  output logic        Busy, Walking, WalkFirst, WalkEnd, FenceWalked, TrapWaits,
  output logic [63:0] LastPC
);
  assign Busy    = Walking | StartWalkF;                                    // the walker works for the fetch, or will after a walk for M
  assign WalkEnd = ITLBWriteF | HPTWInstrAccessFaultF | HPTWInstrPageFaultF;
  always_ff @(posedge clk) begin
    Walking     <= ~reset & Busy & ~WalkEnd & ~TrapM;
    WalkFirst   <= StartWalkF & ~Walking;
    FenceWalked <= ~reset & StallM & FenceM & (FenceWalked | WalkEnd);
    TrapWaits   <= ~reset & TrapM & StallM;                                 // only ExternalStall does this
    LastPC      <= PCSpillF;
  end
endmodule

module fetch_rules #(parameter ASSUME = 1) (
  input logic        reset, StallMQ, Walking, WalkFirst, FenceWalked, TrapWaits, ITLBMissOrUpdateAF, CommittedF, IFUStallF,
  input logic [63:0] SATP_REGW, PCSpillF, LastPC,
  input logic [1:0]  PrivilegeModeW
);
  logic ok_first, ok_committed, ok_waits, ok_once, ok_miss, ok_pc, ok_quiet, Canonical;
  assign Canonical    = SATP_REGW[63:60] == 8 ? PCSpillF[63:39] == {25{PCSpillF[38]}} : SATP_REGW[63:60] == 9 ? PCSpillF[63:48] == {16{PCSpillF[47]}} : PCSpillF[63:57] == {7{PCSpillF[56]}};
  assign ok_first     = StallMQ | ~CommittedF;                              // the first cycle of an instruction in M
  assign ok_committed = ~CommittedF | IFUStallF;
  assign ok_waits     = ~TrapWaits | ~CommittedF;                           // nothing delays a trap that waits
  assign ok_once      = ~FenceWalked | ~ITLBMissOrUpdateAF;                 // one walk for each FENCE.I
  assign ok_miss      = ~ITLBMissOrUpdateAF | SATP_REGW[63:60] != 0 & PrivilegeModeW != 3 & Canonical & ~CommittedF;
  assign ok_pc        = ~Walking | (PCSpillF == LastPC | WalkFirst) & Canonical;       // W1
  assign ok_quiet     = ~Walking | ~CommittedF;                             // so a fault of the walk is a pulse
  if (ASSUME) begin : rules
    always_comb if (~reset) begin
      req_first: assume (ok_first);  req_committed: assume (ok_committed);  req_waits: assume (ok_waits);  req_once: assume (ok_once);
      req_miss:  assume (ok_miss);   req_pc:        assume (ok_pc);         req_quiet: assume (ok_quiet);
    end
  end else begin : rules
    always_comb if (~reset) begin
      thm_first: assert (ok_first);  thm_committed: assert (ok_committed);  thm_waits: assert (ok_waits);  thm_once: assert (ok_once);
      thm_miss:  assert (ok_miss);   thm_pc:        assert (ok_pc);         thm_quiet: assert (ok_quiet);
    end
  end
endmodule

// How long the fetch uses the bus, in cycles in which the bus is ready for the IFU
module fetch_time #(parameter ASSUME = 1, FETCH = 10, TWOFETCH = 16) (
  input  logic       clk, reset, StallM, TrapM, Walking, ITLBMissOrUpdateAF, CommittedF, IFUHREADY,
  input  logic       FetchBusy,                                             // a data phase of the IFU: state DATA_PHASE or CACHE_FETCH of its buscachefsm.sv
  output logic [3:0] FetchAge,                                              // such cycles since CommittedF rose
  output logic [4:0] Taken                                                  // data phases while M was stalled, and since the last trap
);
  logic ok_fetchtime, ok_taken, ok_idle;
  always_ff @(posedge clk) begin
    FetchAge <= reset | ~CommittedF ? 4'd0 : FetchAge + 4'(IFUHREADY);
    Taken    <= reset | ~StallM | TrapM ? 5'd0 : Taken + 5'(FetchBusy & IFUHREADY);
  end
  assign ok_fetchtime = ~CommittedF | FetchAge < FETCH;                     // it holds back a trap for FETCH cycles at most
  assign ok_taken     = Taken <= TWOFETCH;                                  // F stalls with M, and both halves of its instruction are a burst at most
  assign ok_idle      = ~(Walking | ITLBMissOrUpdateAF) | ~FetchBusy;       // no fetch during its own walk
  if (ASSUME) begin : rules
    always_comb if (~reset) begin
      req_fetchtime: assume (ok_fetchtime);  req_taken: assume (ok_taken);  req_idle: assume (ok_idle);
    end
  end else begin : rules
    always_comb if (~reset) begin
      thm_fetchtime: assert (ok_fetchtime);  thm_taken: assert (ok_taken);  thm_idle: assert (ok_idle);
    end
  end
endmodule

// One kind of access at a time at the PMP checker: pmp_any.sv has one fault for all kinds
module pmp_rules #(parameter ASSUME = 1) (
  input logic       reset, ExecuteAccessF, WriteAccessM, ReadAccessM,
  input logic [3:0] CMOpM
);
  logic ok_kind;
  assign ok_kind = $onehot0({ExecuteAccessF, WriteAccessM | ReadAccessM, CMOpM});
  if (ASSUME) begin : rules
    always_comb if (~reset) req_kind: assume (ok_kind);
  end else begin : rules
    always_comb if (~reset) thm_kind: assert (ok_kind);
  end
endmodule

// When the arbiter (ebu.sv) keeps a ready bus from one side: only in a data phase of the other
module bus_rules #(parameter ASSUME = 1) (
  input logic reset, HREADY, LSUHREADY, IFUHREADY, LSUBusy, FetchBusy
);
  logic ok_ready, ok_lsuready, ok_ifuready;
  assign ok_ready    = HREADY | ~LSUHREADY & ~IFUHREADY;
  assign ok_lsuready = ~HREADY | LSUHREADY | IFUHREADY & FetchBusy;
  assign ok_ifuready = ~HREADY | IFUHREADY | LSUHREADY & LSUBusy;
  if (ASSUME) begin : rules
    always_comb if (~reset) begin
      req_ready: assume (ok_ready);  req_lsuready: assume (ok_lsuready);  req_ifuready: assume (ok_ifuready);
    end
  end else begin : rules
    always_comb if (~reset) begin
      thm_ready: assert (ok_ready);  thm_lsuready: assert (ok_lsuready);  thm_ifuready: assert (ok_ifuready);
    end
  end
endmodule

module walker_rules #(parameter ASSUME = 1) (
  input logic        reset, StallMQ, TrapM, FenceM, StartWalkF, Busy, Walking, WalkEnd, ITLBMissOrUpdateAF, LSUStallM,
  input logic        ITLBWriteF, HPTWInstrAccessFaultF, HPTWInstrPageFaultF
);
  logic ok_fencestall, ok_start, ok_stall, ok_end;
  assign ok_fencestall = ~(FenceM & ~StallMQ & ~TrapM) | LSUStallM;         // FENCE.I flushes the D$
  assign ok_start      = ~StartWalkF | ITLBMissOrUpdateAF & ~Walking;
  assign ok_stall      = ~Busy | LSUStallM;
  assign ok_end        = ~WalkEnd | Walking & $onehot({ITLBWriteF, HPTWInstrAccessFaultF, HPTWInstrPageFaultF});
  if (ASSUME) begin : rules
    always_comb if (~reset) begin
      req_fencestall: assume (ok_fencestall);  req_start: assume (ok_start);  req_stall: assume (ok_stall);  req_end: assume (ok_end);
    end
  end else begin : rules
    always_comb if (~reset) begin
      thm_fencestall: assert (ok_fencestall);  thm_start: assert (ok_start);  thm_stall: assert (ok_stall);  thm_end: assert (ok_end);
    end
  end
endmodule

// The entry that the walker writes into the ITLB, read by the fetch that asked for it
module fill_rules import cvw::*; #(parameter cvw_t P, parameter ASSUME = 1) (
  input  logic                 reset, ITLBWriteF,
  input  logic [63:0]          SATP_REGW, PCSpillF, PTE,
  input  logic [2:0]           PageType,
  input  logic                 STATUS_MXR, STATUS_SUM, ENVCFG_PBMTE, ENVCFG_ADUE,
  input  logic [1:0]           PrivilegeModeW,
  output logic                 FillPage, FillUpdate,
  output logic [1:0]           FillType,
  output logic [P.PA_BITS-1:0] FillPAdr
);
  logic ok_write;
  tlb_leaf #(P, 1) leaf(.PTE, .PageType, .VAdr(PCSpillF), .STATUS_MXR, .STATUS_SUM, .ENVCFG_PBMTE, .ENVCFG_ADUE, .EffectivePrivilegeModeW(PrivilegeModeW),
    .ReadAccess(1'b1), .WriteAccess(1'b0), .CMOpM(4'b0), .PageFault(FillPage), .UpdateDA(FillUpdate), .PBMemoryType(FillType), .PAdr(FillPAdr));
  assign ok_write = ~ITLBWriteF | PTE[0] & {1'b0, PageType} <= SATP_REGW[63:60] - 6 & ~FillUpdate;
  if (ASSUME) begin : rules
    always_comb if (~reset) req_write: assume (ok_write);
  end else begin : rules
    always_comb if (~reset) thm_write: assert (ok_write);
  end
endmodule

// What the walker sees of the pipeline and of the LSU's checks (W1, W3, W4)
module hptw_rules #(parameter ASSUME = 1) (
  input logic        clk, reset, FlushW, SelHPTW, HPTWStall, InFault, DTLBMissOrUpdateDAM,             // InFault: the walker is in FAULT
  input logic [1:0]  PreLSURWM, MemRWM, PrivilegeModeW, STATUS_MPP,
  input logic [3:0]  CMOpM,
  input logic        LSULoadAccessFaultM, LSUStoreAmoAccessFaultM, LoadPageFaultM, StoreAmoPageFaultM,
  input logic [63:0] SATP_REGW,
  input logic [65:0] IEUAdrExtM,
  input logic        STATUS_MXR, STATUS_SUM, STATUS_MPRV, ENVCFG_ADUE, ENVCFG_PBMTE
);
  logic         Hold, Canonical, ok_hold, ok_data, ok_nofault, ok_flush;     // Hold: a walk is accepted or goes on
  logic [144:0] Inputs, LastInputs;
  logic [1:0]   Priv;
  assign Inputs    = {SATP_REGW, IEUAdrExtM, MemRWM, CMOpM, STATUS_MXR, STATUS_SUM, STATUS_MPRV, STATUS_MPP, PrivilegeModeW, ENVCFG_ADUE, ENVCFG_PBMTE};
  assign Priv      = STATUS_MPRV ? STATUS_MPP : PrivilegeModeW;
  assign Canonical = SATP_REGW[63:60] == 8 ? IEUAdrExtM[63:39] == {25{IEUAdrExtM[38]}} : SATP_REGW[63:60] == 9 ? IEUAdrExtM[63:48] == {16{IEUAdrExtM[47]}} : IEUAdrExtM[63:57] == {7{IEUAdrExtM[56]}};
  always_ff @(posedge clk) begin
    Hold <= ~reset & ~FlushW & HPTWStall;
    LastInputs <= Inputs;
  end
  assign ok_hold    = ~Hold | Inputs == LastInputs;
  assign ok_data    = ~(~SelHPTW & DTLBMissOrUpdateDAM) | SATP_REGW[63:60] != 0 & Priv != 3 & $onehot({CMOpM, |MemRWM}) & Canonical;     // tlb_refine.sv
  assign ok_nofault = ~(SelHPTW & PreLSURWM == 0) | ~LSULoadAccessFaultM & ~LSUStoreAmoAccessFaultM;                       // the checks fault only an access
  assign ok_flush   = ~(SelHPTW & ~InFault & ~(LoadPageFaultM | StoreAmoPageFaultM)) | ~FlushW;                            // no trap in the middle of a walk
  if (ASSUME) begin : rules
    always_comb if (~reset) begin
      req_hold: assume (ok_hold);  req_data: assume (ok_data);  req_nofault: assume (ok_nofault);
`ifndef ANYFLUSH
      req_flush: assume (ok_flush);
`endif
    end
  end else begin : rules
    always_comb if (~reset) begin
      thm_hold: assert (ok_hold);  thm_data: assert (ok_data);  thm_nofault: assert (ok_nofault);  thm_flush: assert (ok_flush);
    end
  end
endmodule

// The ports of a TLB (T1 to T4)
module tlb_rules #(parameter ASSUME = 1, ITLB = 0) (
  input logic        reset, ReadAccess, WriteAccess, TLBWrite, TLBFlush, TLBFlushAll,
  input logic [3:0]  SATP_MODE, CMOpM,
  input logic [1:0]  EffectivePrivilegeModeW,
  input logic [63:0] VAdr
);
  logic ok_mode, ok_write, ok_fetch, ok_cmo, ok_all, Canonical;
  assign Canonical = SATP_MODE == 8 ? VAdr[63:39] == {25{VAdr[38]}} : SATP_MODE == 9 ? VAdr[63:48] == {16{VAdr[47]}} : VAdr[63:57] == {7{VAdr[56]}};
  assign ok_mode   = SATP_MODE inside {0, 8, 9, 10} & EffectivePrivilegeModeW != 2;
  assign ok_write  = ~TLBWrite | SATP_MODE != 0 & Canonical & ~TLBFlush;
  assign ok_fetch  = ~ITLB | ~WriteAccess & CMOpM == 0;
  assign ok_cmo    = $onehot0({CMOpM, ReadAccess | WriteAccess});
  assign ok_all    = ~TLBFlushAll | TLBFlush;
  if (ASSUME) begin : rules
    always_comb if (~reset) begin
      req_mode: assume (ok_mode);  req_write: assume (ok_write);  req_fetch: assume (ok_fetch);  req_cmo: assume (ok_cmo);  req_all: assume (ok_all);
    end
  end else begin : rules
    always_comb if (~reset) begin
      thm_mode: assert (ok_mode);  thm_write: assert (ok_write);  thm_fetch: assert (ok_fetch);  thm_cmo: assert (ok_cmo);  thm_all: assert (ok_all);
    end
  end
endmodule

// The entry that a write brings: valid, and no larger page than the mode has (T1)
module entry_rules #(parameter ASSUME = 1) (
  input logic        reset, TLBWrite,
  input logic [3:0]  SATP_MODE,
  input logic [63:0] PTE,
  input logic [2:0]  PageType
);
  logic ok_entry;
  assign ok_entry = ~TLBWrite | PTE[0] & {1'b0, PageType} <= SATP_MODE - 6;
  if (ASSUME) begin : rules
    always_comb if (~reset) req_entry: assume (ok_entry);
  end else begin : rules
    always_comb if (~reset) thm_entry: assert (ok_entry);
  end
endmodule

// T5: a translated access or a write uses the paging mode of the last write, or the TLB was emptied since then.  M mode translates nothing.
// The RTL does not ensure this (RTL_PROBLEMS.md).  tlb_on_model.sv stands for tlb.sv only as long as it is true
module mode_rule (
  input  logic       clk, reset, TLBWrite, TLBFlush, TLBFlushAll,
  input  logic [3:0] SATP_MODE,
  input  logic [1:0] EffectivePrivilegeModeW,
  output logic       Empty,
  output logic [3:0] FillMode
);
  always_ff @(posedge clk) begin
    if (reset | (TLBFlush & TLBFlushAll)) Empty <= 1'b1;
    else if (TLBWrite) begin Empty <= 1'b0; FillMode <= SATP_MODE; end
  end
  always_comb req_samemode: assume (reset | Empty | SATP_MODE == 0 | SATP_MODE == FillMode | (EffectivePrivilegeModeW == 3 & ~TLBWrite));
endmodule

// Nothing flushes a burst on the bus: Flush and CurrState of the buscachefsm.sv of the LSU or of the IFU
module flush_rule #(parameter ASSUME = 1) (
  input logic       reset, Flush,
  input logic [2:0] State
);
  logic ok_flush;
  assign ok_flush = ~Flush | State inside {3'd0, 3'd4};                      // ADR_PHASE, MEM3
  if (ASSUME) begin : rules
    always_comb if (~reset) req_flush: assume (ok_flush);
  end else begin : rules
    always_comb if (~reset) thm_flush: assert (ok_flush);
  end
endmodule
