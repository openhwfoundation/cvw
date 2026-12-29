///////////////////////////////////////////
// fetch_equiv.sv
//
// Purpose: Prove that rv64gc_spec raises the same instruction access faults and page faults as the official Sail fetch
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// Combinational: one fetch from any even address with translation on or off.  Sail's memory is two arbitrary doublewords (memory.sail).

`include "config.vh"
import cvw::*;
import rv64gc_pkg::*;
`include "parameter-defs.vh"

module fetch_equiv;
  logic [63:0]       PC, PC2, FetchFaultAdr;
  logic [31:0]       Raw;
  logic [15:0][7:0]  PmpCfg;
  logic [15:0][53:0] PmpAddr;
  logic [1:0]        Priv;
  logic              Ok, FetchFault, FetchPage, Compressed, Rom, Rom2, Paged;
  logic [63:0]       PA, PA2;                    // physical addresses of the two halves
  logic [55:0]       FetchPA1, FetchPA2;

  `include "sail_state.svh"
  `include "model_same.svh"
  sail_toplevel sail_globals(.arg0(SAIL_UNIT), .sail_return(Ok), .*);
  assign PC      = in_PC;
  assign PC2     = PC + 64'd2;
  assign Paged   = in_satp[63:60] != 4'b0 & Priv != 2'b11;
  assign PA      = Paged ? {8'b0, in_w_line1, PC[5:0]} : PC;
  assign PA2     = ~Paged ? PC2 : &PC[5:1] ? {8'b0, in_w_line2, PC2[5:0]} : PA + 64'd2;
  assign Raw     = 32'(in_w_mem >> {PC[2:0], 3'b000});
  assign Priv    = in_cur_privilege == Machine ? 2'b11 : {1'b0, in_cur_privilege == Supervisor};
  assign PmpCfg  = {104'b0, 6'b0, Priv, 5'b0, in_w_perm2, 5'b0, in_w_perm1};
  assign PmpAddr = {756'b0, 4'b0, in_w_line2, 4'b0, in_w_line1};
  `include "spec_fp.svh"
  rv64gc_spec #(P, 0) spec(`FP_ANY .Raw, .PC, .Rs1Val('0), .Rs2Val('0), .LoadLo('0), .LoadHi('0), .UnitVal('0), .Resv(1'b0), .ResvAdr('0), .Priv, .DataPriv(Priv),
    .SatpMode(in_satp[63:60]), .FetchT1({in_w_fault1, in_w_line1, PC[5:0]}), .FetchT2({in_w_fault2, in_w_line2, PC2[5:0]}), .DataT1('0), .DataT2('0),
    .FetchPage, .FetchPA1, .FetchPA2, .DataPage(), .MemPA1(), .MemPA2(),
    .PmpCfg, .PmpAddr, .Instr(), .Compressed, .FetchFault, .FetchFaultAdr, .Illegal(), .Fence(), .FenceI(), .Sys(), .Csr(), .Cmo(), .Fp(),
    .NextPC(), .Taken(), .RdWrite(), .Rd(), .RdVal(), .UsesRs1(), .UsesRs2(), .Unit(), .UnitOp(), .UnitW(), .Load(), .Store(), .Lr(), .Sc(), .Rmw(), .ScFail(),
    .Zero(), .Inval(), .DataFault(), .FirstOK(), .SecondOK(), .DataFaultAdr(), .Cached(), .MemAdr(), .MemSize(), .StoreMask(), .StoreData());

  // Wally fetches from its boot ROM.  Sail's configuration says that the boot ROM is not executable.
  assign Rom  = PA  >= 64'h1000 & PA  <= 64'h1FFF & ~(Paged & |in_w_fault1);
  assign Rom2 = PA2 >= 64'h1000 & PA2 <= 64'h1FFF & ~(Paged & (&PC[5:1] ? |in_w_fault2 : |in_w_fault1));
  always_comb begin
    pc_even: assume (~PC[0]);
    window:  assume (in_w_base == {PA[63:3], 3'b000} & in_w_base2 == {PA2[63:3], 3'b000});
    vlines:  assume (in_w_vline1 == PC[63:6] & in_w_vline2 == PC2[63:6]);
    if (~Paged) bare: assume (in_w_line1 == PC[55:6] & in_w_line2 == PC2[55:6]);
    // ../mmu/walk_equiv.sv: a page is at least 4 KiB
    if (Paged) page:  assume (in_w_line1[5:0] == PC[11:6] & in_w_line2[5:0] == PC2[11:6]);
    if (Paged & PC[63:6] == PC2[63:6]) one_block: assume (in_w_line1 == in_w_line2 & in_w_fault1 == in_w_fault2 & in_w_perm1 == in_w_perm2);
    priv:    assume (in_w_priv == in_cur_privilege);
    // step_equiv.sv proves that every step keeps these
    csrs:    assume (in_misa.bits == {2'b10, 36'b0, P.MISA[25:0]} & in_mstatus.bits[39:32] == 8'h0A & in_mstatus.bits[12:11] != 2'b10 & in_satp[63:60] inside {4'd0, 4'd8, 4'd9, 4'd10});
    // The fields of absent extensions are 0, among them those of Svukte
    absent:  assume (in_senvcfg.bits[63:8] == '0);
    mode:    assume (in_cur_privilege inside {Machine, Supervisor, User});
    host:    assume (in_mhartid == 64'b0 & in_htif_tohost_base.tag == ZNONEZIBZK);

    no_exception: assert (~sail_have_exception);
    same:         assert (model_same);
    if (~Rom & (~Rom2 | Compressed)) fault: assert (Ok == ~FetchFault);
    if (Rom) rom: assert (~Ok & out_w_cause == 1 & out_w_tval == PC);
    if (~Ok & FetchFault & ~Rom & ~Rom2) tval: assert (out_w_cause == (FetchPage ? 12 : 1) & out_w_tval == FetchFaultAdr);
    if (Ok) begin
      size: assert (out_w_rvc == Compressed & Compressed == (Raw[1:0] != 2'b11));
      word: assert (out_w_instr == (Compressed ? {16'b0, Raw[15:0]} : Raw));
    end
    cov_pbmte: cover (Ok & Paged & in_menvcfg.bits[62]);                 // only the type of the page itself is PMA
    cov_split: cover (Ok & PC[2:0] == 3'd6 & ~Compressed & PC[5:0] == 6'd62 & Priv == 2'b00);
    cov_half:  cover (FetchFault & ~Ok & ~Paged & FetchFaultAdr == PC2 & PC2[31:0] != 32'h88000000);       // the PMP refuses the second half
    cov_last:  cover (Ok & PC == 64'h87FFFFFE & Compressed);
    cov_end:   cover (~Ok & FetchFault & PC == 64'h87FFFFFE);
    cov_rom:   cover (~Ok & ~FetchFault);
    cov_paged: cover (Ok & Paged & ~Compressed & &PC[11:1] & PA2 != PA + 64'd2);
    cov_page2: cover (~Ok & Paged & FetchPage & FetchFaultAdr == PC2 & Priv == 2'b00);
    cov_walk:  cover (~Ok & Paged & FetchFault & ~FetchPage & |in_w_fault1);
  end
endmodule
