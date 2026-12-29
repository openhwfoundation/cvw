///////////////////////////////////////////
// tlb_leaf.sv
//
// Purpose: What a leaf page-table entry says about one access: the fault, the update of A and D, the memory type and the address
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// Beside tlb.sv in tlb_refine.sv, and beside Sail as a part of walk_spec.sv in walk_equiv.sv.  The entry is valid (V = 1): hptw.sv never writes another one into a TLB.

module tlb_leaf import cvw::*; #(parameter cvw_t P, ITLB = 0) (
  input  logic [P.XLEN-1:0]    PTE,
  input  logic [2:0]           PageType,             // 0 is a 4 KiB page, 4 is a 256 TiB page
  input  logic [P.XLEN-1:0]    VAdr,
  input  logic                 STATUS_MXR, STATUS_SUM, ENVCFG_PBMTE, ENVCFG_ADUE,
  input  logic [1:0]           EffectivePrivilegeModeW,
  input  logic                 ReadAccess, WriteAccess,
  input  logic [3:0]           CMOpM,
  output logic                 PageFault, UpdateDA,
  output logic [1:0]           PBMemoryType,
  output logic [P.PA_BITS-1:0] PAdr
);
  logic [43:0]                 PPN, Mask;
  logic                        D, A, U, X, W, R, N;
  logic                        Readable, Writes, BadEntry, BadUser, BadAccess, NeedsUpdate;

  assign {D, A} = PTE[7:6];
  assign {U, X, W, R} = PTE[4:1];
  assign N    = PTE[63];
  assign PPN  = PTE[53:10];
  assign Mask = PageType == 0 ? (N ? 44'hF : 44'h0) : ~(44'hFFFFFFFFFFF << (9 * PageType));    // page number bits that are part of the offset

  assign Readable    = R | (X & STATUS_MXR);
  assign Writes      = WriteAccess | CMOpM[3];
  assign BadEntry    = (|PTE[60:54]) | (W & ~R) | (PTE[62:61] == 3) | (PTE[62:61] != 0 & ~ENVCFG_PBMTE)
                     | (N ? PageType != 0 | PPN[3:0] != 4'b1000 : (PPN & Mask) != 0);
  assign BadUser     = EffectivePrivilegeModeW == P.U_MODE ? ~U : U & (ITLB | ~STATUS_SUM);
  assign BadAccess   = ITLB ? ~X : ((ReadAccess | (|CMOpM[2:0])) & ~Readable) | (Writes & ~W);
  assign NeedsUpdate = ~A | (Writes & ~ITLB & ~D);
  assign PageFault    = BadEntry | BadUser | BadAccess | (NeedsUpdate & ~ENVCFG_ADUE);
  assign UpdateDA     = ~PageFault & NeedsUpdate;
  assign PBMemoryType = PTE[62:61];
  assign PAdr         = {(PPN & ~Mask) | (VAdr[55:12] & Mask), VAdr[11:0]};
endmodule
