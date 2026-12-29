///////////////////////////////////////////
// hit_equiv.sv
//
// Purpose: Prove that a translation from the TLB is the walk of walk_spec.sv over the page tables that filled the entry
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////


// Combinational.  Walk 1 filled the entry.  Access 2 has any address on the same page, any kind, any privilege mode and any
// status bits, and hits the entry.  Its page tables are those that walk 1 read, with the A and D bits that walk 1 wrote.

`include "config.vh"
import cvw::*;
`include "parameter-defs.vh"

module hit_equiv (
  input logic [63:0]      SATP, VAdr1, VAdr2,
  input logic             MXR1, SUM1, PBMTE1, ADUE1, MXR2, SUM2, PBMTE2, ADUE2,
  input logic [1:0]       Priv1, Priv2, Access1, Access2,          // {read, write}
  input logic [3:0]       CMOp1, CMOp2,
  input logic             Fetch,                                   // the two TLBs are separate
  input logic [4:0][63:0] PTE1,
  input logic [4:0]       ReadFault,
  input logic             WriteFault1, WriteFault2
);
  logic                   Page1, Bad1, Leaf1, Update1, Page2, Bad2, Leaf2, Update2, Covers, Fill;
  logic [55:0]            PAdr1, PAdr2, HitPAdr, IPAdr, DPAdr;
  logic [1:0]             Type1, Type2, HitType, IType, DType;
  logic [4:0]             Reads1, Reads2;
  logic [4:0][55:0]       Address1, Address2;
  logic [2:0]             Level1, Level2;
  logic [63:0]            LeafPTE1, NewPTE1, LeafPTE2, NewPTE2, Entry;
  logic [4:0][63:0]       PTE2;
  logic                   HitPage, HitUpdate, IPage, DPage, IUpdate, DUpdate;

  walk_spec #(P) walk1(.SATP_REGW(SATP), .VAdr(VAdr1), .STATUS_MXR(MXR1), .STATUS_SUM(SUM1), .ENVCFG_PBMTE(PBMTE1), .ENVCFG_ADUE(ADUE1), .Priv(Priv1),
    .Fetch, .Read(Access1[1]), .Write(Access1[0]), .CMOp(CMOp1), .PTE(PTE1), .ReadFault, .WriteFault(WriteFault1), .PageFault(Page1), .AccessFault(Bad1),
    .PAdr(PAdr1), .PBMemoryType(Type1), .Reads(Reads1), .Address(Address1), .Leaf(Leaf1), .Update(Update1), .Level(Level1), .LeafPTE(LeafPTE1), .NewPTE(NewPTE1));
  // hptw_refine.sv, thm_fill_*: what goes into the TLB
  assign Entry = NewPTE1;
  assign Fill  = Leaf1 & ~Bad1 | Page1 & ~Bad1 & Reads1[0] & Entry[0] & Entry[3:1] == 0;
  for (genvar i = 0; i < 5; i++) assign PTE2[i] = Level1 == i ? Entry : PTE1[i];
  walk_spec #(P) walk2(.SATP_REGW(SATP), .VAdr(VAdr2), .STATUS_MXR(MXR2), .STATUS_SUM(SUM2), .ENVCFG_PBMTE(PBMTE2), .ENVCFG_ADUE(ADUE2), .Priv(Priv2),
    .Fetch, .Read(Access2[1]), .Write(Access2[0]), .CMOp(CMOp2), .PTE(PTE2), .ReadFault, .WriteFault(WriteFault2), .PageFault(Page2), .AccessFault(Bad2),
    .PAdr(PAdr2), .PBMemoryType(Type2), .Reads(Reads2), .Address(Address2), .Leaf(Leaf2), .Update(Update2), .Level(Level2), .LeafPTE(LeafPTE2), .NewPTE(NewPTE2));
  // tlb_refine.sv: what the TLB answers
  tlb_leaf #(P, 1) ihit(.PTE(Entry), .PageType(Level1), .VAdr(VAdr2), .STATUS_MXR(MXR2), .STATUS_SUM(SUM2), .ENVCFG_PBMTE(PBMTE2), .ENVCFG_ADUE(ADUE2), .EffectivePrivilegeModeW(Priv2),
    .ReadAccess(Access2[1]), .WriteAccess(Access2[0]), .CMOpM(CMOp2), .PageFault(IPage), .UpdateDA(IUpdate), .PBMemoryType(IType), .PAdr(IPAdr));
  tlb_leaf #(P, 0) dhit(.PTE(Entry), .PageType(Level1), .VAdr(VAdr2), .STATUS_MXR(MXR2), .STATUS_SUM(SUM2), .ENVCFG_PBMTE(PBMTE2), .ENVCFG_ADUE(ADUE2), .EffectivePrivilegeModeW(Priv2),
    .ReadAccess(Access2[1]), .WriteAccess(Access2[0]), .CMOpM(CMOp2), .PageFault(DPage), .UpdateDA(DUpdate), .PBMemoryType(DType), .PAdr(DPAdr));
  assign {HitPage, HitUpdate, HitType, HitPAdr} = Fetch ? {IPage, IUpdate, IType, IPAdr} : {DPage, DUpdate, DType, DPAdr};
  tlb_covers #(P) covers(.KeyVPN(VAdr1[56:12]), .Page(VAdr2[56:12]), .KeyASID(16'b0), .ASID(16'b0), .PTE_G(1'b0), .Napot(Entry[63] & Entry[13:10] == 4'b1000), .PageType(Level1), .Covers);

  logic                   Canonical2;
  assign Canonical2 = SATP[63:60] == 8 ? VAdr2[63:39] == {25{VAdr2[38]}} : SATP[63:60] == 9 ? VAdr2[63:48] == {16{VAdr2[47]}} : VAdr2[63:57] == {7{VAdr2[56]}};
  always_comb begin
    req_mode:   assume (SATP[63:60] inside {8, 9, 10} & Priv1 inside {0, 1} & Priv2 inside {0, 1});
    req_access: assume (Fetch ? {Access1, Access2, CMOp1, CMOp2} == 0 : $onehot({CMOp1, |Access1}) & $onehot({CMOp2, |Access2}));
  end
  always_comb if (Fill & Covers & Canonical2) begin
    thm_walk:    assert (Reads2 == Reads1 & Level2 == Level1 & LeafPTE2 == Entry);
    thm_fault:   assert (HitPage == Page2);
    thm_update:  assert (HitUpdate == Update2);          // then a new walk follows, and the TLB's answer is not used
    if (~HitPage) thm_address: assert (HitPAdr == PAdr2 & HitType == Type2);
    if (~HitUpdate) thm_noaccess: assert (~Bad2);
    // The entries are at the same places, except that all 16 entries of a NAPOT page count as one
    for (int i = 0; i < 5; i++) if (Reads1[i]) if ((Address1[i] ^ Address2[i]) != 0) assert (i == 0 & Entry[63] & (Address1[i] ^ Address2[i]) < 128);
  end
  always_comb begin
    cov_update: cover (Fill & Covers & Canonical2 & HitUpdate & Level1 == 0 & SATP[63:60] == 10);
    cov_giant:  cover (Fill & Covers & Canonical2 & ~HitPage & Level1 == 4 & VAdr1[55:40] != VAdr2[55:40]);
    cov_napot:  cover (Fill & Covers & Canonical2 & ~HitPage & Entry[63] & VAdr1[15:12] != VAdr2[15:12]);
    cov_bad:    cover (Fill & ~Leaf1 & Covers & Canonical2);
    cov_priv:   cover (Fill & Covers & Canonical2 & Page1 & ~Page2 & Priv1 != Priv2 & Update1 == 0);
  end
endmodule
