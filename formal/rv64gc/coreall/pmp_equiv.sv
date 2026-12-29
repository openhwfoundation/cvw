///////////////////////////////////////////
// pmp_equiv.sv
//
// Purpose: pmpchecker.sv is the function that pmp_model.sv puts in its place
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////


// Built with PMP_REAL, so pmp_perm is pmpchecker at address bits 5:0 = 0.  The assertions say that the bits 5:0 and Size do not matter and
// that the kinds of access combine as in the model of pmpchecker.  pmpchecker has no state; the build checks that.
// Assumes that no entry has the mode NA4, which rv64gc_refine proves (inv_warl), and the register values as csrm.sv reads them.

`include "config.vh"
import cvw::*;
import rv64gc_pkg::*;
`include "parameter-defs.vh"

module pmp_equiv (
  input logic [55:0]       Adr,
  input logic [1:0]        Priv, Size,
  input logic [15:0][7:0]  Cfg,
  input logic [15:0][53:0] Raw,
  input logic              Execute, Write, Read,
  input logic [3:0]        CMOp
);
  logic [7:0]        CfgA[15:0];
  logic [53:0]       AddrA[15:0];
  logic [15:0][53:0] Addr;
  logic [15:0]       Na4;
  logic              X, W, R, FaultX, FaultW, FaultR;
  for (genvar i = 0; i < 16; i++) begin : regs
    assign Addr[i]  = PmpAdr(Raw[i], Cfg[i]);
    assign CfgA[i]  = Cfg[i];
    assign AddrA[i] = Addr[i];
    assign Na4[i]   = Cfg[i][4:3] == 2'b10;
  end
  pmpchecker #(P) rtl(.PhysicalAddress(Adr), .EffectivePrivilegeModeW(Priv), .PMPCFG_ARRAY_REGW(CfgA), .PMPADDR_ARRAY_REGW(AddrA),
    .ExecuteAccessF(Execute), .WriteAccessM(Write), .ReadAccessM(Read), .Size, .CMOpM(CMOp),
    .PMPInstrAccessFaultF(FaultX), .PMPLoadAccessFaultM(FaultR), .PMPStoreAmoAccessFaultM(FaultW));
  pmp_perm #(P) model(.Adr(Adr[55:6]), .Priv, .Cfg, .Addr, .X, .W, .R);
  always_comb begin
    asm_na4: assume (Na4 == '0);
    thm_free: assert (~model.Free | X & W & R);
    thm_x: assert (FaultX == (Execute & ~X));
    thm_r: assert (FaultR == (Read & ~Write & ~R));
    thm_w: assert (FaultW == (Write & ~W | (|CMOp[2:0]) & ~R | CMOp[3] & ~W));
  end
endmodule
