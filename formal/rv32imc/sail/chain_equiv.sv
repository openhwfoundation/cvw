///////////////////////////////////////////
// chain_equiv.sv
//
// Purpose: Prove that the official is_CSR_accessible, not divided into a chain by extract.py, agrees with rv32imc_priv
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// Combinational: all 4096 CSR addresses, in machine and user mode

import rv32imc_pkg::*;

module chain_equiv (
  input csrs_t          S,
  input logic [11:0]    Adr,
  input t_CSRAccessType Kind
);
  logic Exists, Trap;

  `include "sail_state.svh"
  sail_toplevel sail_globals(.arg0(Adr), .arg1(S.Priv == 2'b11 ? Machine : User), .arg2(Kind), .sail_return(Exists), .*);
  // CSRRS with x0 only reads, so it traps exactly if the CSR does not exist or belongs to a higher privilege
  rv32imc_priv priv(.S, .Instr({Adr, 20'h02073}), .PC('0), .Raw('0), .Rs1Val('0), .MemAdr('0), .FetchFaultAdr('0), .FetchFault(1'b0), .Illegal(1'b0), .Sys(1'b0),
    .Csr(1'b1), .Load(1'b0), .Store(1'b0), .Misaligned(1'b0), .AccessFault(1'b0), .ExecNextPC('0), .Counters('0), .IP('0), .TakeInt(1'b0),
    .Timeout(1'b0), .KeepInc(1'b0), .Trap);

  always_comb begin
    // step_equiv.sv proves that these hold in every state
    inv: assume ((S.Priv == 2'b11 | S.Priv == 2'b00) & in_misa.bits == 32'h40101104 &
                 in_mcounteren.bits == {25'b0, S.CounterEn} & (in_mstatus.bits & ~64'h221888) == 0);
    exists:    assert ((Exists & (S.Priv == 2'b11 | Adr[9:8] == 2'b00)) == ~Trap);
    cov_yes:   cover (Exists & S.Priv == 2'b00);
    cov_no:    cover (~Exists & Adr[11:8] == 4'hC);
  end
endmodule
