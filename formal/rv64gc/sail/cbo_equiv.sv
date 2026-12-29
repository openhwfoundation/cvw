///////////////////////////////////////////
// cbo_equiv.sv
//
// Purpose: Prove the cache-block operations of rv64gc_spec against Sail, except for the test of menvcfg and senvcfg, which is in step_equiv
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// Combinational: one cache-block operation in any mode with translation on or off, see memory.svh.

`include "config.vh"
import cvw::*;
import rv64gc_pkg::*;
`include "parameter-defs.vh"

module cbo_equiv (
  input logic [31:0] Instr,
  input logic [4:0]  Reg                         // any register
);
  `include "memory.svh"
  logic Class, Allowed, SailOk;
  logic [1:0] EnvM, EnvS;                        // the field of menvcfg and senvcfg for this operation
  assign Ok    = Ok1;
  assign Class = Cmo & ~Illegal;
  assign {Resv, ResvAdr} = '0;
  assign EnvM  = Zero ? {2{in_menvcfg.bits[7]}} : Inval ? in_menvcfg.bits[5:4] : {2{in_menvcfg.bits[6]}};
  assign EnvS  = Zero ? {2{in_senvcfg.bits[7]}} : Inval ? in_senvcfg.bits[5:4] : {2{in_senvcfg.bits[6]}};
  assign Allowed = Priv == 2'b11 | EnvM != 2'b00 & (Priv == 2'b01 | EnvS != 2'b00);
  // It selects the case: the export of this part knows only these instructions, and decode_equiv.sv proves which words they are
  always_comb opcode: assume (Instr[6:0] == 7'b0001111);
  // step_equiv.sv: CBIE is never the reserved value 10
  always_comb env: assume (in_menvcfg.bits[5:4] != 2'b10 & in_senvcfg.bits[5:4] != 2'b10);

  // Sail also takes a clean, flush or invalidate of a peripheral or of the boot ROM, where it does nothing.  Wally faults there.
  assign Pmp1    = Zero ? in_w_perm1[1] : in_w_perm1[0];           // W is never without R
  assign SailOk  = Allowed & ~Fault1 & Pmp1 & (Ram | ~Zero & (Region | Rom));
  always_comb begin
    class_ok: assert (Class == (Instr[6:0] == 7'b0001111 & Instr[14:7] == 8'b010_00000 & Instr[31:20] inside {12'd0, 12'd1, 12'd2, 12'd4}));
    if (Class) begin
      no_exception: assert (~sail_have_exception);
      sail_map:     assert (Ok == SailOk);
      wally_map:    assert (DataFault == ~(~Fault1 & Ram & Pmp1));
      if (~Ok & Allowed) begin
        same_fault: assert (DataFault);
        cause:      assert (out_w_cause == (DataPage ? 15 : 7) & DataPage == (Paged & in_w_fault1[1]) & out_w_tval == DataFaultAdr & DataFaultAdr == MemAdr);     // the address in rs1, not that of the block
      end
      if (~Allowed) illegal: assert (~Ok & out_w_cause == 2);
      cleared:      assert (out_w_zero == (Ok & Zero) & out_w_mask == '0);
      if (out_w_zero) block: assert (out_w_adr == {Adr[63:6], 6'b0});
      same:         assert (model_same);
    end
    cov_zero:    cover (Class & Ok & Zero & MemAdr[5:0] == 6'h3F & Priv == 2'b00);
    cov_flush:   cover (Class & Ok & ~Zero & ~Inval & ~DataFault & Priv == 2'b01);
    cov_inval:   cover (Class & Ok & Inval & ~DataFault & Priv == 2'b00);
    cov_illegal: cover (Class & ~Allowed & Inval & Priv == 2'b00 & in_menvcfg.bits[4]);
    cov_page:    cover (Class & Allowed & ~Ok & Inval & Priv == 2'b01 & DataPage & MemAdr[5:0] != 0);
    cov_paged:   cover (Class & Ok & Zero & Paged & Priv == 2'b00 & MemAdr[31:12] != MemPA1[31:12]);
    cov_fault:   cover (Class & Allowed & ~Ok & Zero & Ram);
    cov_wally_fault: cover (Class & Ok & DataFault);
  end
  always_comb if (Class & Reg != 5'd0) keep_reg: assert (XOut[Reg] == XIn[Reg]);
endmodule
