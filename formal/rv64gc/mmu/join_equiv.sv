///////////////////////////////////////////
// join_equiv.sv
//
// Purpose: Prove that every translation from a TLB is the walk over the page tables of one moment since the last fence that covers it
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////


// It joins the other proofs: a walk fills a TLB as hptw_refine.sv proves, the TLB answers as tlb_refine.sv proves, walk_spec.sv is Sail's
// translateAddr (walk_equiv.sv), and all entries of a walk are read at one moment (lsu_walk.sv, thm_frozen).  The page tables are arbitrary at every walk.

`include "config.vh"
import cvw::*;
`include "parameter-defs.vh"

module join_equiv (
  input logic              clk, reset, AnyFetch,
  input logic [44:0]       AnyPage,
  input logic [15:0]       AnyASID,
  // a walk that ends now, and the page tables now
  input logic              Walk,
  input logic [63:0]       SATP_REGW, VAdr1,
  input logic              MXR, SUM, PBMTE, ADUE,
  input logic [1:0]        Priv1, Access1,             // {read, write}
  input logic [3:0]        CMOp1,
  input logic [4:0][63:0]  PTE1,
  input logic [4:0]        ReadFault,
  input logic              WriteFault1, WriteFault2,
  // a fence in M
  input logic              Fence, StallMQ,
  input logic [31:0]       InstrM,
  input logic [63:0]       Rs1M, Rs2M,
  input logic [1:0]        PrivilegeModeW,
  input logic              STATUS_TVM,
  // an access that hits
  input logic              Hit,
  input logic [63:0]       VAdr2,
  input logic [1:0]        Priv2, Access2,
  input logic [3:0]        CMOp2
);
  logic                    Started = 1'b0, Fetch;
  logic [44:0]             Page;                       // the tracked page and address space, any
  logic [15:0]             ASID;
  always_ff @(posedge clk) begin
    if (~Started) {Fetch, Page, ASID} <= {AnyFetch, AnyPage, AnyASID};
    Started <= 1'b1;
  end

  // Walk 1 fills the TLB (hptw_refine.sv, thm_fill_*)
  logic                    Page1, Bad1, Leaf1, Update1, Fill, FillCovers;
  logic [55:0]             PAdr1;
  logic [1:0]              Type1;
  logic [4:0]              Reads1;
  logic [4:0][55:0]        Address1;
  logic [2:0]              Level1;
  logic [63:0]             LeafPTE1, NewPTE1;
  walk_spec #(P) walk1(.SATP_REGW, .VAdr(VAdr1), .STATUS_MXR(MXR), .STATUS_SUM(SUM), .ENVCFG_PBMTE(PBMTE), .ENVCFG_ADUE(ADUE), .Priv(Priv1),
    .Fetch, .Read(Access1[1]), .Write(Access1[0]), .CMOp(CMOp1), .PTE(PTE1), .ReadFault, .WriteFault(WriteFault1), .PageFault(Page1), .AccessFault(Bad1),
    .PAdr(PAdr1), .PBMemoryType(Type1), .Reads(Reads1), .Address(Address1), .Leaf(Leaf1), .Update(Update1), .Level(Level1), .LeafPTE(LeafPTE1), .NewPTE(NewPTE1));
  assign Fill = ~reset & Walk & ~Bad1 & (Leaf1 | (Page1 & Reads1[0] & NewPTE1[0] & NewPTE1[3:1] == 0));

  // The fence, decoded by the RTL
  logic                    Flush, FlushAll, Must;
  logic                    EcallFaultM, BreakpointFaultM, IllegalInstrFaultM, sretM, mretM, RetM, WaitM, WaitedM, sfencevmaM, sfencevmaAllM;
  privdec #(P) privdec(.clk, .reset, .StallM(StallMQ), .InstrM(InstrM[31:7]), .PrivilegedM(Fence), .IllegalIEUFPUInstrM(1'b0), .IllegalCSRAccessM(1'b0), .PrivilegeModeW,
    .STATUS_TSR(1'b0), .STATUS_TVM, .STATUS_TW(1'b0), .IntPendingM(1'b0), .IllegalInstrFaultM, .EcallFaultM, .BreakpointFaultM, .sretM, .mretM, .RetM, .WaitM, .WaitedM, .sfencevmaM, .sfencevmaAllM);
  assign Flush    = sfencevmaM & (~Fetch | ~StallMQ);                       // ifu.sv makes a pulse; ifu_walk.sv and lsu_walk.sv: every fence has that cycle
  assign FlushAll = sfencevmaAllM & (~Fetch | ~StallMQ);
  // What the ISA requires of SFENCE.VMA and SINVAL.VMA rs1, rs2 for an entry of the tracked page: the address is covered if rs1 = x0 or in the page
  // of that entry, and the address space if rs2 = x0, or the entry is not global and rs2 holds its ASID
  logic                    IsFence, Has, AdrCovers, Stale, Bare;
  logic [63:0]             HasPTE;
  logic [2:0]              HasType;
  assign IsFence = Fence & (InstrM[31:25] == 7'b0001001 | InstrM[31:25] == 7'b0001011) & InstrM[14:0] == 15'h0073 & ~IllegalInstrFaultM & ~(Fetch & StallMQ);
  tlb_covers #(P) adr(.KeyVPN(Rs1M[56:12]), .Page, .KeyASID(16'b0), .ASID(16'b0), .PTE_G(1'b0), .Napot(HasPTE[63] & HasPTE[13:10] == 4'b1000), .PageType(HasType), .Covers(AdrCovers));
  assign Must = IsFence & (InstrM[19:15] == 0 | AdrCovers) & (InstrM[24:20] == 0 | (~HasPTE[5] & Rs2M[15:0] == ASID));

  // The TLB (tlb_refine.sv): it may hold the entry that was written last for the page, or may have dropped it
  tlb_page #(P) tlb(.clk, .reset, .Page, .ASID, .SATP_ASID(SATP_REGW[59:44]), .VPN(VAdr1[56:12]), .PTE(NewPTE1), .PageTypeWriteVal(Level1), .TLBWrite(Fill), .TLBFlush(Flush), .TLBFlushAll(FlushAll),
    .Has, .HasPTE, .HasType);
  assign FillCovers = Fill & tlb.Covers;

  // The page tables of the walk that wrote it, with the A and D bits that it set
  logic [63:0]             SnapSATP, SnapVAdr;
  logic [4:0][63:0]        Snap;
  logic [4:0]              SnapFault;
  always_ff @(posedge clk) begin
    if (FillCovers) begin
      {SnapSATP, SnapVAdr, SnapFault} <= {SATP_REGW, VAdr1, ReadFault};
      for (int i = 0; i < 5; i++) Snap[i] <= Level1 == i ? NewPTE1 : PTE1[i];
    end
    Bare  <= ~reset & ~FillCovers & (Bare | SATP_REGW[63:60] == 0);
    Stale <= ~reset & ~FillCovers & (Stale | Must);
  end

  // Walk 2: what Sail's translateAddr says for the access that hits, with those page tables and the present privilege mode and status bits
  logic                    Page2, Bad2, Leaf2, Update2, HitNow, Canonical2;
  logic [55:0]             PAdr2, HitPAdr, IPAdr, DPAdr;
  logic [1:0]              Type2, HitType, IType, DType;
  logic [4:0]              Reads2, Reads0;
  logic [4:0][55:0]        Address2, Address0;
  logic [2:0]              Level2, Level0;
  logic [63:0]             LeafPTE2, NewPTE2, LeafPTE0;
  logic                    HitPage, HitUpdate, IPage, DPage, IUpdate, DUpdate, Leaf0;
  walk_spec #(P) walk2(.SATP_REGW(SnapSATP), .VAdr(VAdr2), .STATUS_MXR(MXR), .STATUS_SUM(SUM), .ENVCFG_PBMTE(PBMTE), .ENVCFG_ADUE(ADUE), .Priv(Priv2),
    .Fetch, .Read(Access2[1]), .Write(Access2[0]), .CMOp(CMOp2), .PTE(Snap), .ReadFault(SnapFault), .WriteFault(WriteFault2), .PageFault(Page2), .AccessFault(Bad2),
    .PAdr(PAdr2), .PBMemoryType(Type2), .Reads(Reads2), .Address(Address2), .Leaf(Leaf2), .Update(Update2), .Level(Level2), .LeafPTE(LeafPTE2), .NewPTE(NewPTE2));
  tlb_leaf #(P, 1) ihit(.PTE(HasPTE), .PageType(HasType), .VAdr(VAdr2), .STATUS_MXR(MXR), .STATUS_SUM(SUM), .ENVCFG_PBMTE(PBMTE), .ENVCFG_ADUE(ADUE), .EffectivePrivilegeModeW(Priv2),
    .ReadAccess(Access2[1]), .WriteAccess(Access2[0]), .CMOpM(CMOp2), .PageFault(IPage), .UpdateDA(IUpdate), .PBMemoryType(IType), .PAdr(IPAdr));
  tlb_leaf #(P, 0) dhit(.PTE(HasPTE), .PageType(HasType), .VAdr(VAdr2), .STATUS_MXR(MXR), .STATUS_SUM(SUM), .ENVCFG_PBMTE(PBMTE), .ENVCFG_ADUE(ADUE), .EffectivePrivilegeModeW(Priv2),
    .ReadAccess(Access2[1]), .WriteAccess(Access2[0]), .CMOpM(CMOp2), .PageFault(DPage), .UpdateDA(DUpdate), .PBMemoryType(DType), .PAdr(DPAdr));
  assign {HitPage, HitUpdate, HitType, HitPAdr} = Fetch ? {IPage, IUpdate, IType, IPAdr} : {DPage, DUpdate, DType, DPAdr};
  assign Canonical2 = SATP_REGW[63:60] == 8 ? VAdr2[63:39] == {25{VAdr2[38]}} : SATP_REGW[63:60] == 9 ? VAdr2[63:48] == {16{VAdr2[47]}} : VAdr2[63:57] == {7{VAdr2[56]}};
  assign HitNow = ~reset & Hit & Has & VAdr2[56:12] == Page & SATP_REGW[59:44] == ASID & Canonical2 & ~Flush;        // tlb_refine.sv: only then

  // The same walk for the address that filled the entry; its last level does not depend on the kind of access
  logic                    X0, X1, X2;
  logic [55:0]             X3;
  logic [1:0]              X4;
  logic [63:0]             X5;
  walk_spec #(P) walk0(.SATP_REGW(SnapSATP), .VAdr(SnapVAdr), .STATUS_MXR(1'b0), .STATUS_SUM(1'b0), .ENVCFG_PBMTE(1'b0), .ENVCFG_ADUE(1'b0), .Priv(2'b0),
    .Fetch, .Read(1'b0), .Write(1'b0), .CMOp(4'b0), .PTE(Snap), .ReadFault(SnapFault), .WriteFault(1'b0), .PageFault(X0), .AccessFault(X1),
    .PAdr(X3), .PBMemoryType(X4), .Reads(Reads0), .Address(Address0), .Leaf(Leaf0), .Update(X2), .Level(Level0), .LeafPTE(LeafPTE0), .NewPTE(X5));
  logic                    SnapCovers;
  tlb_covers #(P) snapcovers(.KeyVPN(SnapVAdr[56:12]), .KeyASID(SnapSATP[59:44]), .PTE_G(HasPTE[5]), .Napot(HasPTE[63] & HasPTE[13:10] == 4'b1000), .PageType(HasType), .Page, .ASID, .Covers(SnapCovers));

  // T5, the same condition as in tlb_refine.sv.  Every walk that fills the TLB is a write, and only a walk or a hit is a translated access here
  logic                    Empty;
  logic [3:0]              FillMode;
  mode_rule t5(.clk, .reset, .TLBWrite(Fill), .TLBFlush(Flush), .TLBFlushAll(FlushAll), .SATP_MODE(SATP_REGW[63:60]), .EffectivePrivilegeModeW((Walk | Hit) ? 2'b00 : 2'b11), .Empty, .FillMode);

  always_comb begin
    first_reset: assume (reset | Started);
    // Bare and M mode are allowed.  Only a walk and a hit need translation (ok_data, ok_miss in walk_rules.sv)
    req_mode:    assume (SATP_REGW[63:60] inside {0, 8, 9, 10} & PrivilegeModeW != 2);
    if (Walk) req_walk: assume (SATP_REGW[63:60] != 0 & Priv1 inside {0, 1} & (Fetch ? {Access1, CMOp1} == 0 : $onehot({CMOp1, |Access1})));
    if (Hit)  req_hit:  assume (SATP_REGW[63:60] != 0 & Priv2 inside {0, 1} & (Fetch ? {Access2, CMOp2} == 0 : $onehot({CMOp2, |Access2})));
    req_nofence: assume (~(Fill & Flush));                                                        // T2: lsu_walk.sv, thm_nosfence and thm_nosfencei
  end
  always_comb if (~reset) begin
    if (Has) begin
      inv_walk:   assert (Level0 == HasType & LeafPTE0 == HasPTE & (Leaf0 | (Reads0[0] & HasPTE[0] & HasPTE[3:1] == 0 & HasType == 0)) & (SnapFault & Reads0) == 0);
      inv_mode:   assert (~Empty & FillMode == SnapSATP[63:60]);
      inv_covers: assert (SnapCovers & SnapSATP[63:60] inside {8, 9, 10});
      thm_since:  assert (~Stale);                                                               // no fence came after that moment that must remove it
    end
    if (Must) thm_fence: assert (Flush & (FlushAll | ~HasPTE[5]));
    if (HitNow) begin
      thm_fault:   assert (HitPage == Page2);
      thm_update:  assert (HitUpdate == Update2);                                                // then a new walk follows
      if (~HitPage & ~HitUpdate) thm_address: assert (HitPAdr == PAdr2 & HitType == Type2 & ~Bad2);
      thm_space:   assert (SnapSATP[59:44] == SATP_REGW[59:44] | LeafPTE2[5]);                   // of this address space, or global
    end
  end
  always_comb if (~reset) begin
    cov_stale:  cover (HitNow & ~HitPage & ~HitUpdate & SnapSATP[43:0] != SATP_REGW[43:0]);     // the root has changed without a fence
    cov_bare:   cover (HitNow & ~HitPage & ~HitUpdate & Bare);                                   // satp.MODE was 0 since the walk
    cov_global: cover (HitNow & ~HitPage & SnapSATP[59:44] != SATP_REGW[59:44] & StallMQ);
    cov_must:   cover (Must & Has & InstrM[19:15] != 0 & InstrM[24:20] != 0 & HasType == 2 & Rs1M[29:12] != Page[17:0]);
    cov_sinval: cover (Must & Has & InstrM[31:25] == 7'b0001011 & ~Fetch);
    cov_napot:  cover (HitNow & ~HitPage & HasPTE[63] & VAdr2[15:12] != SnapVAdr[15:12]);
  end
endmodule
