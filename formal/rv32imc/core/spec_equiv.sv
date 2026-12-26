///////////////////////////////////////////
// spec_equiv.sv
//
// Purpose: rv32imc_spec agrees with rv32e_spec, which is proved equal to the Sail model, wherever that is defined
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////


// Combinational.  rv32e has only x0-x15, so the register numbers are first mapped into that range; neither
// specification uses them for anything but the register numbers.

`include "config.vh"
import cvw::*;
`include "parameter-defs.vh"

module spec_equiv (
  input logic [31:0] Instr, PC, Rs1Val, Rs2Val, LoadWord, Quotient, Remainder,
  input logic [63:0] Product
);
  logic [31:0] InstrC, NextPC, RdVal, MemAdr, StoreWord, FetchFaultAdr;
  logic        Compressed, FetchFault, Illegal, Sys, Csr, Misaligned, AccessFault, Taken, RdWrite, UsesRs1, UsesRs2, Load, Store, MulDiv, TIM;
  logic [4:0]  Rd;
  logic [2:0]  MulDivOp;
  logic [1:0]  MemSize;
  logic [3:0]  StoreStrb;
  rv32imc_spec #(P) spec(.Raw(Instr), .Instr(InstrC), .*);

  logic [31:0] InstrE, NextPCE, RdValE, MemAdrE, StoreWordE;
  logic        DefinedE, TakenE, RdWriteE, UsesRs1E, UsesRs2E, LoadE, StoreE, Fence;
  logic [4:0]  RdE;
  logic [1:0]  MemSizeE;
  logic [3:0]  StoreStrbE;
  assign Fence = Instr[6:0] == 7'b0001111;
  always_comb begin
    InstrE = Instr;
    if (UsesRs1 | Fence) InstrE[19] = 1'b0;
    if (UsesRs2) InstrE[24] = 1'b0;
    if (RdWrite | Fence) InstrE[11:7] = Rd == 5'd16 ? 5'd1 : {1'b0, Rd[3:0]};
  end
  rv32e_spec spece(.Instr(InstrE), .PC, .Rs1Val, .Rs2Val, .LoadWord, .Defined(DefinedE), .NextPC(NextPCE), .Taken(TakenE), .RdWrite(RdWriteE),
    .Rd(RdE), .RdVal(RdValE), .UsesRs1(UsesRs1E), .UsesRs2(UsesRs2E), .Load(LoadE), .Store(StoreE), .MemAdr(MemAdrE), .MemSize(MemSizeE),
    .StoreStrb(StoreStrbE), .StoreWord(StoreWordE));

  always_comb if (Instr[1:0] == 2'b11 & ~FetchFault & DefinedE) begin
    spec_legal: assert (~Illegal & ~Sys & ~Csr & ~MulDiv & ~Misaligned & InstrC == Instr);
    spec_pc:    assert (NextPC == NextPCE & Taken == TakenE);
    spec_rd:    assert (RdWrite == RdWriteE & (~RdWrite | RdVal == RdValE));
    spec_uses:  assert ({UsesRs1, UsesRs2, Load, Store} == {UsesRs1E, UsesRs2E, LoadE, StoreE});
    if (Load | Store) spec_mem: assert (MemAdr == MemAdrE & MemSize == MemSizeE);
    if (Store) spec_store: assert (StoreStrb == StoreStrbE & StoreWord == StoreWordE);
  end
  // and rv32e_spec leaves out no legal RV32I instruction
  always_comb if (Instr[1:0] == 2'b11 & ~FetchFault & ~Illegal & ~Sys & ~Csr & ~MulDiv & ~Misaligned & NextPC[1:0] == 2'b00)
    spec_all: assert (DefinedE);
  always_comb begin
    cov_x31:   cover (DefinedE & ~FetchFault & RdWrite & Rd == 5'd31 & UsesRs1 & UsesRs2);
    cov_store: cover (DefinedE & ~FetchFault & Store & ~AccessFault);
  end
endmodule
