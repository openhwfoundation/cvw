///////////////////////////////////////////
// arith_equiv.sv
//
// Purpose: Prove that rv64gc_spec agrees with Sail on one class of integer instructions
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// Combinational: every word, PC and register value.  The classes and their Sail exports are those of ../units/sail/extract.py, which
// checks that every integer instruction is in one.  For a compressed word, Sail gets the 32-bit instruction that decompress.sv makes
// from it; ../units/decompress.sh proves that instruction to do the same as Sail's own compressed one.

`include "config.vh"
import cvw::*;
import rv64gc_pkg::*;
`include "parameter-defs.vh"

module arith_equiv #(parameter logic [55:0] CLASS = "itype") (
  input logic [31:0] Raw,
  input logic [63:0] UnitVal,
  input logic [4:0]  Reg                         // any register
);
  logic [31:0] Instr;
  logic        Compressed, FetchFault, Illegal, Fence, FenceI, Sys, Csr, Cmo, Fp, Taken, RdWrite, Load, Store, UnitW, UsesRs1, UsesRs2;
  logic [63:0] NextPC, RdVal, PC, XIn[32], XOut[32];
  logic [4:0]  Rd;
  logic [3:0]  UnitOp;
  unit_t       Unit;
  logic        Ok, Same, MisaM, Hint;
  sail_single sail(.Instr, .Ok, .Same, .MisaM, .PC, .XIn, .XOut);
  // Registers that the instruction does not name are 0, so the proof also shows that the Uses signals are right
  `include "spec_fp.svh"
  rv64gc_spec #(P, 0) spec(`FP_ANY .Raw, .PC, .Rs1Val(UsesRs1 ? XIn[Instr[19:15]] : 64'b0), .Rs2Val(UsesRs2 ? XIn[Instr[24:20]] : 64'b0), .LoadLo('0), .LoadHi('0),
    .UnitVal, .Resv(1'b0), .ResvAdr('0), .Priv(2'b11), .DataPriv(2'b11), .SatpMode('0), .FetchT1('0), .FetchT2('0), .DataT1('0), .DataT2('0), .FetchPage(), .FetchPA1(), .FetchPA2(),
    .DataPage(), .MemPA1(), .MemPA2(), .PmpCfg('0), .PmpAddr('0), .Instr, .Compressed, .FetchFault, .FetchFaultAdr(),
    .Illegal, .Fence, .FenceI, .Sys, .Csr, .Cmo, .Fp, .NextPC, .Taken, .RdWrite, .Rd, .RdVal, .UsesRs1, .UsesRs2, .Unit, .UnitOp, .UnitW, .Load, .Store,
    .Lr(), .Sc(), .Rmw(), .ScFail(), .Zero(), .Inval(), .DataFault(), .FirstOK(), .SecondOK(), .DataFaultAdr(), .Cached(), .MemAdr(), .MemSize(),
    .StoreMask(), .StoreData());

  // misa has its reset value, and step_equiv.sv proves that no instruction changes it
  always_comb misa_m: assume (MisaM);

  // The unit that computes the class.  ../units proves that the unit, with the select code that decode_equiv.sv compares, gives Sail's result.
  localparam logic UNIT = CLASS inside {"clmul", "clmulh", "clmulr", "xperm4", "xperm8", "aesenc", "aesdec", "aeskey", "sha256", "sha512s", "sha512g"};
  logic Run;
  assign Run = Ok & ~FetchFault & ~Illegal;
  always_comb begin
    if (Ok & ~FetchFault & ~Compressed) legal: assert (~Illegal);
    if (Run) begin
      same:    assert (Same);                                           // Sail changes only x1-x31
      next_pc: assert (NextPC == PC + (Compressed ? 64'd2 : 64'd4) & ~Taken);
      effects: assert ({Load, Store, Sys, Csr, Cmo, Fp, Fence, FenceI} == '0);
      unit:    assert ((Unit != U_NONE) == UNIT & ~UnitW);
      if (UNIT) unitval: assert (RdVal == UnitVal);
    end
    cov_run:  cover (Run & RdWrite & XOut[Rd] != XIn[Rd] & XIn[Instr[19:15]][62:59] == 4'h1);
    cov_x0:   cover (Run & Instr[11:7] == 5'd0);
  end
  always_comb if (Run & Reg != 5'd0) eq_reg: assert (XOut[Reg] == (RdWrite & Rd == Reg ? (UNIT ? XOut[Reg] : RdVal) : XIn[Reg]));
endmodule
