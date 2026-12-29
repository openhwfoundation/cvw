///////////////////////////////////////////
// atomic_equiv.sv
//
// Purpose: Prove LR, SC and the AMOs of rv64gc_spec against Sail, with their faults and the reservation
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// Combinational: one atomic instruction in any mode with translation on or off, see memory.svh.

`include "config.vh"
import cvw::*;
import rv64gc_pkg::*;
`include "parameter-defs.vh"

module atomic_equiv (
  input logic [31:0] Instr,
  input logic [4:0]  Reg                         // any register
);
  `include "memory.svh"
  logic Class, SailOk;
  assign Ok      = Ok1;
  assign Class   = (Lr | Sc | Rmw) & ~Illegal;
  assign Resv    = in_w_res_valid;
  assign ResvAdr = in_w_res[55:3];
  // It selects the case: the export of this part knows only these instructions, and decode_equiv.sv proves which words they are
  always_comb opcode: assume (Instr[6:0] == 7'b0101111);
  // The reservation belongs to an LR that did not fault, so it is a doubleword of the RAM.  The assertion res_ram shows that this stays.
  always_comb res_in: assume (~in_w_res_valid | (in_w_res >= 64'h80000000 & in_w_res <= 64'h87FFFFFF & in_w_res[2:0] == 3'b0));

  assign Pmp1    = Lr ? in_w_perm1[0] : in_w_perm1[1];             // W is never without R
  assign SailOk  = ~Fault1 & Ram & Aligned & Pmp1;
  always_comb begin
    class_ok: assert (Class == (Instr[6:0] == 7'b0101111 & Instr[14:13] == 2'b01 &
                (Instr[31:27] inside {5'd0, 5'd1, 5'd3, 5'd4, 5'd8, 5'd12, 5'd16, 5'd20, 5'd24, 5'd28} | Instr[31:27] == 5'd2 & Instr[24:20] == 0)));
    if (Class) begin
      no_exception: assert (~sail_have_exception);
      sail_map:     assert (Ok == SailOk);
      same_fault:   assert (Ok == ~DataFault);
      if (~Ok) begin
        cause:      assert (out_w_cause == (DataPage ? (Lr ? 13 : 15) : (Lr ? 5 : 7)) & DataPage == (Paged & in_w_fault1[1]) & Load == Lr & Store == ~Lr);
        tval:       assert (out_w_tval == DataFaultAdr & DataFaultAdr == MemAdr);
        no_write:   assert (out_w_mask == '0);
        res_trap:   assert ({out_w_res_valid, out_w_res} == {in_w_res_valid, in_w_res});     // step_equiv.sv: LoseResv
      end else begin
        st_mask:    assert (out_w_mask == (Store ? StoreMask : 16'b0));
        st_data:    assert (~Store | (out_w_write & WriteBits) == (StoreData & WriteBits));
        // LR makes a reservation for its doubleword, SC ends it whether it succeeds or not, and an AMO keeps it
        res_valid:  assert (out_w_res_valid == (Lr | Resv & ~Sc));
        if (out_w_res_valid) res_adr: assert (out_w_res[55:3] == (Lr ? MemPA1[55:3] : ResvAdr));
      end
      res_ram:      assert (~out_w_res_valid | (out_w_res >= 64'h80000000 & out_w_res <= 64'h87FFFFFF & out_w_res[2:0] == 3'b0));
      same:         assert (model_same);
      if (Ok & ~Rmw) whole: assert (~out_w_more);                  // never divided.  AMOs do not go through that code
    end
    cov_lr:      cover (Class & Ok & Lr & MemSize == 2'b10 & RdWrite & RdVal[63]);
    cov_sc:      cover (Class & Ok & Sc & ~ScFail & MemSize == 2'b10 & MemAdr[2] & RdWrite);
    cov_sc_fail: cover (Class & Ok & Sc & ScFail & Resv & RdWrite);
    cov_sc_fault: cover (Class & ~Ok & Sc & ScFail & Ram & Aligned);
    cov_page:    cover (Class & ~Ok & Sc & DataPage & ~Resv & Priv == 2'b01);
    cov_walk:    cover (Class & ~Ok & Rmw & Fault1 & ~DataPage & Pmp1 & Ram & Aligned);
    cov_sc_paged: cover (Class & Ok & Sc & ~ScFail & Paged & Priv == 2'b00 & MemAdr[31:12] != MemPA1[31:12]);
    cov_mis:     cover (Class & ~Ok & Rmw & Ram & ~Aligned & Pmp1);
    cov_max:     cover (Class & Ok & Instr[31:27] == 5'd20 & MemSize == 2'b10 & MemAdr[2] & RdWrite & RdVal[63] & StoreData[63]);
    cov_minu:    cover (Class & Ok & Instr[31:27] == 5'd24 & MemSize == 2'b11 & RdWrite & StoreData[63]);
  end
  always_comb if (Class & Reg != 5'd0) eq_reg: assert (XOut[Reg] == ((Ok & RdWrite & Rd == Reg) ? RdVal : XIn[Reg]));
endmodule
