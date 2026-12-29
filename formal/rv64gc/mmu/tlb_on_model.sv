///////////////////////////////////////////
// tlb_on_model.sv
//
// Purpose: Takes the place of src/mmu/tlb/tlb.sv in a proof with translation on: anything that section 3 of CONTRACT.md allows
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////


// Everything here is proved in tlb_refine.sv for one arbitrary page and ASID, so for all of them.

module tlb import cvw::*; #(parameter cvw_t P, parameter TLB_ENTRIES = 8, ITLB = 0) (
  input  logic                     clk, reset,
  input  logic [P.SVMODE_BITS-1:0] SATP_MODE,
  input  logic [P.ASID_BITS-1:0]   SATP_ASID,
  input  logic                     STATUS_MXR, STATUS_SUM, STATUS_MPRV,
  input  logic [1:0]               STATUS_MPP,
  input  logic                     ENVCFG_PBMTE, ENVCFG_ADUE,
  input  logic [1:0]               EffectivePrivilegeModeW,
  input  logic                     ReadAccess, WriteAccess,
  input  logic [3:0]               CMOpM,
  input  logic                     DisableTranslation,
  input  logic [P.XLEN-1:0]        VAdr, PTE,
  input  logic [2:0]               PageTypeWriteVal,
  input  logic                     TLBWrite, TLBFlush, TLBFlushAll,
  output logic [P.PA_BITS-1:0]     TLBPAdr,
  output logic                     TLBMiss, Translate, TLBPageFault, UpdateDA,
  output logic [1:0]               PBMemoryType
);
  logic                     Lookup, Canonical, Kept, Same, Filled, Covers, Emptied;
  logic [P.XLEN+40:0]       Inputs, KeptInputs;
  logic [P.PA_BITS+4:0]     AnyAnswer, KeptAnswer, Answer, LeafAnswer;
  logic [P.XLEN-1:0]        FillPTE;
  logic [2:0]               FillType;
  logic [44:0]              FillVPN;
  logic [15:0]              FillASID;

  assign Translate = SATP_MODE != 0 & EffectivePrivilegeModeW != P.M_MODE & ~DisableTranslation;
  assign Lookup    = Translate & (ReadAccess | WriteAccess | (|CMOpM));
  assign Canonical = SATP_MODE == P.SV39 ? VAdr[63:39] == {25{VAdr[38]}} : SATP_MODE == P.SV48 ? VAdr[63:48] == {16{VAdr[47]}} : VAdr[63:57] == {7{VAdr[56]}};

  // the last lookup gives the same answer until something is written or flushed, also after a walk for the other TLB
  assign Inputs = {SATP_MODE, SATP_ASID, STATUS_MXR, STATUS_SUM, ENVCFG_PBMTE, ENVCFG_ADUE, EffectivePrivilegeModeW, ReadAccess, WriteAccess, CMOpM, DisableTranslation, TLBFlush, VAdr};
  assign Same   = Kept & Inputs == KeptInputs;
  any #(P.PA_BITS+5) anyanswer(AnyAnswer);
  always_ff @(posedge clk) begin
    if (~DisableTranslation) {KeptInputs, KeptAnswer} <= {Inputs, TLBMiss, TLBPageFault, UpdateDA, PBMemoryType, TLBPAdr};
    Kept   <= ~reset & ~TLBWrite & ~TLBFlush & (Kept | ~DisableTranslation);
    Emptied <= reset | TLBFlushAll | Emptied & ~TLBWrite;                        // no entry is left, so every lookup misses
    Filled <= ~reset & ~TLBFlush & (TLBWrite | Filled);
    if (TLBWrite) {FillPTE, FillType, FillVPN, FillASID} <= {PTE, PageTypeWriteVal, VAdr[56:12], SATP_ASID};
  end

  // the entry written last is there until the next write or flush
  tlb_covers #(P) covers(.KeyVPN(FillVPN), .KeyASID(FillASID), .PTE_G(FillPTE[5]), .Napot(FillPTE[63] & FillPTE[13:10] == 4'b1000), .PageType(FillType),
    .Page(VAdr[56:12]), .ASID(SATP_ASID), .Covers);
  assign LeafAnswer[P.PA_BITS+4] = 1'b0;
  tlb_leaf #(P, ITLB) leaf(.PTE(FillPTE), .PageType(FillType), .VAdr, .STATUS_MXR, .STATUS_SUM, .ENVCFG_PBMTE, .ENVCFG_ADUE, .EffectivePrivilegeModeW, .ReadAccess, .WriteAccess,
    .CMOpM, .PageFault(LeafAnswer[P.PA_BITS+3]), .UpdateDA(LeafAnswer[P.PA_BITS+2]), .PBMemoryType(LeafAnswer[P.PA_BITS+1:P.PA_BITS]), .PAdr(LeafAnswer[P.PA_BITS-1:0]));

  assign Answer = Same ? KeptAnswer : Lookup & Canonical & ~TLBFlush & Filled & Covers ? LeafAnswer : AnyAnswer;     // thm_fill and thm_has say no more
  always_comb begin
    {TLBMiss, TLBPageFault, UpdateDA, PBMemoryType, TLBPAdr} = Answer;
    if (~Translate)            {TLBMiss, TLBPageFault, UpdateDA} = '0;
    else if (~Lookup)          {TLBMiss, UpdateDA} = '0;
    else if (~Canonical)       {TLBMiss, TLBPageFault, UpdateDA} = 3'b010;
    else if (TLBFlush | Emptied & ~Same) TLBMiss = 1'b1;
    if (Lookup & TLBMiss)      {TLBPageFault, UpdateDA, PBMemoryType} = '0;
    if (TLBPageFault)          UpdateDA = 1'b0;
    if (Translate & TLBPageFault & ~Same) {PBMemoryType, TLBPAdr} = AnyAnswer[P.PA_BITS+1:0];     // not promised with a fault
    if (~Translate)            PBMemoryType = '0;
  end
endmodule
