///////////////////////////////////////////
// pma_equiv.sv
//
// Purpose: Compare the access checks of mmu.sv after translation with Sail's pmaCheck, and list exactly where they differ
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// Combinational: any physical address, page-based memory type, miss, page fault and update of A or D that the TLB can give, and any access.
// mmu.sv can report several faults at once, and trap.sv takes one: that is the cause that is compared.  Sail translates first, and checks only a translated address.
// The PMP checker is replaced by arbitrary faults of the kind of the access (pma_stubs.sv); pmp_equiv.sv is about the real one.

`include "config.vh"
import cvw::*;
`include "parameter-defs.vh"

module pma_equiv (
  input logic [63:0]      Adr,                 // physical address; 63:56 can only be nonzero without translation
  input logic             Translated,
  input logic [2:0]       SizeCode,            // 1, 2, 4, 8 or 64 bytes
  input logic [3:0]       Kind, Op, OneCMO,    // see w_access in sail/mmu.sail
  input logic [1:0]       PBMT,
  input logic             AnyPMP,
  input logic             Miss, Page, Update   // answers of the TLB: a miss, a page fault, A or D has to be set
);
  `include "sail_state.svh"
  logic [19:0]            Sail;
  logic [7:0]             Result, PageResult, Reported;
  logic                   Region, SailCacheable, SailReadIdempotent, SailWriteIdempotent;
  sail_toplevel sail_globals(.arg0(Adr), .arg1(SizeCode), .arg2(Kind), .arg3(Op), .arg4(Page ? 2'b00 : PBMT), .sail_return(Sail), .*);
  assign {PageResult, Region, SailCacheable, SailReadIdempotent, SailWriteIdempotent, Result} = Sail;

  // The access as Wally makes it.  A fetch reads 4 bytes at an even address, and spill.sv makes it aligned or splits it.
  logic                   Execute, Read, Write, Atomic, CMO;
  logic [3:0]             CMOp;
  logic [7:0]             Cfg[15:0];
  logic [P.PA_BITS-3:0]   PMPAdr[15:0];
  logic                   InstrAccessFaultF, LoadAccessFaultM, StoreAmoAccessFaultM, LoadMisalignedFaultM, StoreAmoMisalignedFaultM;
  logic                   InstrPageFaultF, LoadPageFaultM, StoreAmoPageFaultM, MMUMiss, MMUUpdate, ExceptionM;
  logic                   Cacheable, Idempotent, Aligned, WallyFault, SailFault;
  logic [P.PA_BITS-1:0]   PhysicalAddress;
  assign Execute = Kind == 0;
  assign Read    = Kind inside {1, 3, 5, 8};
  assign Write   = Kind inside {2, 4, 5, 9};
  assign Atomic  = Kind inside {3, 4, 5};      // ieu/controller.sv and lsu/lsu.sv: LR, SC and AMO
  assign CMO     = Kind inside {6, 7};
  assign CMOp    = Kind == 6 ? OneCMO : Kind == 7 ? 4'b1000 : 4'b0000;
  for (genvar i = 0; i < 16; i++) begin : pmp
    assign Cfg[i]    = {7'b0, AnyPMP};
    assign PMPAdr[i] = '0;
  end
  // The TLB gives {PBMT, Miss, Page, Update, page} through the unused PTE input of this instance, and is on when SATP_REGW[60] is set
  mmu #(.P(P), .TLB_ENTRIES(P.DTLB_ENTRIES), .IMMU(0)) mmu(.clk(1'b0), .reset(1'b0), .SATP_REGW({3'b0, Translated, 60'b0}),
    .STATUS_MXR(1'b0), .STATUS_SUM(1'b0), .STATUS_MPRV(1'b0), .STATUS_MPP(2'b00), .ENVCFG_PBMTE(1'b0), .ENVCFG_ADUE(1'b0), .PrivilegeModeW(2'b00),
    .DisableTranslation(1'b0), .VAdr({2'b0, Translated ? {52'b0, Adr[11:0]} : Adr}), .Size(SizeCode[2] ? 3'd3 : SizeCode), .PTE({PBMT, 3'b0, Miss, Page, Update, Adr[55:0]}), .PageTypeWriteVal('0),
    .TLBWrite(1'b0), .TLBFlush(1'b0), .TLBFlushAll(1'b0), .PhysicalAddress, .TLBMiss(MMUMiss), .Cacheable, .Idempotent, .SelTIM(),
    .InstrAccessFaultF, .LoadAccessFaultM, .StoreAmoAccessFaultM, .InstrPageFaultF, .LoadPageFaultM, .StoreAmoPageFaultM, .UpdateDA(MMUUpdate),
    .LoadMisalignedFaultM, .StoreAmoMisalignedFaultM, .CMOpM(CMOp), .AtomicAccessM(Atomic), .ExecuteAccessF(Execute), .WriteAccessM(Write), .ReadAccessM(Read),
    .PMPCFG_ARRAY_REGW(Cfg), .PMPADDR_ARRAY_REGW(PMPAdr));

  // The faults of a fetch come to trap.sv through the pipeline registers, together
  logic [4:0]             CauseM;
  trap #(P) trap(.reset(1'b0), .InstrMisalignedFaultM(1'b0), .InstrAccessFaultM(InstrAccessFaultF), .HPTWInstrAccessFaultM(1'b0), .HPTWInstrPageFaultM(1'b0), .IllegalInstrFaultM(1'b0),
    .BreakpointFaultM(1'b0), .LoadMisalignedFaultM, .StoreAmoMisalignedFaultM, .LoadAccessFaultM, .StoreAmoAccessFaultM, .EcallFaultM(1'b0), .InstrPageFaultM(InstrPageFaultF),
    .LoadPageFaultM, .StoreAmoPageFaultM, .WaitedM(1'b0), .PrivilegeModeW(2'b00), .MIP_REGW('0), .MIE_REGW('0), .MIDELEG_REGW('0), .MEDELEG_REGW('0), .STATUS_MIE(1'b0), .STATUS_SIE(1'b0),
    .InstrValidM(1'b1), .CommittedM(1'b0), .CommittedF(1'b0), .TrapM(), .InterruptM(), .ExceptionM, .IntPendingM(), .DelegateM(), .CauseM);
  assign Reported   = {ExceptionM, 2'b0, CauseM};

  assign Aligned    = SizeCode[2] ? Adr[5:0] == 0 : (Adr[2:0] & 3'((4'd1 << SizeCode[1:0]) - 4'd1)) == 0;
  assign WallyFault = InstrAccessFaultF | LoadAccessFaultM | StoreAmoAccessFaultM;
  assign SailFault  = Result[7];

  // Wally's devices, all in the one region that Sail has for peripherals (0x02000000-0x11FFFFFF), and the sizes they take
  logic                   Ram, Rom, Mmio, Device;
  assign Ram    = Adr >= 64'h80000000 & Adr <= 64'h87FFFFFF;
  assign Rom    = Adr >= 64'h1000 & Adr <= 64'h1FFF;
  assign Mmio   = Adr >= 64'h02000000 & Adr <= 64'h11FFFFFF;
  assign Device = Adr >= 64'h02000000 & Adr <= 64'h0200FFFF                          // CLINT, any size
                | Adr >= 64'h0C000000 & Adr <= 64'h0FFFFFFF & SizeCode == 2          // PLIC
                | Adr >= 64'h10000000 & Adr <= 64'h10000007 & SizeCode == 0          // UART
                | Adr >= 64'h10020000 & Adr <= 64'h100200FF & SizeCode == 2          // PWM
                | Adr >= 64'h10040000 & Adr <= 64'h10040FFF & SizeCode == 2          // SPI
                | Adr >= 64'h10060000 & Adr <= 64'h100600FF & SizeCode == 2;         // GPIO

  // Every aligned access where one side faults and the other does not
  logic                   WallyOnly, SailOnly;
  assign WallyOnly = Mmio & (Kind inside {1, 2}) & ~Device                           // no device there, or not this size
                   | (Mmio | Rom) & Kind == 6;                                       // clean, flush and inval outside of RAM
  assign SailOnly  = Rom & (Kind inside {0, 8})                                      // fetch and page-table read in the boot ROM
                   | Mmio & (Kind inside {8, 9}) & Device;                           // page tables in the CLINT
  always_comb begin
    req_codes:   assume (Kind <= 9 & Op <= 8 & (PBMT != 2'b11 | Page) & OneCMO inside {4'b0001, 4'b0010, 4'b0100});
    req_size:    assume (SizeCode <= 4 & (SizeCode == 4) == CMO & (~(Kind inside {8, 9}) | SizeCode == 3) & (~Execute | SizeCode == 2) & (~Atomic | SizeCode inside {2, 3}));
    req_align:   assume (Aligned | Kind inside {1, 2, 3, 4, 5});
    req_address: assume (~Translated | Adr[63:P.PA_BITS] == 0);
    req_pbmt:    assume (Translated | PBMT == 0);
    req_tlb:     assume ((Translated | ~(Miss | Page | Update)) & $onehot0({Miss, Page, Update}));     // thm_off, thm_miss, thm_faultonly in tlb_refine.sv
    req_walk:    assume (~(Kind inside {8, 9}) | (~Translated & Adr[63:P.PA_BITS] == 0));     // the walker makes physical addresses
    req_never:   assume (~sail_have_exception);
  end
  // All answers of the TLB, all accesses, and any fault of the PMP checker
  always_comb begin
    thm_tlb:       assert (MMUMiss == Miss & MMUUpdate == Update);
    if (Miss)      thm_miss:     assert (~ExceptionM);                                         // the walk comes first
    if (Page)      thm_page:     assert (Reported == PageResult);                              // the page fault, whatever else is wrong with the access
    if (~Page)     thm_nopage:   assert (~InstrPageFaultF & ~LoadPageFaultM & ~StoreAmoPageFaultM);
    if (~Page & WallyFault) thm_access: assert (Reported == (Execute ? 8'h81 : Kind inside {1, 3, 8} ? 8'h85 : 8'h87));     // before a misaligned fault
    if (~Page & ~WallyFault & Aligned) thm_none: assert (~ExceptionM);
  end
  // The TLB has the translation.  It does not matter whether A or D has to be set
  always_comb if (~Miss & ~Page) begin
    if (~AnyPMP & Aligned)  thm_fault: assert (WallyFault == ((SailFault & ~SailOnly) | (~SailFault & WallyOnly)));
    if (~AnyPMP & Aligned)  thm_exact: assert (~(SailOnly & ~SailFault) & ~(WallyOnly & SailFault));
    if (~AnyPMP & WallyFault & SailFault) thm_cause: assert (Result == (InstrAccessFaultF ? 8'h81 : LoadAccessFaultM ? 8'h85 : 8'h87));
    if (AnyPMP)             thm_pmp:   assert (WallyFault);                                    // a PMP fault always counts
    thm_one:       assert ($onehot0({InstrAccessFaultF, LoadAccessFaultM, StoreAmoAccessFaultM}) & (Kind == 0 | ~InstrAccessFaultF) &
                           (Kind inside {1, 3, 8} | ~LoadAccessFaultM) & (Kind inside {2, 4, 5, 6, 7, 9} | ~StoreAmoAccessFaultM));
    if (~WallyFault & ~SailFault) begin
      thm_adr:        assert (PhysicalAddress == Adr[P.PA_BITS-1:0]);
      thm_cacheable:  assert (Cacheable == SailCacheable);
      // The boot ROM is idempotent in both.  A device is not, unless its page says NC.
      thm_idempotent: assert (Idempotent == SailReadIdempotent & SailReadIdempotent == SailWriteIdempotent);
    end
    if (Aligned) thm_aligned: assert (~LoadMisalignedFaultM & ~StoreAmoMisalignedFaultM);
    // Misaligned accesses.  Wally checks each half of an access that leaves an aligned 8-byte word; this is about one half.
    if (~Aligned & ~AnyPMP) begin
      thm_mis_atomic: if (Atomic) assert (WallyFault & SailFault);
      thm_mis_ram:    if (~Atomic & Ram & PBMT == 0 & Region) assert (~WallyFault & ~SailFault & ~LoadMisalignedFaultM & ~StoreAmoMisalignedFaultM);
      // Without the PMA's cacheability Wally does not split.  Sail does, also for an IO page.  Zicclsm asks for it only where memory is cacheable.
      thm_mis_nc:     if (~Atomic & Ram & PBMT == 1 & Region) assert (~WallyFault & ~SailFault & (LoadMisalignedFaultM | StoreAmoMisalignedFaultM));
      thm_mis_io:     if (~Atomic & Ram & PBMT == 2 & Region) assert (WallyFault & ~SailFault);
      thm_mis_mmio:   if (~Atomic & Mmio & PBMT != 1)         assert (WallyFault & (SailFault | ~Region));
      thm_mis_rom:    if (~Atomic & Rom & Region & Kind == 1) assert (~SailFault & WallyFault == (PBMT == 2) & (WallyFault | LoadMisalignedFaultM == (PBMT == 1)));
      thm_mis_romw:   if (~Atomic & Rom & Region & Kind == 2) assert (WallyFault & SailFault);
      thm_mis_mmionc: if (~Atomic & Mmio & PBMT == 1 & Region) assert (WallyFault == ~Device & SailFault & (WallyFault | LoadMisalignedFaultM | StoreAmoMisalignedFaultM));
      // An access that leaves its region.  With PBMT = 0 Wally splits it, and the second half, where nothing is, faults by thm_fault
      thm_mis_end:    if (~Atomic & (Ram | Rom | Mmio) & ~Region) assert (SailFault & (PBMT == 0 | WallyFault | LoadMisalignedFaultM | StoreAmoMisalignedFaultM));
      thm_mis_none:   if (~Atomic & ~(Ram | Rom | Mmio))      assert (WallyFault & SailFault);
    end
  end
  always_comb begin
    cov_both:       cover (Page & WallyFault & ~AnyPMP & Kind == 5);                           // a page fault and an access fault at once
    cov_bothfetch:  cover (Page & InstrAccessFaultF & PBMT == 2'b11);
    cov_missfault:  cover (Miss & AnyPMP & ~Aligned & Kind == 2);
    cov_update:     cover (Update & WallyFault);
  end
  always_comb if (~AnyPMP & ~Miss & ~Page) begin
    cov_rom_fetch:  cover (Execute & ~WallyFault & SailFault);
    cov_clint_walk: cover (Kind == 8 & ~WallyFault & SailFault & Mmio);
    cov_gap:        cover (Kind == 1 & Aligned & WallyFault & ~SailFault);
    cov_flush_rom:  cover (Kind == 6 & WallyFault & ~SailFault & Rom);
    cov_high:       cover (~Translated & Adr[63] & Adr[31:0] == 32'h80000000 & WallyFault & SailFault);
    cov_amo_nc:     cover (Kind == 5 & Aligned & ~WallyFault & ~SailFault & PBMT == 1);
    cov_zero_io:    cover (Kind == 7 & ~WallyFault & ~SailFault & PBMT == 2);
    cov_mis_end:    cover (~Aligned & ~Region & Ram & PBMT == 1 & ~WallyFault & LoadMisalignedFaultM);
    cov_mis_clint:  cover (~Aligned & Region & Device & PBMT == 1 & ~WallyFault & Kind == 2);
    cov_mis_nc:     cover (LoadMisalignedFaultM & ~WallyFault);
    cov_mis_rom:    cover (~Aligned & Rom & Kind == 1 & ~WallyFault & ~SailFault);
  end
endmodule
