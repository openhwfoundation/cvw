///////////////////////////////////////////
// pmp_equiv.sv
//
// Purpose: Prove that the official pmpCheck has the one answer {X, W, R} for each 64-byte block that pmp_model.sv gives
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// Combinational: any PMP registers that software can make, any address, kind of access and privilege mode.  pmp_model.sv is the model of the
// PMP in rv64gc_spec, here with PMP_REAL, which is the RTL's pmpchecker.  memory.sail uses such answers, for accesses inside one block.

`include "config.vh"
import cvw::*;
import rv64gc_pkg::*;
`include "parameter-defs.vh"

module pmp_equiv (
  input logic [63:0] Adr,
  input logic [2:0]  SizeCode,                   // 1, 2, 4, 8 or 64 bytes
  input logic [3:0]  Kind, Op,                   // see w_access in ../mmu/sail/mmu.sail
  input logic [1:0]  Priv
);
  logic [63:0]       in_pmpaddr_n[64], out_pmpaddr_n[64];
  t_Pmpcfg_ent       in_pmpcfg_n[64], out_pmpcfg_n[64];
  bit                sail_have_exception;
  logic [7:0]        Result;
  logic [15:0][7:0]  Cfg;
  logic [15:0][53:0] Addr;
  logic              X, W, R, Ok, InBlock;
  logic [6:0]        Bytes;
  sail_toplevel sail_globals(.arg0(Adr), .arg1(SizeCode), .arg2(Kind), .arg3(Op), .arg4(Priv), .sail_return(Result), .*);

  // The registers as the specification holds them, see sail_abstract in step_equiv.sv, which proves that every step keeps req_cfg and req_adr
  for (genvar i = 0; i < 16; i++) begin : entry
    assign Cfg[i]  = in_pmpcfg_n[i].bits;
    assign Addr[i] = PmpAdr(in_pmpaddr_n[i][53:0], Cfg[i]);
    always_comb begin
      req_cfg: assume (Cfg[i][6:5] == 0 & Cfg[i][4:3] != 2'b10 & (Cfg[i][0] | ~Cfg[i][1]));
      req_adr: assume (in_pmpaddr_n[i][63:54] == 0);
    end
  end
  pmp_perm #(P) perm(.Adr(Adr[55:6]), .Priv, .Cfg, .Addr, .X, .W, .R);

  // The official pmpCheckRWX for an entry with these permissions
  always_comb
    case (Kind)
      4'd0:       Ok = X;
      4'd1, 4'd3: Ok = R;                        // load, LR
      4'd2, 4'd4: Ok = W;                        // store, SC
      4'd5:       Ok = R & W;                    // AMO
      4'd6:       Ok = R | W;                    // CBO.CLEAN, FLUSH and INVAL
      default:    Ok = W;                        // CBO.ZERO
    endcase
  assign Bytes   = SizeCode[2] ? 7'd64 : 7'd1 << SizeCode[1:0];
  assign InBlock = {1'b0, Adr[5:0]} + {1'b0, Bytes} <= 8'd64;
  always_comb begin
    req_codes:   assume (Kind <= 7 & Op <= 8 & Priv != 2'b10 & SizeCode <= 4 & (SizeCode == 4) == (Kind inside {6, 7}));
    // Above 56 bits the check of the memory map refuses every access
    req_address: assume (Adr[63:56] == 0);
    no_exception: assert (~sail_have_exception);
    if (InBlock) begin
      thm_fault: assert (Result[7] == ~Ok);
      if (~Ok) thm_cause: assert (Result[6:0] == (Kind == 0 ? 7'd1 : Kind inside {1, 3} ? 7'd5 : 7'd7));
    end
    thm_perms:   assert (R | ~W);                // perms in memory.svh
    cov_tor:     cover (InBlock & Priv == 0 & Ok & Kind == 1 & Cfg[15][4:3] == 2'b01 & Addr[14] < Adr[55:2] & Adr[55:2] < Addr[15] & Cfg[14:0] == '0);
    cov_locked:  cover (InBlock & Priv == 3 & ~Ok & Kind == 5 & R);
    cov_none:    cover (InBlock & Priv == 1 & ~Ok & Kind == 7 & Cfg == '0);
    cov_exec:    cover (InBlock & Priv == 0 & Ok & Kind == 0 & ~R);
    cov_partial: cover (~InBlock & Result[7] & Ok);       // Sail's partial match, for an access that is checked in two parts
  end
endmodule
