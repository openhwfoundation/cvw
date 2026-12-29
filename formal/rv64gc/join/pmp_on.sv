// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// pmp_on.sv: the two modules that stand for pmpchecker.sv, beside it.  pmp_on.sh renames them:
//   pmp_core   pmpchecker in pmp_model.sv of the core: an unknown function of the 64-byte block, the privilege and the registers
//   pmp_walk   pmpchecker in pmp_any.sv of the MMU: any fault, but the same one for the same access in the next cycle or behind a walk
// pmp_on compares pmp_core with pmpchecker.sv, and pmp_two compares pmp_walk with pmp_core, whose function is any function there.

`include "config.vh"
import cvw::*;
`include "parameter-defs.vh"

// Both in one cycle.  pmpchecker.sv has no state, which pmp_on.sh checks
module pmp_on (
  input logic [55:0]       Adr,
  input logic [1:0]        Priv, Size,
  input logic [15:0][7:0]  Cfg,
  input logic [15:0][53:0] Addr,
  input logic              Execute, Write, Read,
  input logic [3:0]        CMOp
);
  logic [2:0]        Rtl, Core, XF, WF, RF;            // faults: fetch, load, store
  logic [7:0]        CfgA[15:0];
  logic [53:0]       AddrA[15:0];
  logic [15:0]       Read0;
  for (genvar i = 0; i < 16; i++) begin : regs
    assign {CfgA[i], AddrA[i]} = {Cfg[i], Addr[i]};
    assign Read0[i] = Cfg[i][4] ? Cfg[i][3] & (&Addr[i][2:0]) : Addr[i][3:0] == 0;
  end
  `define REGS .EffectivePrivilegeModeW(Priv), .PMPCFG_ARRAY_REGW(CfgA), .PMPADDR_ARRAY_REGW(AddrA)
  `define FAULTS(F) .PMPInstrAccessFaultF(F[2]), .PMPLoadAccessFaultM(F[1]), .PMPStoreAmoAccessFaultM(F[0])
  pmpchecker #(P) rtl(.PhysicalAddress(Adr), `REGS, .ExecuteAccessF(Execute), .WriteAccessM(Write), .ReadAccessM(Read), .Size, .CMOpM(CMOp), `FAULTS(Rtl));
  pmp_core #(P) core(.PhysicalAddress(Adr), `REGS, .ExecuteAccessF(Execute), .WriteAccessM(Write), .ReadAccessM(Read), .Size, .CMOpM(CMOp), `FAULTS(Core));
  // its unknown function is pmpchecker.sv for one kind of access and the first byte of the block
  pmpchecker #(P) x(.PhysicalAddress({Adr[55:6], 6'b0}), `REGS, .ExecuteAccessF(1'b1), .WriteAccessM(1'b0), .ReadAccessM(1'b0), .Size(2'b0), .CMOpM(4'b0), `FAULTS(XF));
  pmpchecker #(P) w(.PhysicalAddress({Adr[55:6], 6'b0}), `REGS, .ExecuteAccessF(1'b0), .WriteAccessM(1'b1), .ReadAccessM(1'b0), .Size(2'b0), .CMOpM(4'b0), `FAULTS(WF));
  pmpchecker #(P) r(.PhysicalAddress({Adr[55:6], 6'b0}), `REGS, .ExecuteAccessF(1'b0), .WriteAccessM(1'b0), .ReadAccessM(1'b1), .Size(2'b0), .CMOpM(4'b0), `FAULTS(RF));
  always_comb begin
    pick_function: assume (core.perm.UfRes == ~{XF[2], WF[0], RF[1]});
    asm_read:      assume (&Read0);                    // no NA4, and the addresses as csrm.sv reads them
    thm_core:      assert (Core == Rtl);
    cov_fault:     cover (Rtl == 3'b010 & Priv == 2'b01 & Adr[5:0] == 6'h38);
    cov_none:      cover (Rtl == 0 & Write & Priv == 2'b00 & Cfg[3][4:3] == 2'b01);
  end
endmodule

module pmp_two (
  input logic              clk, SelHPTW,
  input logic [55:0]       Adr,
  input logic [1:0]        Priv, Size,
  input logic [15:0][7:0]  Cfg,
  input logic [15:0][53:0] Addr,
  input logic [7:0]        Version,                    // the MMU's harnesses have it in the place of the registers
  input logic              Execute, Write, Read,
  input logic [3:0]        CMOp
);
  typedef struct packed {
    logic [55:6]       Block;
    logic [1:0]        Priv;
    logic              Execute, Write, Read;
    logic [3:0]        CMOp;
    logic [15:0][7:0]  Cfg;
    logic [15:0][53:0] Addr;
  } access_t;
  access_t           A[2:0];                           // this access, that of the last cycle, and the pipeline's last one
  logic [2:0]        Fault[2:0], Walk;
  logic [2:0]        UfRes[2:0];
  logic [1043:0]     UfKey[2:0];
  logic              Started = 1'b0;
  logic [7:0]        LastVersion, KeptVersion;
  assign A[0] = {Adr[55:6], Priv, Execute, Write, Read, CMOp, Cfg, Addr};
  always_ff @(posedge clk) begin
    Started <= 1'b1;
    {A[1], LastVersion} <= {A[0], Version};
    if (~SelHPTW) {A[2], KeptVersion} <= {A[0], Version};
  end
  for (genvar j = 0; j < 3; j++) begin : access
    logic [7:0]      CfgA[15:0];
    logic [53:0]     AddrA[15:0];
    for (genvar i = 0; i < 16; i++) begin : regs
      assign {CfgA[i], AddrA[i]} = {A[j].Cfg[i], A[j].Addr[i]};
    end
    pmp_core #(P) core(.PhysicalAddress({A[j].Block, 6'b0}), .EffectivePrivilegeModeW(A[j].Priv), .PMPCFG_ARRAY_REGW(CfgA), .PMPADDR_ARRAY_REGW(AddrA),
      .ExecuteAccessF(A[j].Execute), .WriteAccessM(A[j].Write), .ReadAccessM(A[j].Read), .Size(2'b0), .CMOpM(A[j].CMOp), `FAULTS(Fault[j]));
    assign {UfKey[j], UfRes[j]} = {core.perm.UfKey, core.perm.UfRes};
  end
  logic [7:0]        CfgV[15:0];
  logic [53:0]       AddrV[15:0];
  for (genvar i = 0; i < 16; i++) begin : version
    assign {CfgV[i], AddrV[i]} = {i == 0 ? Version : 8'b0, 54'b0};
  end
  pmp_walk #(P) walk(.PhysicalAddress(Adr), .EffectivePrivilegeModeW(Priv), .PMPCFG_ARRAY_REGW(CfgV), .PMPADDR_ARRAY_REGW(AddrV),
    .ExecuteAccessF(Execute), .WriteAccessM(Write), .ReadAccessM(Read), .Size, .CMOpM(CMOp), `FAULTS(Walk));
  // the function has the same values in the next cycle
  logic [2:0]        LastRes, KeptRes;
  always_ff @(posedge clk) begin
    LastRes <= UfRes[0];
    if (~SelHPTW) KeptRes <= UfRes[0];
  end
  logic              Same;
  assign Same = walk.LastInputs == {A[1].Block, A[1].Priv, LastVersion, A[1].Execute, A[1].Write, A[1].Read, A[1].CMOp} & walk.LastFault == |Fault[1] &
                walk.KeptInputs == {A[2].Block, A[2].Priv, KeptVersion, A[2].Execute, A[2].Write, A[2].Read, A[2].CMOp} & walk.KeptFault == |Fault[2];
  always_comb begin
    pick_function: assume ((UfKey[0] != UfKey[1] | UfRes[0] == UfRes[1]) & (UfKey[0] != UfKey[2] | UfRes[0] == UfRes[2]) & (UfKey[1] != UfKey[2] | UfRes[1] == UfRes[2]));
    pick_state:    assume (UfRes[1] == LastRes & UfRes[2] == KeptRes);
    pick_any:      assume (walk.AnyFault == |Fault[0]);
    pick_version:  assume ((Version != LastVersion | {Cfg, Addr} == {A[1].Cfg, A[1].Addr}) & (Version != KeptVersion | {Cfg, Addr} == {A[2].Cfg, A[2].Addr}));
    if (~Started) pick_start: assume (Same);           // the registers of the model have any value at the start
`ifndef ANYKIND
    asm_kind:      assume (~(Execute & (Read | Write | (|CMOp))) & ~(Read & ~Write & CMOp[3]));
`endif
    inv_same:      assert (Same);
    thm_walk:      assert (Walk == Fault[0]);
    cov_kept:      cover (Started & walk.Inputs == walk.KeptInputs & walk.Inputs != walk.LastInputs & Walk == 3'b010 & Priv == 2'b01);
    cov_last:      cover (Started & walk.Inputs == walk.LastInputs & Walk == 0 & Write & Priv == 2'b00);
  end
endmodule
