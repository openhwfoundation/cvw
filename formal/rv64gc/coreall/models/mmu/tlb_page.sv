///////////////////////////////////////////
// tlb_page.sv
//
// Purpose: What a TLB may hold for one page and one ASID: the last entry written for it since the last flush that covers it
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////


module tlb_page import cvw::*; #(parameter cvw_t P) (
  input  logic                   clk, reset,
  input  logic [P.VPN_BITS-1:0]  Page,                 // the tracked page and ASID, which never change
  input  logic [P.ASID_BITS-1:0] ASID,
  input  logic [P.ASID_BITS-1:0] SATP_ASID,
  input  logic [P.VPN_BITS-1:0]  VPN,
  input  logic [P.XLEN-1:0]      PTE,
  input  logic [2:0]             PageTypeWriteVal,
  input  logic                   TLBWrite, TLBFlush, TLBFlushAll,
  output logic                   Has,                  // there may be an entry; the TLB may drop it at any time
  output logic [P.XLEN-1:0]      HasPTE,
  output logic [2:0]             HasType
);
  logic                          Covers;
  tlb_covers #(P) covers(.KeyVPN(VPN), .KeyASID(SATP_ASID), .PTE_G(PTE[5]), .Napot(PTE[63] & PTE[13:10] == 4'b1000), .PageType(PageTypeWriteVal), .Page, .ASID, .Covers);
  always_ff @(posedge clk)
    if (reset) Has <= 1'b0;
    else if (TLBWrite & Covers) begin
      Has     <= 1'b1;
      HasPTE  <= PTE;
      HasType <= PageTypeWriteVal;
    end else if (TLBFlush & (TLBFlushAll | ~HasPTE[5])) Has <= 1'b0;
endmodule

// An entry covers a page when all page number bits above its size agree, and its ASID does or it is global
module tlb_covers import cvw::*; #(parameter cvw_t P) (
  input  logic [P.VPN_BITS-1:0]  KeyVPN, Page,
  input  logic [P.ASID_BITS-1:0] KeyASID, ASID,
  input  logic                   PTE_G, Napot,
  input  logic [2:0]             PageType,
  output logic                   Covers
);
  logic [P.VPN_BITS-1:0]         Mask;
  assign Mask   = PageType == 0 ? (Napot ? 45'hF : 45'h0) : ~(45'h1FFFFFFFFFFF << (9 * PageType));
  assign Covers = ((KeyVPN ^ Page) & ~Mask) == 0 & (KeyASID == ASID | PTE_G);
endmodule
