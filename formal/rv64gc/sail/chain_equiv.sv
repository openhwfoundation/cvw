///////////////////////////////////////////
// chain_equiv.sv
//
// Purpose: Prove that the official is_CSR_accessible, not divided into a chain by extract.py, agrees with rv64gc_priv
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// Combinational: all 4096 CSR addresses, in machine, supervisor and user mode, for reads and writes

`include "config.vh"
import cvw::*;
import rv64gc_pkg::*;
`include "parameter-defs.vh"

module chain_equiv (
  input csrs_t          S,
  input logic [11:0]    Adr,
  input logic           Write
);
  logic       Exists, Trap;
  t_Privilege Mode;
  assign Mode = S.Priv == 2'b11 ? Machine : S.Priv == 2'b01 ? Supervisor : User;

  `include "sail_state.svh"
  sail_toplevel sail_globals(.arg0(Adr), .arg1(Mode), .arg2(Write ? CSRWrite : CSRRead),
    .sail_return(Exists), .*);
  // CSRRS with x0 only reads and CSRRW writes; each traps exactly if the CSR does not exist, needs a higher privilege, or is read only
  `include "spec_fp.svh"
  rv64gc_priv #(P) priv(`FP_NONE .S, .Instr({Adr, 5'd0, Write ? 3'b001 : 3'b010, 12'h073}), .PC('0), .Raw('0), .Rs1Val('0), .FetchFaultAdr('0), .DataFaultAdr('0),
    .FetchFault(1'b0), .Illegal(1'b0), .Sys(1'b0), .Csr(1'b1), .Cmo(1'b0), .Fp(1'b0), .Store(1'b0), .FetchPage(1'b0), .DataFault(1'b0), .DataPage(1'b0), .ExecNextPC('0), .Counters('0),
    .MExt(1'b0), .SExt(1'b0), .MTimer(1'b0), .MSw(1'b0), .TakeInt(1'b0), .Timeout(1'b0), .Lr(1'b0), .Sc(1'b0), .Resv(1'b0), .ResvAdr('0), .MemPA('0),
    .LoseResv(1'b0), .Trap, .N(), .NextPC(), .Ret(), .IntEnabled(), .IntPending(), .Wfi(), .WfiLimit(), .ResvN(), .ResvAdrN(), .Discard(), .CsrWrite(),
    .CsrVal(), .CsrNew(), .PbmtOn(), .Early());

  always_comb begin
    // execute_CSRReg asks for the current privilege
    current: assume (in_cur_privilege == Mode);
    // step_equiv.sv proves that these hold in every state
    csrs: assume (S.Priv != 2'b10 & in_misa.bits == {2'b10, 36'b0, P.MISA[25:0]} & in_mstatus.bits[35:32] == 4'b1010 &
                  in_mstatus.bits[14:13] == S.FS & in_mstatus.bits[20] == S.TVM & in_mcounteren.bits == S.Mcounteren &
                  in_scounteren.bits == S.Scounteren & in_menvcfg.bits == S.Menvcfg);
    exists:    assert ((Exists & S.Priv >= Adr[9:8] & ~(Write & Adr[11:10] == 2'b11)) == ~Trap);
    cov_user:  cover (Exists & S.Priv == 2'b00 & Adr[11:8] == 4'hC);
    cov_sup:   cover (Exists & S.Priv == 2'b01 & Adr == 12'h14D);
    cov_no:    cover (~Exists & Adr[11:8] == 4'hC & S.Priv == 2'b01);
  end
endmodule
