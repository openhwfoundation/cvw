///////////////////////////////////////////
// tlb_refine.sv
//
// Purpose: Prove that tlb.sv answers a lookup with the last entry written for that page and ASID since the last flush that covers it
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// SIDE is 1 for the instruction TLB and 0 for the data TLB; both have 32 entries.

`include "config.vh"
import cvw::*;
`include "parameter-defs.vh"
`ifndef SIDE
 `define SIDE 0
`endif

module tlb_refine (
  input logic                     clk, reset,
  input logic [P.SVMODE_BITS-1:0] SATP_MODE,
  input logic [P.ASID_BITS-1:0]   SATP_ASID,
  input logic                     STATUS_MXR, STATUS_SUM, STATUS_MPRV, ENVCFG_PBMTE, ENVCFG_ADUE,
  input logic [1:0]               STATUS_MPP, EffectivePrivilegeModeW,
  input logic                     ReadAccess, WriteAccess, DisableTranslation,
  input logic [3:0]               CMOpM,
  input logic [P.XLEN-1:0]        VAdr, PTE,
  input logic [2:0]               PageTypeWriteVal,
  input logic                     TLBWrite, TLBFlush, TLBFlushAll,
  input logic [P.VPN_BITS-1:0]    AnyPage,
  input logic [P.ASID_BITS-1:0]   AnyASID
);
  localparam                      ENTRIES = `SIDE ? P.ITLB_ENTRIES : P.DTLB_ENTRIES;
  logic [P.PA_BITS-1:0]           TLBPAdr, LeafPAdr;
  logic                           TLBMiss, Translate, TLBPageFault, UpdateDA, LeafPageFault, LeafUpdateDA;
  logic [1:0]                     PBMemoryType, LeafPBMemoryType;
  logic [P.VPN_BITS-1:0]          Page, VPN;
  logic [P.ASID_BITS-1:0]         ASID;
  logic                           Has, Lookup, Canonical, Filled, Quiet, Started = 1'b0;
  logic [P.XLEN-1:0]              HasPTE;
  logic [2:0]                     HasType;

  tlb #(.P(P), .TLB_ENTRIES(ENTRIES), .ITLB(`SIDE)) rtl(.*);
  // The page and ASID are arbitrary, and stay the same after the first cycle, which is a reset
  always_ff @(posedge clk) begin
    if (~Started) begin Page <= AnyPage; ASID <= AnyASID; end
    Started <= 1'b1;
  end
  assign VPN = VAdr[56:12];
  tlb_page #(P) page(.*);
  tlb_leaf #(P, `SIDE) leaf(.PTE(HasPTE), .PageType(HasType), .PageFault(LeafPageFault), .UpdateDA(LeafUpdateDA), .PBMemoryType(LeafPBMemoryType), .PAdr(LeafPAdr), .*);

  // The address is a sign extension of the bits that this mode translates
  assign Canonical = SATP_MODE == P.SV39 ? VAdr[63:39] == {25{VAdr[38]}} : SATP_MODE == P.SV48 ? VAdr[63:48] == {16{VAdr[47]}} : VAdr[63:57] == {7{VAdr[56]}};
  assign Lookup    = Translate & (ReadAccess | WriteAccess | (|CMOpM));

  // Requirements on the walker, the LSU and the IFU (stage 5)
  always_comb begin
    first_reset: assume (reset | Started);
  end
  tlb_rules #(1, `SIDE) ports(.*);                                             // proved for the DTLB in lsu_walk.sv, for the ITLB in ifu_walk.sv
  entry_rules entry_in(.*, .PageType(PageTypeWriteVal));                       // proved in hptw_refine.sv
`ifdef SAMEMODE
  logic [3:0] FillMode;
  logic       Empty;
  mode_rule t5(.*);                                                            // T5, a requirement on software
`endif

  // Each entry that covers the page is the one that was written last for it
  logic [ENTRIES-1:0]             Holds;
  for (genvar i = 0; i < ENTRIES; i++) begin : entry
    logic        Valid, Covers, G;
    logic [2:0]  PageType;
    logic [57:0] Line;
    logic [60:0] Key;
    assign Valid    = rtl.tlbcam.camlines[i].Valid;
    assign PageType = rtl.tlbcam.camlines[i].PageType;
    assign Key      = rtl.tlbcam.camlines[i].Key;
    assign Line     = rtl.tlbram.tlbramline[i].genblk1.ptereg;
    tlb_covers #(P) covers(.KeyVPN(Key[44:0]), .KeyASID(Key[60:45]), .PTE_G(Line[5]), .Napot(Line[57] & Line[13:10] == 4'b1000), .PageType, .Page, .ASID, .Covers);
    assign Holds[i] = Valid & Covers;
    logic [122:0] Contents, LastContents;                    // of a valid entry
    assign Contents = {Valid, Valid ? {PageType, Line, Key} : 122'b0};
    always_ff @(posedge clk) LastContents <= Contents;
    always_comb if (~reset & Quiet) thm_keep: assert (Contents == LastContents);
    always_comb if (~reset & Valid) begin
      if (Covers) inv_holds: assert (Has & PageType == HasType & Line == {HasPTE[63:61], |HasPTE[60:54], HasPTE[53:0]});
      inv_type: assert (PageType <= 4);
`ifdef SAMEMODE
      inv_size: assert ({1'b0, PageType} <= FillMode - 6);
      inv_key:  assert (~Empty & FillMode inside {4'd8, 4'd9, 4'd10} & (FillMode == 8 ? Key[44:27] == {18{Key[26]}} : FillMode == 9 ? Key[44:36] == {9{Key[35]}} : 1'b1));
`endif
    end
  end
  always_comb if (~reset) begin
    inv_one: assert ($onehot0(Holds));
    if (Filled) inv_filled: assert (|Holds);
    inv_has: assert (~Has | (HasPTE[0] & HasType <= 4));
    inv_lru: assert (~(&rtl.lru.RUBits));
  end
  // the entry written last is there until the next write or flush
  logic Flushed, Emptied;
  always_ff @(posedge clk) begin
    Filled  <= ~reset & ~TLBFlush & (TLBWrite ? page.Covers : Filled);
    Flushed <= ~reset & TLBFlush;
    Emptied <= reset | TLBFlushAll | Emptied & ~TLBWrite;
  end

  // The answers depend only on the inputs and the valid entries: thm_keep, thm_same, and build.sh checks that they do not use the LRU bits
  logic [P.XLEN+40:0]             Inputs, LastInputs;
  logic [P.PA_BITS+4:0]           Answer, LastAnswer;
  assign Inputs = {SATP_MODE, SATP_ASID, STATUS_MXR, STATUS_SUM, ENVCFG_PBMTE, ENVCFG_ADUE, EffectivePrivilegeModeW, ReadAccess, WriteAccess, CMOpM, DisableTranslation, TLBFlush, VAdr};
  assign Answer = {TLBMiss, TLBPageFault, UpdateDA, PBMemoryType, TLBPAdr};
  always_ff @(posedge clk) begin
    {LastInputs, LastAnswer} <= {Inputs, Answer};
    Quiet <= ~reset & ~TLBWrite & ~TLBFlush;
  end

  always_comb if (~reset) begin
    if (Quiet & Inputs == LastInputs)  thm_same: assert (Answer == LastAnswer);
    if (~Translate) thm_off: assert (~TLBMiss & ~TLBPageFault & ~UpdateDA & PBMemoryType == 0);
    if (TLBPageFault) thm_faultonly: assert (~UpdateDA);
    if (Translate & ~Lookup) thm_noaccess: assert (~TLBMiss & ~UpdateDA);        // TLBPageFault can be 1; mmu.sv uses it only with an access
    if (Lookup & ~Canonical) thm_canonical: assert (TLBPageFault & ~TLBMiss & ~UpdateDA);
    if (Lookup & Canonical & TLBFlush)  thm_flush: assert (TLBMiss);
    if (Emptied) inv_emptied: assert (~Has);
    if (Lookup & Canonical & VPN == Page & SATP_ASID == ASID & Emptied) thm_emptied: assert (TLBMiss);      // after a fence with rs2 = x0
    if (Lookup & TLBMiss) thm_miss: assert (~TLBPageFault & ~UpdateDA & PBMemoryType == 0);
    if (Lookup & Canonical & VPN == Page & SATP_ASID == ASID & ~TLBMiss) begin
      thm_has:    assert (Has);                                           // no entry, no hit
      thm_fault:  assert (TLBPageFault == LeafPageFault);
      thm_update: assert (UpdateDA == LeafUpdateDA);
      thm_type:   assert (TLBPageFault | PBMemoryType == LeafPBMemoryType);
      thm_padr:   assert (TLBPageFault | TLBPAdr == LeafPAdr);
    end
    if (Lookup & Canonical & VPN == Page & SATP_ASID == ASID & Filled & ~TLBFlush) thm_fill: assert (~TLBMiss);
  end
  logic Hit;
  assign Hit = ~reset & Lookup & Canonical & VPN == Page & SATP_ASID == ASID & ~TLBMiss & ~TLBPageFault;
  always_comb begin
    cov_napot:  cover (Hit & HasPTE[63] & VAdr[15:12] == 4'd5 & PTE[5]);
    cov_peta:   cover (Hit & HasType == 4 & VAdr[63] & UpdateDA);
    cov_global: cover (Hit & HasPTE[5] & SATP_MODE == P.SV48 & rtl.tlbcam.camlines[1].Valid & rtl.tlbcam.camlines[1].Key[60:45] != SATP_ASID & Holds[1]);
    cov_kept:   cover (Hit & HasPTE[5] & Flushed);                                   // a global entry survives a fence with an ASID
    cov_drop:   cover (~reset & Has & ~TLBWrite & Holds == 0);                               // replaced
    cov_fault:  cover (~reset & Lookup & Canonical & ~TLBMiss & TLBPageFault & STATUS_MXR & HasPTE[3:1] == 3'b100 & ~HasPTE[4] & HasPTE[62:61] == 2'b01 & VPN == Page);
  end
`ifdef ONMODEL
  `include "tlb_on.svh"
`endif
endmodule
