///////////////////////////////////////////
// walk_equiv.sv
//
// Purpose: Prove that walk_spec.sv is Sail's translateAddr, for any page tables
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////


// Combinational: any address, access, privilege mode U or S, and any entry or fault at each level.
// The page tables are the registers of sail/tables.sail, which also record what Sail reads, writes and puts into its TLB.

`include "config.vh"
import cvw::*;
`include "parameter-defs.vh"

module walk_equiv (
  input logic [63:0]      VAdr,
  input logic [3:0]       Kind, Op, OneCMO,    // see w_access in sail/mmu.sail
  input logic [1:0]       Priv
);
  logic [73:0]            Sail;
  logic [7:0]             Result;
  logic [1:0]             SailType;
  logic [63:0]            SailPAdr;
  `include "sail_state.svh"
  sail_toplevel sail_globals(.arg0(VAdr), .arg1(Kind), .arg2(Op), .arg3(Priv), .sail_return(Sail), .*);
  assign {Result, SailType, SailPAdr} = Sail;

  logic                   Fetch, Read, Write;
  logic [3:0]             CMOp;
  logic [4:0][63:0]       PTE;
  logic                   PageFault, AccessFault, Leaf, Update;
  logic [P.PA_BITS-1:0]   PAdr;
  logic [1:0]             PBMemoryType;
  logic [4:0]             Reads;
  logic [4:0][55:0]       Address;
  logic [2:0]             Level;
  logic [63:0]            LeafPTE, NewPTE;
  assign Fetch = Kind == 0;
  assign Read  = Kind inside {1, 3, 5};
  assign Write = Kind inside {2, 4, 5};
  assign CMOp  = Kind == 6 ? OneCMO : Kind == 7 ? 4'b1000 : 4'b0000;
  for (genvar i = 0; i < 5; i++) assign PTE[i] = in_w_pte[i];
  walk_spec #(P) spec(.SATP_REGW(in_satp), .VAdr, .STATUS_MXR(in_mstatus.bits[19]), .STATUS_SUM(in_mstatus.bits[18]),
    .ENVCFG_PBMTE(in_menvcfg.bits[62]), .ENVCFG_ADUE(in_menvcfg.bits[61]), .Priv, .Fetch, .Read, .Write, .CMOp,
    .PTE, .ReadFault(in_w_error), .WriteFault(in_w_wrerror), .PageFault, .AccessFault, .PAdr, .PBMemoryType,
    .Reads, .Address, .Leaf, .Update, .Level, .LeafPTE, .NewPTE);

  always_comb begin
    req_codes: assume (Kind <= 7 & Op <= 8 & OneCMO inside {4'b0001, 4'b0010, 4'b0100} & Priv inside {0, 1});
    req_mode:  assume (in_satp[63:60] inside {8, 9, 10});
    req_xl:    assume (in_mstatus.bits[35:32] == 4'b1010);     // SXL and UXL: 64 bits, read-only in Wally
    req_misa:  assume (in_misa.bits == {2'b10, 36'b0, P.MISA[25:0]});    // a constant in csrm.sv
    req_ukte:  assume (~in_senvcfg.bits[8]);                   // UKTE: read-only 0 without Svukte
    req_ss:    assume (~in_menvcfg.bits[3]);                   // SSE: there are no shadow stacks, so it is read-only 0
  end
  always_comb begin
    thm_never:   assert (~sail_have_exception);
    thm_fault:   assert (Result == (AccessFault ? (Fetch ? 8'h81 : Read & ~Write ? 8'h85 : 8'h87)
                                  : PageFault   ? (Fetch ? 8'h8C : Read & ~Write ? 8'h8D : 8'h8F) : 8'h00));
    thm_onefault: assert (~(PageFault & AccessFault));
    if (Result == 0) thm_adr: assert (SailPAdr == {8'b0, PAdr} & SailType == PBMemoryType);
    thm_reads:   assert (out_w_reads == Reads);
    thm_write:   assert (out_w_wrote == Update);
    if (Update)  thm_written: assert (out_w_wraddress == {8'b0, Address[Level]} & out_w_wrdata == NewPTE);
    // Sail's TLB gets an entry only if the access succeeds; Wally's also gets a leaf that does not allow it
    thm_filled:  assert (out_w_filled == (Result == 0));
    if (out_w_filled) thm_fill: assert (Leaf & out_w_fillpte == NewPTE & out_w_filllevel == Level);
  end
  for (genvar i = 0; i < 5; i++) begin : level
    always_comb if (Reads[i]) thm_address: assert (out_w_address[i] == {8'b0, Address[i]});
  end
  always_comb begin
    cov_57:      cover (Result == 0 & Reads == 5'b11111 & Update);
    cov_giant:   cover (Result == 0 & Reads == 5'b10000 & SailType == 2);
    cov_napot:   cover (Result == 0 & LeafPTE[63] & in_satp[63:60] == 8);
    cov_wrerr:   cover (Result == 8'h87 & Update);
    cov_pointer: cover (PageFault & Reads[0] & PTE[0][3:0] == 4'b0001);
    cov_high:    cover (Result == 0 & VAdr[63] & Fetch);
  end
endmodule
