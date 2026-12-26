///////////////////////////////////////////
// fetch_equiv.sv
//
// Purpose: Prove that rv32imc_spec raises the same instruction access faults as the official Sail fetch
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// Combinational: one fetch from any even address.  Sail's memory is two arbitrary halfwords (memory.sail).

`include "config.vh"
import cvw::*;
`include "parameter-defs.vh"

module fetch_equiv;
  logic [31:0] PC, Raw, FetchFaultAdr;
  logic        Ok, FetchFault, Compressed;

  `include "sail_state.svh"
  sail_toplevel sail_globals(.arg0(SAIL_UNIT), .sail_return(Ok), .*);
  assign PC = in_PC;
  assign Raw = in_w_data;
  rv32imc_spec #(P) spec(.Raw, .PC, .Rs1Val('0), .Rs2Val('0), .LoadWord('0), .Product('0), .Quotient('0), .Remainder('0),
    .FetchFault, .FetchFaultAdr, .Compressed);

  always_comb begin
    pc_even: assume (~PC[0]);
    window:  assume (in_w_base == PC);
    csrs:    assume (in_misa.bits == 32'h40101104 & (in_mstatus.bits & ~64'h221888) == 0 & in_mstatus.bits[12] == in_mstatus.bits[11] &
                     (in_cur_privilege == Machine | in_cur_privilege == User));
    no_exception: assert (~sail_have_exception);
    fault: assert (Ok == ~FetchFault);
    if (FetchFault) tval: assert (out_w_cause == 1 & out_w_tval == FetchFaultAdr);
    else begin
      size: assert (out_w_rvc == Compressed & Compressed == (Raw[1:0] != 2'b11));
      word: assert (out_w_instr == (Compressed ? {16'b0, Raw[15:0]} : Raw));
    end
    cov_split: cover (Ok & PC[1] & ~Compressed);
    cov_half:  cover (FetchFault & FetchFaultAdr == PC + 32'd2);
    cov_last:  cover (Ok & PC == 32'h807FFFFE & Compressed);
  end
endmodule
