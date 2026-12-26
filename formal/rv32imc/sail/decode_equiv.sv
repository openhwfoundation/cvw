///////////////////////////////////////////
// decode_equiv.sv
//
// Purpose: Prove that rv32imc_spec and rv32imc_priv call exactly the words illegal that no clause of the official Sail decoder matches
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// Combinational: every instruction word and every PC.  decode.py makes the Sail side and clauses.svh.

`include "config.vh"
import cvw::*;
import rv32imc_pkg::*;
`include "parameter-defs.vh"

module decode_equiv (
  input logic [31:0] Raw, PC, Rs1Val, Rs2Val,
  input csrs_t       S
);
  `include "sail_state.svh"
  sail_toplevel sail_globals(.arg0(Raw), .*);
  `include "clauses.svh"

  // Sail: which clauses match, and the one the decoder takes, which is the first
  logic [NCLAUSE-1:0] Match, Mine, First;
  assign Match = AllMatch[NCLAUSE-1:0];
  assign Mine  = Match & (Raw[1:0] == 2'b11 ? WORD : ~WORD);
  assign First = Mine & -Mine;

  logic [31:0] Instr, NextPC, RdVal, MemAdr, StoreWord, FetchFaultAdr;
  logic        Compressed, FetchFault, Illegal, Sys, Csr, Misaligned, AccessFault, Taken, RdWrite, UsesRs1, UsesRs2, Load, Store, MulDiv, TIM;
  logic [4:0]  Rd;
  logic [2:0]  MulDivOp;
  logic [1:0]  MemSize;
  logic [3:0]  StoreStrb;
  rv32imc_spec #(P) spec(.LoadWord('0), .Product('0), .Quotient('0), .Remainder('0), .*);

  // rv32imc_priv decides which SYSTEM words exist.  In machine mode that depends on no state.
  csrs_t       N, SM;
  logic        Trap, Ret, IntEnabled, Wfi, CsrWrite, IllegalInstr;
  logic [31:0] PrivPC, CsrVal, CsrNew;
  always_comb begin SM = S; SM.Priv = 2'b11; end
  rv32imc_priv priv(.S(SM), .ExecNextPC(NextPC), .Counters('0), .IP('0), .TakeInt(1'b0), .Timeout(1'b0), .KeepInc(1'b0), .NextPC(PrivPC), .Raw(Raw), .*);
  assign IllegalInstr = Trap & N.Cause == 32'd2;

  // misa is read only here.  This is its reset value, and step_equiv.sv proves that no instruction changes it.
  always_comb misa: assume (in_misa.bits == 32'h40101104);
  // The guards of the vector clauses read vtype and assert that it has a legal element width.  Sail's reset clears that
  // field, and only vector instructions, which never match, can write it.
  always_comb vtype: assume (~in_vtype.bits[5]);

  always_comb begin
    kept:      assert ((Mine & ~KEPT) == '0);                     // the clauses that extract.py leaves out never match
    if (~FetchFault) begin
      legal:   assert (Illegal == (Mine == '0) | Sys);            // over all words, except the SYSTEM words
      sysword: assert (~Sys | IllegalInstr == ((Mine & ~OP_SRET) == '0));  // SRET decodes, and then Sail's execute traps
      sret:    assert ((First & OP_SRET) == '0 | (Sys & Raw == 32'h10200073));
      muldiv:  assert (MulDiv == |(First & (OP_MUL | OP_DIV | OP_REM)));
      mul:     assert (|(First & OP_MUL) == (MulDiv & ~MulDivOp[2]));
      div:     assert (|(First & OP_DIV) == (MulDiv & MulDivOp[2:1] == 2'b10));
      rem:     assert (|(First & OP_REM) == (MulDiv & MulDivOp[2:1] == 2'b11));
      csr:     assert (Csr == |(First & (OP_CSRReg | OP_CSRImm)));
      if (~Compressed) begin
        memory:  assert (Load == |(First & OP_LOAD) & Store == |(First & OP_STORE));
      end
    end
    cov_word:  cover (~FetchFault & ~Compressed & |(Mine & OP_MUL));
    cov_comp:  cover (~FetchFault & Compressed & |Mine);
    cov_ill:   cover (~FetchFault & ~Compressed & Illegal);
    cov_illc:  cover (~FetchFault & Compressed & Illegal);
    cov_sys:   cover (~FetchFault & Sys & IllegalInstr);
    cov_mret:  cover (~FetchFault & |(First & OP_MRET));
  end
endmodule
