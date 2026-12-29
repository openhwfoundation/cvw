///////////////////////////////////////////
// walk_spec.sv
//
// Purpose: The translation of one address by the page tables, given the entry or fault that each level returns
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// walk_equiv.sv proves that this is Sail's translateAddr.  The mode is Sv39, Sv48 or Sv57.

module walk_spec import cvw::*; #(parameter cvw_t P) (
  input  logic [P.XLEN-1:0]    SATP_REGW, VAdr,
  input  logic                 STATUS_MXR, STATUS_SUM, ENVCFG_PBMTE, ENVCFG_ADUE,
  input  logic [1:0]           Priv,                 // effective privilege: U or S
  input  logic                 Fetch, Read, Write,
  input  logic [3:0]           CMOp,
  input  logic [4:0][63:0]     PTE,                  // what a read at each level returns
  input  logic [4:0]           ReadFault,            // or whether it faults
  input  logic                 WriteFault,
  output logic                 PageFault, AccessFault,
  output logic [P.PA_BITS-1:0] PAdr,
  output logic [1:0]           PBMemoryType,
  output logic [4:0]           Reads,                // levels that are read
  output logic [4:0][55:0]     Address,              // and their addresses
  output logic                 Leaf, Update,         // the walk ends at an entry that may go into a TLB, and has to be written back
  output logic [2:0]           Level,                // its level
  output logic [63:0]          LeafPTE, NewPTE
);
  logic [2:0]                  Root;
  logic                        Canonical, LeafFault, LeafUpdate, StopFault, StopPage;
  logic [55:0]                 Page;
  logic [4:0]                  IsLeaf, IsBad, IsNext;
  logic                        IFault, DFault, IUpdate, DUpdate;
  logic [1:0]                  IType, DType;
  logic [55:0]                 IPage, DPage;

  assign Root      = 3'(SATP_REGW[63:60] - 4'd6);
  assign Canonical = Root == 2 ? VAdr[63:39] == {25{VAdr[38]}} : Root == 3 ? VAdr[63:48] == {16{VAdr[47]}} : VAdr[63:57] == {7{VAdr[56]}};
  for (genvar i = 0; i < 5; i++) begin : level
    logic V, R, W, X, NonLeaf;
    assign {X, W, R, V} = PTE[i][3:0];
    assign NonLeaf    = ~X & ~W & ~R;
    assign IsLeaf[i]  = V & ~NonLeaf;
    assign IsNext[i]  = V & NonLeaf & PTE[i][63:54] == 0 & PTE[i][7:6] == 0 & ~PTE[i][4] & i != 0;
    assign IsBad[i]   = ~IsLeaf[i] & ~IsNext[i];
    if (i == 4) assign Reads[i] = Canonical & Root == 4;
    else        assign Reads[i] = Canonical & (Root == i | (Reads[i+1] & ~ReadFault[i+1] & IsNext[i+1]));
    if (i == 4) assign Address[i] = {SATP_REGW[43:0], VAdr[12+9*i+8:12+9*i], 3'b000};
    else        assign Address[i] = {Root == i ? SATP_REGW[43:0] : PTE[i+1][53:10], VAdr[12+9*i+8:12+9*i], 3'b000};
  end
  // the last level that is read decides
  always_comb begin
    {Level, StopFault, StopPage, Leaf} = '0;
    LeafPTE = PTE[0];
    for (int i = 0; i < 5; i++)
      if (Reads[i] & (ReadFault[i] | ~IsNext[i])) begin
        Level     = 3'(i);
        LeafPTE   = PTE[i];
        StopFault = ReadFault[i];
        StopPage  = ~ReadFault[i] & IsBad[i];
        Leaf      = ~ReadFault[i] & IsLeaf[i];
      end
  end
  tlb_leaf #(P, 1) ileaf(.PTE(LeafPTE), .PageType(Level), .VAdr, .STATUS_MXR, .STATUS_SUM, .ENVCFG_PBMTE, .ENVCFG_ADUE, .EffectivePrivilegeModeW(Priv),
    .ReadAccess(Read), .WriteAccess(Write), .CMOpM(CMOp), .PageFault(IFault), .UpdateDA(IUpdate), .PBMemoryType(IType), .PAdr(IPage));
  tlb_leaf #(P, 0) dleaf(.PTE(LeafPTE), .PageType(Level), .VAdr, .STATUS_MXR, .STATUS_SUM, .ENVCFG_PBMTE, .ENVCFG_ADUE, .EffectivePrivilegeModeW(Priv),
    .ReadAccess(Read), .WriteAccess(Write), .CMOpM(CMOp), .PageFault(DFault), .UpdateDA(DUpdate), .PBMemoryType(DType), .PAdr(DPage));
  assign LeafFault    = Fetch ? IFault : DFault;
  assign LeafUpdate   = Fetch ? IUpdate : DUpdate;
  assign PBMemoryType = Fetch ? IType : DType;
  assign PAdr         = Fetch ? IPage : DPage;
  assign Update       = Leaf & LeafUpdate;
  assign NewPTE       = Update ? LeafPTE | 64'h40 | (~Fetch & (Write | CMOp[3]) ? 64'h80 : 64'h0) : LeafPTE;
  assign AccessFault  = StopFault | (Update & WriteFault);
  assign PageFault    = ~Canonical | StopPage | (Leaf & LeafFault);
endmodule
