///////////////////////////////////////////
// tlb_pbmt.sv
//
// Purpose: The RTL's TLB gives a memory type only after an entry with one was written since reset: the rule that patch.py adds to tlb_on_model.sv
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

// every input has any value in every cycle, reset too
module tlb_pbmt #(parameter ITLB = 0, TLB_ENTRIES = ITLB ? P.ITLB_ENTRIES : P.DTLB_ENTRIES) (
  input logic                     clk, reset,
  input logic [P.SVMODE_BITS-1:0] SATP_MODE,
  input logic [P.ASID_BITS-1:0]   SATP_ASID,
  input logic                     STATUS_MXR, STATUS_SUM, STATUS_MPRV,
  input logic [1:0]               STATUS_MPP,
  input logic                     ENVCFG_PBMTE, ENVCFG_ADUE,
  input logic [1:0]               EffectivePrivilegeModeW,
  input logic                     ReadAccess, WriteAccess,
  input logic [3:0]               CMOpM,
  input logic                     DisableTranslation,
  input logic [P.XLEN-1:0]        VAdr, PTE,
  input logic [2:0]               PageTypeWriteVal,
  input logic                     TLBWrite, TLBFlush, TLBFlushAll
);
  logic [P.PA_BITS-1:0]           TLBPAdr;
  logic                           TLBMiss, Translate, TLBPageFault, UpdateDA;
  logic [1:0]                     PBMemoryType;
  tlb #(P, TLB_ENTRIES, ITLB) rtl(.*);

  logic Started = 1'b0, Typed;                         // Typed has the same text as in patch.py
  always_ff @(posedge clk) Typed <= ~reset & (Typed | TLBWrite & PTE[62:61] != 2'b00);
  always_ff @(posedge clk) Started <= 1'b1;
  always_comb if (~Started) asm_reset: assume (reset);

  logic [TLB_ENTRIES-1:0] Has;                         // the entry has a memory type
  for (genvar i = 0; i < TLB_ENTRIES; i++) begin : line
    assign Has[i] = rtl.tlbram.tlbramline[i].line[62:61] != 2'b00;
  end
  always_comb if (Started) begin
    if (~reset & ~Typed) thm_typed: assert (PBMemoryType == 2'b00);
    if (~reset & ~Typed) inv_lines: assert (Has == '0);
  end
  always_comb if (Started) cov_typed: cover (~reset & Typed & PBMemoryType == 2'b10);
endmodule
