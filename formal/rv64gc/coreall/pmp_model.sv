///////////////////////////////////////////
// pmp_model.sv
//
// Purpose: PMP check as one unknown function of the 64-byte block, the privilege and the PMP registers
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////


// The core and the specification call the same function: induct.py makes UfRes the value of one uninterpreted function of UfKey for every
// instance of pmp_perm.  With PMP_REAL it is the RTL's own pmpchecker instead, for searches and covers from reset.
// pmp_equiv.sv proves that pmpchecker.sv is such a function: it has no state and does not look at address bits 5:0 or at Size.

module pmp_perm import cvw::*; #(parameter cvw_t P) (
  input  logic [55:6]       Adr,
  input  logic [1:0]        Priv,
  input  logic [15:0][7:0]  Cfg,
  input  logic [15:0][53:0] Addr,      // as read
  output logic              X, W, R    // the access is permitted
);
  // machine mode may do everything while no entry is locked
  logic [15:0] Lock;
  logic        Free;
  for (genvar i = 0; i < 16; i++) begin : lock
    assign Lock[i] = Cfg[i][7];
  end
  assign Free = Priv == 2'b11 & Lock == '0;
`ifdef PMP_REAL
  logic [7:0]  CfgA[15:0];
  logic [53:0] AddrA[15:0];
  logic        FaultX, FaultW, FaultR;
  for (genvar i = 0; i < 16; i++) begin : regs
    assign {CfgA[i], AddrA[i]} = {Cfg[i], Addr[i]};
  end
  pmpchecker #(P) check1(.PhysicalAddress({Adr, 6'b0}), .EffectivePrivilegeModeW(Priv), .PMPCFG_ARRAY_REGW(CfgA), .PMPADDR_ARRAY_REGW(AddrA),
    .ExecuteAccessF(1'b1), .WriteAccessM(1'b1), .ReadAccessM(1'b0), .Size(2'b00), .CMOpM(4'b0),
    .PMPInstrAccessFaultF(FaultX), .PMPLoadAccessFaultM(), .PMPStoreAmoAccessFaultM(FaultW));
  pmpchecker #(P) check2(.PhysicalAddress({Adr, 6'b0}), .EffectivePrivilegeModeW(Priv), .PMPCFG_ARRAY_REGW(CfgA), .PMPADDR_ARRAY_REGW(AddrA),
    .ExecuteAccessF(1'b0), .WriteAccessM(1'b0), .ReadAccessM(1'b1), .Size(2'b00), .CMOpM(4'b0),
    .PMPInstrAccessFaultF(), .PMPLoadAccessFaultM(FaultR), .PMPStoreAmoAccessFaultM());
  assign {X, W, R} = ~{FaultX, FaultW, FaultR};
`else
  (* keep *) logic [1043:0] UfKey;
  (* keep *) logic [2:0]    UfRes;
  any #(3) anyres(UfRes);
  assign UfKey = {Adr, Priv, Cfg, Addr};
  assign {X, W, R} = UfRes | {3{Free}};
`endif
endmodule

`ifndef PMP_REAL
module pmpchecker import cvw::*; #(parameter cvw_t P) (
  input  logic [P.PA_BITS-1:0]     PhysicalAddress,
  input  logic [1:0]               EffectivePrivilegeModeW,
  input  var logic [7:0]           PMPCFG_ARRAY_REGW[P.PMP_ENTRIES-1:0],
  input  var logic [P.PA_BITS-3:0] PMPADDR_ARRAY_REGW[P.PMP_ENTRIES-1:0],
  input  logic                     ExecuteAccessF, WriteAccessM, ReadAccessM,
  input  logic [1:0]               Size,
  input  logic [3:0]               CMOpM,
  output logic                     PMPInstrAccessFaultF, PMPLoadAccessFaultM, PMPStoreAmoAccessFaultM
);
  logic [15:0][7:0]  Cfg;
  logic [15:0][53:0] Addr;
  logic              X, W, R;
  for (genvar i = 0; i < P.PMP_ENTRIES; i++) begin : regs
    assign Cfg[i]  = PMPCFG_ARRAY_REGW[i];
    assign Addr[i] = PMPADDR_ARRAY_REGW[i];
  end
  pmp_perm #(P) perm(.Adr(PhysicalAddress[55:6]), .Priv(EffectivePrivilegeModeW), .Cfg, .Addr, .X, .W, .R);
  assign PMPInstrAccessFaultF    = ExecuteAccessF & ~X;
  assign PMPLoadAccessFaultM     = ReadAccessM & ~WriteAccessM & ~R;
  assign PMPStoreAmoAccessFaultM = WriteAccessM & ~W | (|CMOpM[2:0]) & ~R | CMOpM[3] & ~W;   // bit 3 is CBO.ZERO
endmodule
`endif
