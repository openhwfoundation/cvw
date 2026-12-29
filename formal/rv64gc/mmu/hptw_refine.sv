///////////////////////////////////////////
// hptw_refine.sv
//
// Purpose: Prove that every walk that hptw.sv makes is the walk of walk_spec.sv, for the entries and faults that the LSU returns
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
`include "parameter-defs.vh"

module hptw_refine (
  input logic              clk, reset,
  input logic [P.XLEN-1:0] SATP_REGW, PCSpillF,
  input logic [P.XLEN+1:0] IEUAdrExtM,
  input logic [1:0]        MemRWM, AtomicM,
  input logic              FpLoadStoreM, STATUS_MXR, STATUS_SUM, STATUS_MPRV,
  input logic [1:0]        STATUS_MPP, PrivilegeModeW,
  input logic              ENVCFG_ADUE, ENVCFG_PBMTE,
  input logic [P.XLEN-1:0] ReadDataM, WriteDataM,
  input logic              DCacheBusStallM, MemAccessInFlightM, MemAccessDoneM,
  input logic [2:0]        Funct3M,
  input logic [6:0]        Funct7M,
  input logic              ITLBMissOrUpdateAF, DTLBMissOrUpdateDAM, FlushW, CommittedF,
  input logic [3:0]        CMOpM,
  input logic              LSULoadAccessFaultM, LSUStoreAmoAccessFaultM, LSULoadPageFaultM, LSUStoreAmoPageFaultM
);
  logic [P.XLEN-1:0]       PTE, IHWriteDataM;
  logic [2:0]              PageType, LSUFunct3M;
  logic                    ITLBWriteF, DTLBWriteM, LSUFpLoadStoreM, HPTWFlushW, SelHPTW, HPTWStall;
  logic [1:0]              PreLSURWM, LSUAtomicM;
  logic [P.XLEN+1:0]       IHAdrM;
  logic [6:0]              LSUFunct7M;
  logic [3:0]              LSUCMOpM;
  logic                    LoadAccessFaultM, StoreAmoAccessFaultM, HPTWInstrAccessFaultF, LoadPageFaultM, StoreAmoPageFaultM, HPTWInstrPageFaultF;
  hptw #(P) rtl(.*);
  localparam logic [3:0]   LEAF = 10, IDLE = 11, UPDATE_PTE = 12, FAULT = 13;    // statetype in hptw.sv; slang cannot read it from here

  // Which walk this is.  Requests are taken in IDLE: first the data walk, then the fetch walk
  logic                    Started = 1'b0, Busy, Data, FetchToo;
  logic [1:0]              Priv;
  logic                    SpecPage, SpecAccess, Leaf, Update, FillPage, FillUpdate;
  logic [P.PA_BITS-1:0]    SpecPAdr, FillPAdr;
  logic [1:0]              SpecType, FillType;
  logic [4:0]              Reads, ReadFault, Done;
  logic                    WriteFault, Wrote;
  logic [4:0][63:0]        Entry;
  logic [4:0][55:0]        Address;
  logic [2:0]              Level, Now, Root;
  logic [63:0]             LeafPTE, NewPTE;
  logic                    ReadNow, WriteNow, Finish, Fill, Waits;
  logic [P.XLEN-1:0]       VAdr;

  assign Busy     = SelHPTW;
  assign Priv     = Data & STATUS_MPRV ? STATUS_MPP : PrivilegeModeW;
  assign VAdr     = Data ? IEUAdrExtM[63:0] : PCSpillF;
  assign Root     = 3'(SATP_REGW[63:60] - 4'd6);
  assign ReadNow  = Busy & PreLSURWM[1];
  assign WriteNow = Busy & PreLSURWM[0];
  assign Fill     = DTLBWriteM | ITLBWriteF;
  assign Finish   = Fill | (Busy & rtl.WalkerState == FAULT);
  assign Waits    = rtl.WalkerState == FAULT & CommittedF;                        // the fault is held for a fetch on the bus
  walk_spec #(P) spec(.SATP_REGW, .VAdr, .STATUS_MXR, .STATUS_SUM, .ENVCFG_PBMTE, .ENVCFG_ADUE, .Priv, .Fetch(~Data),
    .Read(MemRWM[1]), .Write(MemRWM[0]), .CMOp(CMOpM), .PTE(Entry), .ReadFault, .WriteFault, .PageFault(SpecPage), .AccessFault(SpecAccess),
    .PAdr(SpecPAdr), .PBMemoryType(SpecType), .Reads, .Address, .Leaf, .Update, .Level, .LeafPTE, .NewPTE);

  // Remember what the reads and the write of this walk returned.  Now is the level that the next read has to be of
  always_ff @(posedge clk) begin
    Started <= 1'b1;
    if (reset | FlushW | (~Busy & ~(DTLBMissOrUpdateDAM | (ITLBMissOrUpdateAF & ~MemAccessInFlightM))) | (Finish & ~Waits)) begin
      {Done, ReadFault, WriteFault, Wrote} <= '0;
      Now <= Root;
    end else begin
      if (~Busy) Now <= Root;
      if (ReadNow & (LSULoadAccessFaultM | LSUStoreAmoAccessFaultM | ~DCacheBusStallM)) begin
        Done[Now]      <= 1'b1;
        ReadFault[Now] <= LSULoadAccessFaultM | LSUStoreAmoAccessFaultM;
        Entry[Now]     <= ReadDataM;
        Now            <= Now - 1;
      end
      if (WriteNow & (LSULoadAccessFaultM | LSUStoreAmoAccessFaultM | ~DCacheBusStallM)) begin
        Wrote      <= 1'b1;
        WriteFault <= LSULoadAccessFaultM | LSUStoreAmoAccessFaultM;
      end
    end
    if (~Busy) {Data, FetchToo} <= {DTLBMissOrUpdateDAM, ITLBMissOrUpdateAF & ~MemAccessInFlightM & DTLBMissOrUpdateDAM};
    else if (Fill) {Data, FetchToo} <= '0;
  end

  // Requirements on the pipeline and the LSU
  // the promises of the IFU and the LSU, the same text as in ifu_walk.sv and lsu_walk.sv.  The other promises of the IFU are about signals that are not here
  logic                    StartWalkF, FetchBusy, FetchWalking, WalkFirst, WalkEnd, FenceWalked, TrapWaits, LastBusy, Moved;
  logic [63:0]             LastPC;
  assign StartWalkF = rtl.StartWalk & rtl.ITLBReq;
  walk_state  state(.*, .StallM(1'b0), .TrapM(FlushW), .FenceM(1'b0), .Busy(FetchBusy), .Walking(FetchWalking));                     // FlushW is TrapM (hazard.sv)
  fetch_rules fetch(.*, .StallMQ(1'b1), .Walking(FetchWalking), .IFUStallF(1'b1));
  hptw_rules  hptw(.*, .InFault(rtl.WalkerState == FAULT));
  function automatic logic canonical(logic [3:0] mode, logic [63:0] a);
    return mode == 8 ? a[63:39] == {25{a[38]}} : mode == 9 ? a[63:48] == {16{a[47]}} : a[63:57] == {7{a[56]}};
  endfunction
  always_comb begin
    first_reset: assume (reset | Started);
    if (~reset) req_mode: assume (SATP_REGW[63:60] inside {0, 8, 9, 10} & PrivilegeModeW != 2 & STATUS_MPP != 2);                     // thm_mode of core_rules.sv
  end
  always_ff @(posedge clk) begin
    LastBusy <= Busy;
    Moved    <= ~reset & Busy & Data & ~FetchToo & (Moved | LastBusy & PCSpillF != LastPC);                                          // the PC moved in a walk only for M
  end

  // What the walk may see of the levels that it did not reach is irrelevant: compare only at the end
  logic [5:0]              Faults, SpecFaults, SpecFaultsLast;
  logic [2:0]              Kind;
  logic                    FinishLast, FinishData;
  assign Faults     = {LoadPageFaultM, StoreAmoPageFaultM, HPTWInstrPageFaultF, LoadAccessFaultM, StoreAmoAccessFaultM, HPTWInstrAccessFaultF};
  assign Kind       = {Data & MemRWM == 2'b10, Data & MemRWM != 2'b10, ~Data};       // load, store or AMO or CBO, fetch
  assign SpecFaults = {{3{SpecPage}} & Kind, {3{SpecAccess & ~SpecPage}} & Kind};
  tlb_leaf #(P, 0) fill(.PTE, .PageType, .VAdr, .STATUS_MXR, .STATUS_SUM, .ENVCFG_PBMTE, .ENVCFG_ADUE, .EffectivePrivilegeModeW(Priv),
    .ReadAccess(MemRWM[1]), .WriteAccess(MemRWM[0]), .CMOpM, .PageFault(FillPage), .UpdateDA(FillUpdate), .PBMemoryType(FillType), .PAdr(FillPAdr));
  entry_rules #(0) entry(.reset, .TLBWrite(Fill), .SATP_MODE(SATP_REGW[63:60]), .PTE, .PageType);                                   // what tlb_refine.sv requires
  logic                    FetchFillPage, FetchFillUpdate;
  logic [1:0]              FetchFillType;
  logic [P.PA_BITS-1:0]    FetchFillPAdr;
  fill_rules #(P, 0) ifill(.*, .FillPage(FetchFillPage), .FillUpdate(FetchFillUpdate), .FillType(FetchFillType), .FillPAdr(FetchFillPAdr));       // what ifu_walk.sv requires

  always_comb if (~reset) begin
    // Reads and writes: only those of the specification, in its order, with its addresses and data
    if (ReadNow)  thm_read:  assert (Now <= 4 & Reads[Now] & ~Done[Now] & IHAdrM == {10'b0, Address[Now]} & LSUFunct3M == 3'b011 & LSUAtomicM == 0 & LSUCMOpM == 0 & ~LSUFpLoadStoreM & ~PreLSURWM[0]);
    if (WriteNow) thm_write: assert (Update & Reads == Done & ReadFault == 0 & ~Wrote & IHAdrM == {10'b0, Address[Level]} & IHWriteDataM == NewPTE & LSUFunct3M == 3'b011 & LSUAtomicM == 0 & LSUCMOpM == 0 & ~LSUFpLoadStoreM);
    // A walk that ends with an entry
    if (Fill) begin
      thm_fill_which: assert (DTLBWriteM == Data & ITLBWriteF == ~Data);
      thm_fill_done:  assert (Reads == Done & ~SpecAccess & (Update == Wrote));
      if (Leaf) begin
        thm_fill_entry: assert (PTE == NewPTE & PageType == Level);
        thm_fill_page:  assert ((Data ? FillPage : FetchFillPage) == SpecPage);                 // the replay faults exactly if the walk does
        if (~SpecPage) thm_fill_ok: assert (Data ? (~FillUpdate & FillType == SpecType & FillPAdr == SpecPAdr) : (~FetchFillUpdate & FetchFillType == SpecType & FetchFillPAdr == SpecPAdr));
      end else thm_fill_bad: assert (SpecPage & PTE[0] & PTE[3:1] == 0 & PageType == 0);           // the entry faults for every access
      thm_fill_adr:   assert (~DTLBWriteM | IHAdrM == IEUAdrExtM);
    end
    // A walk that ends with a fault
    if (Busy & rtl.WalkerState == FAULT) begin
      thm_fault_done:  assert (Reads == Done);
      thm_fault_cause: assert (Faults == SpecFaults & Faults != 0);
    end
    // Faults of the walker while it is busy appear only then, or in the cycle after a data walk whose last entry was not a leaf
    if (Busy & rtl.WalkerState != FAULT) thm_fault_only: assert (Faults == 0 | (FinishLast & Faults == SpecFaultsLast));
    if (~Busy) thm_idle: assert (IHAdrM == IEUAdrExtM & PreLSURWM == MemRWM & Faults == {LSULoadPageFaultM, LSUStoreAmoPageFaultM, 1'b0, LSULoadAccessFaultM, LSUStoreAmoAccessFaultM, 1'b0});
    thm_stall: assert (HPTWStall == (Busy | DTLBMissOrUpdateDAM | (ITLBMissOrUpdateAF & ~MemAccessInFlightM)));
  end
  // Helper invariants.  States 0 to 9 are L0_ADR, L0_RD, L1_ADR, ..., L4_RD
  logic                    Walking;
  logic [2:0]              K;
  logic [4:0]              Above, Next;
  assign Walking = rtl.WalkerState < LEAF;
  assign K       = rtl.WalkerState[3:1];
  assign Above   = ((5'd2 << Root) - 5'd1) & ~((5'd2 << K) - 5'd1);                        // levels above K, up to the root
  for (genvar i = 0; i < 5; i++) assign Next[i] = Entry[i][0] & Entry[i][3:1] == 0 & Entry[i][63:54] == 0 & Entry[i][7:6] == 0 & ~Entry[i][4];
  always_comb if (~reset) begin
    inv_state: assert (rtl.WalkerState <= FAULT);
    if (Busy) begin
      inv_env: assert (SATP_REGW[63:60] inside {8, 9, 10} & Priv inside {0, 1} & canonical(SATP_REGW[63:60], VAdr) & (~Data | $onehot({CMOpM, |MemRWM})));
      if (FetchToo & rtl.WalkerState != FAULT) inv_chain: assert (Data & PrivilegeModeW inside {0, 1} & canonical(SATP_REGW[63:60], PCSpillF));
      if (~Data | rtl.ITLBWalkPending) inv_fetch: assert (FetchWalking & rtl.ITLBWalkPending);
      if (rtl.WalkerState != FAULT) inv_which: assert (rtl.DTLBWalkPending == Data & rtl.ITLBWalkPending == (FetchToo | ~Data));
    end else inv_idle: assert (rtl.PTE == 0 & Done == 0 & ReadFault == 0 & ~Wrote & ~WriteFault & ~rtl.DTLBWalkPending & ~rtl.ITLBWalkPending);
    if (rtl.WalkerState != FAULT) inv_late: assert (Faults == 0 | ~Busy | FinishLast);
    if (FinishLast & Busy) inv_last: assert (rtl.WalkerState == 2 * Root & (Faults == 0 | Faults == SpecFaultsLast) & (Faults == 0 | SpecFaultsLast inside {6'h10, 6'h20}) & ~Data);
    if (Walking) begin
      inv_levels: assert (K <= Root & Now == K & Done == Above & ReadFault == 0 & ~Wrote & ~WriteFault);
      inv_next:   assert ((Above & ~(rtl.WalkerState[0] ? 5'd0 : 5'd2 << K) & ~Next) == 0);  // the last one is judged in ADR
      if (K == Root) inv_first: assert (rtl.PTE == 0);
      else           inv_pte:   assert (rtl.PTE == Entry[K + 1] & (rtl.WalkerState[0] | rtl.PageType == K + 1));
      if (rtl.WalkerState[0]) inv_adr:     assert (rtl.hptwwrites.HPTWWriteAdr == Address[K]);
      else if (K != Root)     inv_adrlast: assert (rtl.hptwwrites.HPTWWriteAdr == Address[K + 1]);
    end
    if (rtl.WalkerState == LEAF | rtl.WalkerState == UPDATE_PTE) begin
      inv_done:  assert (Reads == Done & ReadFault == 0 & ~WriteFault & PageType == Level & (Leaf | (Level == 0 | ~Entry[Level][0] | (Entry[Level][2] & ~Entry[Level][1]))));
      inv_entry: assert (PTE == (rtl.WalkerState == LEAF & ~Wrote ? LeafPTE : NewPTE) & (~Wrote | Update) & rtl.hptwwrites.HPTWWriteAdr == Address[Level]);
      if (rtl.WalkerState == UPDATE_PTE) inv_update: assert (Update & ~Wrote);
    end
    if (rtl.WalkerState == FAULT) inv_fault: assert (Reads == Done & Faults == SpecFaults & Faults != 0);
  end
  always_ff @(posedge clk) begin
    if (~reset & Busy) begin
      cov_deep:   cover (Fill & Data & Root == 4 & Level == 0 & Wrote & ~SpecPage);                             // Sv57, five reads, one write
      cov_chain:  cover (Fill & ~Data & FinishData & Leaf & ~SpecPage);                                          // a fetch walk right after a data walk
      cov_pcmoves: cover (Fill & Data & Moved & Leaf & ~SpecPage);                                                // the fetch moves in a walk that is only for M
      cov_werr:   cover (rtl.WalkerState == FAULT & SpecAccess & Wrote & StoreAmoAccessFaultM);
      cov_napot:  cover (Fill & PTE[63] & ~SpecPage & ~Data);
      cov_late:   cover (FinishLast & StoreAmoPageFaultM);                                                       // the one fault outside of FAULT
      cov_wait:   cover (rtl.WalkerState == FAULT & Waits & LoadPageFaultM);
      cov_wrongu: cover (Fill & SpecPage & Leaf & ~Update & Data & PTE[4] & Priv == 1);                          // the entry goes into the TLB and faults there
    end
    if (~Busy) FinishData <= 1'b0; else if (Fill & Data) FinishData <= 1'b1;
  end
  always_ff @(posedge clk) begin
    FinishLast     <= ~reset & Fill;
    SpecFaultsLast <= SpecFaults;
  end
endmodule
