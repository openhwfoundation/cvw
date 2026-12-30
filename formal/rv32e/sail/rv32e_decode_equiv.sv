///////////////////////////////////////////
// rv32e_decode_equiv.sv
//
// Purpose: Prove that no word which the whole Sail decoder accepts is missing from rv32e_spec, except the SYSTEM instructions
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// Combinational: all 2^32 words, against every decode clause of the official model and not only those that extract.py copies.
// ../../rv32imc/sail/decode.py makes the Sail side and clauses.svh.

module rv32e_decode_equiv (
  input logic [31:0] Instr, PC, Rs1Val, Rs2Val, LoadWord
);
  `include "sail_state.svh"
  sail_toplevel sail_globals(.arg0(Instr), .*);
  `include "clauses.svh"

  // the clauses that match, and the one that the decoder takes, which is the first
  logic [NCLAUSE-1:0] Match, First;
  assign Match = AllMatch[NCLAUSE-1:0] & WORD;
  assign First = Match & -Match;

  logic        Defined, Taken, RdWrite, UsesRs1, UsesRs2, Load, Store, Misaligned;
  logic [31:0] NextPC, RdVal, MemAdr, StoreWord;
  logic [4:0]  Rd;
  logic [1:0]  MemSize;
  logic [3:0]  StoreStrb;
  rv32e_spec spec(.*);

  // rv32e_spec also leaves these cases undefined.  They depend on the registers and not on the word alone.
  assign Misaligned = NextPC[1:0] != 2'b00 | ((Load | Store) & ((MemSize == 2'b01 & MemAdr[0]) | (MemSize == 2'b10 & MemAdr[1:0] != 2'b00)));

  // The guards of the vector clauses read vtype and assert that it has a legal element width.  Sail's reset clears that field, and
  // only vector instructions can write it.  The inventory below shows that none decodes.
  always_comb vtype: assume (~in_vtype.bits[5]);

  // the inventory: the instructions that are proved, and those that README.md lists as not covered
  localparam logic [NCLAUSE-1:0] PROVED = OP_UTYPE | OP_JAL | OP_JALR | OP_BTYPE | OP_ITYPE | OP_SHIFTIOP | OP_RTYPE | OP_LOAD | OP_STORE |
                                          OP_FENCE | OP_FENCE_TSO;
  localparam logic [NCLAUSE-1:0] SYSTEM = OP_ECALL | OP_EBREAK | OP_MRET | OP_WFI | OP_SRET;

  always_comb begin
    inventory: assert ((Match & ~PROVED & ~SYSTEM) == '0);                    // nothing else decodes
    if (PC[1:0] == 2'b00) begin
      proved:  assert (|(First & PROVED) == (Defined | (|(First & PROVED) & Misaligned)));
    end
    ecall:     assert (|(First & OP_ECALL)  == (Instr == 32'h00000073));
    ebreak:    assert (|(First & OP_EBREAK) == (Instr == 32'h00100073));
    mret:      assert (|(First & OP_MRET)   == (Instr == 32'h30200073));
    sret:      assert (|(First & OP_SRET)   == (Instr == 32'h10200073));   // decodes, and then Sail's execute refuses it
    wfi:       assert (|(First & OP_WFI)    == (Instr == 32'h10500073));
    cov_load:  cover (Defined & |(First & OP_LOAD));
    cov_misal: cover (|(First & OP_JALR) & ~Defined);
    cov_none:  cover (Match == '0);
    cov_mret:  cover (|(First & OP_MRET));
    cov_sret:  cover (|(First & OP_SRET));
  end
endmodule
