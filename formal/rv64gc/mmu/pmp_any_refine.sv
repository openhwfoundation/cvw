///////////////////////////////////////////
// pmp_any_refine.sv
//
// Purpose: pmp_any.sv, which stands for pmpchecker.sv in the walk proofs, beside pmpchecker.sv
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// With the RTL's answer as its free value, the model gives the same three faults in every cycle, for any registers that change in any way.
// So it is right that it gives an answer again: for the access of the last cycle, and for the last access of the pipeline before a walk.

`include "config.vh"
import cvw::*;
`include "parameter-defs.vh"

module pmp_any_refine (
  input logic                 clk, reset, SelHPTW,
  input logic [P.PA_BITS-1:0] PhysicalAddress,
  input logic [1:0]           EffectivePrivilegeModeW, Size,
  input logic                 ExecuteAccessF, WriteAccessM, ReadAccessM,
  input logic [3:0]           CMOpM,
  input logic [16*8-1:0]      CfgBits,
  input logic [16*54-1:0]     AdrBits,
  input logic [7:0]           PmpVersion
);
  logic                       Started = 1'b0;
  logic [16*8-1:0]            Cfg[3];                  // of now, of the last cycle, and of the access that the model keeps
  logic [16*54-1:0]           Adr[3];
  logic [66:0]                Access[3];               // Inputs of pmp_any.sv
  logic [2:0]                 Faults[3], ModelFaults;
  logic [15:0]                Presented[3];
  logic [7:0]                 ModelCfg[15:0];
  logic [P.PA_BITS-3:0]       ModelAdr[15:0];
  logic                       Kind[3];
  assign {Cfg[0], Adr[0], Access[0]} = {CfgBits, AdrBits, PhysicalAddress[55:6], EffectivePrivilegeModeW, PmpVersion, ExecuteAccessF, WriteAccessM, ReadAccessM, CMOpM};
  always_ff @(posedge clk) begin
    Started <= 1'b1;
    {Cfg[1], Adr[1]} <= {Cfg[0], Adr[0]};
    if (~SelHPTW) {Cfg[2], Adr[2]} <= {Cfg[0], Adr[0]};
  end
  assign Access[1] = model.LastInputs;
  assign Access[2] = model.KeptInputs;

  for (genvar j = 0; j < 3; j++) begin : check
    logic [7:0]               C[15:0];
    logic [P.PA_BITS-3:0]     A[15:0];
    for (genvar i = 0; i < 16; i++) begin : entry
      assign C[i] = Cfg[j][8*i+7:8*i];
      assign A[i] = Adr[j][54*i+53:54*i];
      assign Presented[j][i] = C[i][4] ? (C[i][3] & (&A[i][2:0])) : (A[i][3:0] == 0);     // as in off_equiv.sv
    end
    pmpchecker #(P) rtl(.PhysicalAddress({Access[j][66:17], j == 0 ? PhysicalAddress[5:0] : 6'b0}), .EffectivePrivilegeModeW(Access[j][16:15]), .PMPCFG_ARRAY_REGW(C), .PMPADDR_ARRAY_REGW(A),
      .ExecuteAccessF(Access[j][6]), .WriteAccessM(Access[j][5]), .ReadAccessM(Access[j][4]), .Size(j == 0 ? Size : 2'b0), .CMOpM(Access[j][3:0]),
      .PMPInstrAccessFaultF(Faults[j][2]), .PMPLoadAccessFaultM(Faults[j][1]), .PMPStoreAmoAccessFaultM(Faults[j][0]));
  end
  for (genvar i = 0; i < 16; i++) begin : version
    assign ModelCfg[i] = i == 0 ? PmpVersion : '0;     // as in lsu_walk.sv and ifu_walk.sv
    assign ModelAdr[i] = '0;
  end
  pmp_any #(P) model(.PhysicalAddress, .EffectivePrivilegeModeW, .PMPCFG_ARRAY_REGW(ModelCfg), .PMPADDR_ARRAY_REGW(ModelAdr), .ExecuteAccessF, .WriteAccessM, .ReadAccessM, .Size, .CMOpM,
    .PMPInstrAccessFaultF(ModelFaults[2]), .PMPLoadAccessFaultM(ModelFaults[1]), .PMPStoreAmoAccessFaultM(ModelFaults[0]));
  pmp_rules ports(.reset(1'b0), .ExecuteAccessF, .WriteAccessM, .ReadAccessM, .CMOpM);     // proved in lsu_walk.sv and ifu_walk.sv

  always_comb begin
    req_presented: assume (&Presented[0]);             // inv_cfg in pmpcsr_equiv.sv
    // no promises of the RTL: they choose the free values of the model.  A change of a register gets a new version number
    pick_fault:    assume (model.AnyFault == |Faults[0]);
    pick_last:     assume (PmpVersion != Access[1][14:7] | {Cfg[0], Adr[0]} == {Cfg[1], Adr[1]});
    pick_kept:     assume (PmpVersion != Access[2][14:7] | {Cfg[0], Adr[0]} == {Cfg[2], Adr[2]});
    if (~Started)  pick_start: assume (model.LastFault == |Faults[1] & model.KeptFault == |Faults[2] & (&Presented[1]) & (&Presented[2]));
    thm_same:      assert (ModelFaults == Faults[0]);
    inv_last:      assert (model.LastFault == |Faults[1] & (&Presented[1]));
    inv_kept:      assert (model.KeptFault == |Faults[2] & (&Presented[2]));
    cov_last:      cover (Started & Access[0] == Access[1] & Faults[0] == 3'b010 & Size == 3 & PhysicalAddress[5:0] == 6'h38);
    cov_kept:      cover (Started & Access[0] == Access[2] & Access[0] != Access[1] & Access[1][14:7] == PmpVersion & Faults[0] == 3'b001 & Faults[1] == 0);
    cov_changed:   cover (Started & Access[0][14:7] != Access[1][14:7] & Access[0][66:15] == Access[1][66:15] & Access[0][6:0] == Access[1][6:0] & Faults[0] != Faults[1]);
  end
endmodule
