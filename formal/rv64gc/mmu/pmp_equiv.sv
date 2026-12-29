///////////////////////////////////////////
// pmp_equiv.sv
//
// Purpose: Prove that pmpchecker.sv faults exactly when Sail's pmpCheck does
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// Combinational: any registers that the CSR file can hold, any address, size, kind of access and privilege mode.

`include "config.vh"
import cvw::*;
`include "parameter-defs.vh"

module pmp_equiv (
  input logic [63:0]      Adr,
  input logic [2:0]       SizeCode,            // 1, 2, 4, 8 or 64 bytes
  input logic [3:0]       Kind, Op, OneCMO,    // see w_access in sail/mmu.sail
  input logic [1:0]       Priv
);
  logic [63:0]          in_pmpaddr_n[64], out_pmpaddr_n[64];
  t_Pmpcfg_ent          in_pmpcfg_n[64], out_pmpcfg_n[64];
  bit                   sail_have_exception;
  logic [7:0]           Result;
  sail_toplevel sail_globals(.arg0(Adr), .arg1(SizeCode), .arg2(Kind), .arg3(Op), .arg4(Priv), .sail_return(Result), .*);

  // The registers as csrm.sv stores and presents them.  pmpcsr_equiv.sv proves both, and that software cannot make other contents.
  logic [7:0]           Cfg[15:0];
  logic [P.PA_BITS-3:0] Raw[15:0], Present[15:0];
  for (genvar i = 0; i < 16; i++) begin : entry
    assign Cfg[i]     = in_pmpcfg_n[i].bits;
    assign Raw[i]     = in_pmpaddr_n[i][53:0];
    assign Present[i] = Cfg[i][4] ? {Raw[i][53:3], 3'b111} : {Raw[i][53:4], 4'b0000};
    always_comb begin
      req_cfg: assume (Cfg[i][6:5] == 0 & Cfg[i][4:3] != 2'b10 & (Cfg[i][0] | ~Cfg[i][1]));
      req_adr: assume (in_pmpaddr_n[i][63:54] == 0);
    end
  end

  // Entries 16 to 63 of Sail do not take part: pmpCheck stops at the configured 16

  // The access as Wally makes it
  logic                 Execute, Read, Write;
  logic [3:0]           CMOp;
  logic [2:0]           Fault;               // fetch, load, store
  logic [5:0]           Width;
  logic                 InBlock;
  assign Execute = Kind == 0;
  assign Read    = Kind inside {1, 3, 5, 8};
  assign Write   = Kind inside {2, 4, 5, 9};
  assign CMOp    = Kind == 6 ? OneCMO : Kind == 7 ? 4'b1000 : 4'b0000;
  pmpchecker #(P) rtl(.PhysicalAddress(Adr[P.PA_BITS-1:0]), .EffectivePrivilegeModeW(Priv), .PMPCFG_ARRAY_REGW(Cfg), .PMPADDR_ARRAY_REGW(Present),
    .ExecuteAccessF(Execute), .WriteAccessM(Write), .ReadAccessM(Read), .Size(SizeCode[1:0]), .CMOpM(CMOp),
    .PMPInstrAccessFaultF(Fault[2]), .PMPLoadAccessFaultM(Fault[1]), .PMPStoreAmoAccessFaultM(Fault[0]));

  // A copy of the address decoders, only to state the covers
  logic [15:0]          Match, First, Above;
  pmpadrdec #(P) decoders[15:0](.PhysicalAddress(Adr[P.PA_BITS-1:0]), .Size(SizeCode[1:0]), .PMPCfg(Cfg), .PMPAdr(Present), .FirstMatch(1'b0),
    .PAgePMPAdrIn({Above[14:0], 1'b1}), .PAgePMPAdrOut(Above), .Match, .L(), .X(), .W(), .R());
  assign First = Match & -Match;

  // The access is inside one 64-byte block, which is the PMP grain.  README.md says what happens to a misaligned access that is not.
  assign Width   = 6'((7'd1 << SizeCode[1:0]) - 7'd1);
  assign InBlock = SizeCode[2] ? Adr[5:0] == 0 : ({1'b0, Adr[5:0]} + {1'b0, Width}) < 7'd64;
  always_comb begin
    req_codes:   assume (Kind <= 9 & Op <= 8 & Priv != 2'b10 & OneCMO inside {4'b0001, 4'b0010, 4'b0100});
    req_size:    assume (SizeCode <= 4 & (SizeCode == 4) == (Kind inside {6, 7}) & (~(Kind inside {8, 9}) | SizeCode == 3));
    req_address: assume (Adr[63:P.PA_BITS] == 0);
    if (InBlock) begin
      thm_fault: assert (Result[7] == |Fault);
      thm_cause: assert (Result == (Fault[2] ? 8'h81 : Fault[1] ? 8'h85 : Fault[0] ? 8'h87 : 8'h00));
      thm_one:   assert ($onehot0(Fault));
    end
    cov_last_tor:  cover (InBlock & Priv == 0 & ~Result[7] & Read & First[15] & Cfg[15][4:3] == 2'b01);
    cov_locked_m:  cover (InBlock & Priv == 3 & Result == 8'h87 & Kind == 5 & First[7] & Cfg[7][4:3] == 2'b11);
    cov_no_match:  cover (InBlock & Priv == 1 & Result == 8'h85 & Kind == 8 & Match == 0);
    cov_zero:      cover (InBlock & Priv == 1 & Result == 8'h87 & Kind == 7 & First[3]);
    cov_partial:   cover (~InBlock & Result[7] & ~(|Fault));       // Sail's partial match, for an access that Wally splits
  end
endmodule
