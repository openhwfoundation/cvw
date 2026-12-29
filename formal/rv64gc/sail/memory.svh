// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// What access_equiv, atomic_equiv and cbo_equiv share: Sail beside rv64gc_spec for one instruction word that accesses memory
  logic [63:0]       PC, Rs1Val, Rs2Val, DataFaultAdr, MemAdr, RdVal, Line2, Adr;
  logic [15:0][7:0]  PmpCfg;
  logic [15:0][53:0] PmpAddr;
  logic [1:0]        Priv, DataPriv, MemSize;
  logic [15:0]       StoreMask;
  logic [127:0]      StoreData, WriteBits;
  logic [4:0]        Rd;
  logic              Ok, Ok1, FetchFault, Illegal, Load, Store, Lr, Sc, Rmw, ScFail, Zero, Inval, Cmo, DataFault, DataPage, FirstOK, SecondOK, RdWrite, UsesRs1, UsesRs2, Resv;
  logic [55:3]       ResvAdr;
  // Floating point.  Undriven signals are arbitrary: only fpaccess_equiv drives FpStoreVal, and no load or store reads frm
  logic              FpOn, Fp;
  logic [2:0]        Frm;
  logic [63:0]       FpStoreVal, FpLoadVal;
`ifdef FP_SPEC
  rv64gc_fp_pkg::fpdec_t FpD;
`endif
  `include "spec_fp.svh"
  logic              Pmp1, Pmp2, Crosses, Aligned, Ram, Rom, Region, Ends;
  logic              Paged, Fault1, Fault2, Split, Ram2, Rom2, Region2;
  logic [63:0]       Adr2;
  logic [55:0]       MemPA1, MemPA2;
  trans_t            DataT1, DataT2;

  `include "sail_state.svh"
  `include "model_same.svh"
  `include "xregs.svh"
  assign FpOn = in_mstatus.bits[14:13] != 2'b00;
  sail_toplevel sail_globals(.arg0(Instr), .sail_return(Ok1), .*);
  assign PC = 64'h80000000;                      // any address that can be fetched, and its own translation: these instructions do not use the PC
  // Registers that the instruction does not name are 0, so the proof also shows that the Uses signals are right
  assign Rs1Val = UsesRs1 ? XIn[Instr[19:15]] : 64'b0;
  assign Rs2Val = UsesRs2 ? XIn[Instr[24:20]] : 64'b0;
  assign PmpCfg  = {104'b0, 6'b0, DataPriv, 5'b0, in_w_perm2, 5'b0, in_w_perm1};
  assign PmpAddr = {756'b0, 4'b0, in_w_line2, 4'b0, in_w_line1};
  rv64gc_spec #(P) spec(.Raw(Instr), .PC, .Rs1Val, .Rs2Val, .LoadLo(in_w_mem[63:0]), .LoadHi(in_w_mem[127:64]), .UnitVal('0), .Resv, .ResvAdr,
    .Priv, .DataPriv, .SatpMode(in_satp[63:60]), .FetchT1({2'b0, PC[55:0]}), .FetchT2({2'b0, PC[55:0]}), .DataT1, .DataT2, .FetchPage(), .FetchPA1(), .FetchPA2(), .DataPage, .MemPA1, .MemPA2,
    `FP_DATA .PmpCfg, .PmpAddr, .Instr(), .Compressed(), .FetchFault, .FetchFaultAdr(), .Illegal, .Fence(), .FenceI(), .Sys(), .Csr(), .Cmo, .Fp,
    .NextPC(), .Taken(), .RdWrite, .Rd, .RdVal, .UsesRs1, .UsesRs2, .Unit(), .UnitOp(), .UnitW(), .Load, .Store, .Lr, .Sc, .Rmw, .ScFail, .Zero, .Inval,
    .DataFault, .FirstOK, .SecondOK, .DataFaultAdr, .Cached(), .MemAdr, .MemSize, .StoreMask, .StoreData);

  // Privilege, as rv64gc_refine.sv gives it to the specification
  assign Priv     = in_cur_privilege == Machine ? 2'b11 : {1'b0, in_cur_privilege == Supervisor};
  assign DataPriv = in_mstatus.bits[17] ? in_mstatus.bits[12:11] : Priv;
  // Translation, as ../mmu/walk_spec.sv describes it: a page fault, an access fault of the walk, or an address
  assign Paged    = in_satp[63:60] != 4'b0 & DataPriv != 2'b11;
  assign DataT1   = {in_w_fault1, in_w_line1, MemAdr[5:0]};
  assign DataT2   = {in_w_fault2, in_w_line2, 6'b0};

  always_comb begin
    // The call makes the first part of an access that is divided at a page
    part1:      assume (~in_w_second);
    // Only 32-bit words.  decode_equiv.sv proves which of them are such instructions, and compressed ones expand to them.
    word:       assume (Instr[1:0] == 2'b11);
    // The word was fetched.  fetch_equiv.sv is about the others, and step_equiv.sv proves that they trap without an access.
    fetched:    assume (~FetchFault);
    // step_equiv.sv proves that every step keeps these
    mode:       assume (in_cur_privilege inside {Machine, Supervisor, User});
    csrs:       assume (in_misa.bits == {2'b10, 36'b0, P.MISA[25:0]} & in_mstatus.bits[39:32] == 8'h0A & in_mstatus.bits[12:11] != 2'b10 & in_satp[63:60] inside {4'd0, 4'd8, 4'd9, 4'd10});
    // The fields of absent extensions are 0, among them the modes of pointer masking
    absent:     assume (in_menvcfg.bits[60:8] == '0 & in_senvcfg.bits[63:8] == '0 & in_mseccfg.bits == '0);
    // The PMP answers belong to the two blocks that the access can touch, and to the privilege of the access.  pmp_equiv.sv: W is never without R.
    // ../mmu/walk_equiv.sv: a page is at least 4 KiB, and the answer for a page is the same in all its blocks
    vlines:     assume (in_w_vline1 == MemAdr[63:6] & in_w_vline2 == Line2[63:6]);
    if (~Paged) bare: assume (in_w_line1 == MemAdr[55:6] & in_w_line2 == Line2[55:6]);
    if (Paged) page:  assume (in_w_line1[5:0] == MemAdr[11:6] & in_w_line2[5:0] == Line2[11:6]);
    if (Paged & MemAdr[11:6] != 6'h3F) one_page: assume (in_w_fault2 == in_w_fault1 & in_w_line2[49:6] == in_w_line1[49:6]);
    perms:      assume ((in_w_perm1[0] | ~in_w_perm1[1]) & (in_w_perm2[0] | ~in_w_perm2[1]));
    priv:       assume (in_w_priv == (DataPriv == 2'b11 ? Machine : DataPriv == 2'b01 ? Supervisor : User));
    // The two doublewords of memory are the one that holds the first byte and the next one, which may be in another page
    window:     assume (in_w_base == {Adr[63:3], 3'b000} & in_w_base2 == (Split ? Adr2 : {Adr[63:3] + 61'd1, 3'b000}));
  end

  // Page-based memory types may be on: only the type of the page itself is PMA, in the stand-in for the page tables
  always_comb cov_pbmte: cover (in_menvcfg.bits[62] & Paged & ~Fault1 & ~Illegal & ~DataFault);

  // Sail's memory map
  assign Adr      = Paged ? {8'b0, in_w_line1, MemAdr[5:0]} : MemAdr;       // physical
  assign Adr2     = Paged ? {8'b0, in_w_line2, 6'b0} : Line2;
  assign Fault1   = Paged & |in_w_fault1;
  assign Fault2   = Paged & |in_w_fault2;
  assign Split    = Paged & Crosses & &MemAdr[11:6];                        // in two pages, so Sail divides it
  assign Ram2     = Adr2 >= 64'h80000000 & Adr2 <= 64'h87FFFFFF;
  assign Rom2     = Adr2 >= 64'h1000 & Adr2 <= 64'h1FFF;
  assign Region2  = Adr2 >= 64'h02000000 & Adr2 <= 64'h11FFFFFF;
  assign Line2    = {MemAdr[63:6] + 58'd1, 6'b0};
  assign Ram      = Adr >= 64'h80000000 & Adr <= 64'h87FFFFFF;
  assign Rom      = Adr >= 64'h1000 & Adr <= 64'h1FFF;
  assign Region   = Adr >= 64'h02000000 & Adr <= 64'h11FFFFFF;           // all peripherals
  assign Aligned  = (Adr[2:0] & 3'((4'd1 << MemSize) - 4'd1)) == 3'b0;
  assign Crosses  = {1'b0, Adr[5:0]} + (7'd1 << MemSize) > 7'd64;
  assign Ends     = ~Split & Crosses & (Adr[31:6] == 26'(32'h87FFFFFF >> 6) & Ram | Adr[31:6] == 26'(32'h1FFF >> 6) & Rom);   // leaves the RAM or the boot ROM
  for (genvar i = 0; i < 16; i++) begin : bits
    assign WriteBits[8*i+:8] = {8{StoreMask[i]}};
  end
