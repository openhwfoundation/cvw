// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// small.sv: small modules that stand for RTL, beside what they stand for.  small.sh builds each top alone

// fregfile_any.sv of ../fpu: any register file gives one of its values.  fregfile_model.sv is proved beside the RTL there
module file_on (
  input logic                clk, reset, we4,
  input logic [4:0]          a1, a2, a3, a4,
  input logic [63:0]         wd4
);
  logic [63:0] r1, r2, r3, m1, m2, m3;
  fregfile_model #(64) rtl(.clk, .reset, .we4, .a1, .a2, .a3, .a4, .wd4, .rd1(r1), .rd2(r2), .rd3(r3));
  fregfile #(64) model(.clk, .reset, .we4, .a1, .a2, .a3, .a4, .wd4, .rd1(m1), .rd2(m2), .rd3(m3));
  always_comb begin
    pick_values: assume ({model.any2, model.any3} == {r2, r3} & model.rd1 == r1);
    thm_file:    assert ({m1, m2, m3} == {r1, r2, r3});
    cov_file:    cover (~reset & a1 == a3 & a1 != a2 & r1 == 5 & r2 == 6);
  end
endmodule

// pmp_lines.sv of ../sail: any function of the block and the privilege, when the harness gives its values for two blocks.  F is that function
module lines_on (
  input logic [55:6]       Adr, Block0, Block1,
  input logic [1:0]        Priv, Expected,
  input logic [2:0]        F, F0, F1                 // {X, W, R} for Adr with Priv, and for the two blocks with Expected
);
  logic [15:0][7:0]  Cfg;
  logic [15:0][53:0] Addr;
  logic              X, W, R;
  always_comb begin
    Cfg = '0;
    Addr = '0;
    Cfg[0][2:0] = F0;
    Cfg[1][2:0] = F1;
    Cfg[2][1:0] = Expected;
    Addr[0][49:0] = Block0;
    Addr[1][49:0] = Block1;
  end
  pmp_perm #(P) model(.*);
  always_comb begin
    pick_function: assume ((Block0 != Block1 | F0 == F1) & (Priv != Expected | (Adr != Block0 | F == F0) & (Adr != Block1 | F == F1)));
    pick_any:      assume (model.Any == F);
    thm_lines:     assert ({X, W, R} == F);
    cov_lines:     cover (Adr == Block1 & Adr != Block0 & Priv == Expected & F == 3'b101);
  end
endmodule

// tick.v of ../fpu: a flip-flop with Tick at its clock input becomes one that takes D in a cycle with Tick
module tick_on (
  input logic       clk, Tick,
  input logic [3:0] D
);
  logic       Started = 1'b0;
  logic [3:0] Mapped, Enabled;
  always_ff @(posedge Tick) Mapped <= D;
  always_ff @(posedge clk) begin
    Started <= 1'b1;
    if (Tick) Enabled <= D;
  end
  always_comb begin
    if (~Started) pick_start: assume (Mapped == Enabled);
    thm_tick: assert (Mapped == Enabled);
    cov_tick: cover (Started & ~Tick & Mapped == 5 & D == 3);
  end
endmodule

// pma_stubs.sv of ../mmu: a PMP checker and a TLB for pma_equiv.sv.  small.sh renames its modules
module stubs_on (
  input logic [P.PA_BITS-1:0]   PhysicalAddress,
  input logic [1:0]             EffectivePrivilegeModeW, Size,
  input logic [7:0]             Cfg[15:0],
  input logic [P.PA_BITS-3:0]   Addr[15:0],
  input logic                   ExecuteAccessF, WriteAccessM, ReadAccessM,
  input logic [3:0]             CMOpM,
  input logic                   AnyPMP,
  // any answer of a TLB
  input logic                   Translate, Miss, Fault, UpdateDA,
  input logic [P.PA_BITS-1:0]   PAdr,
  input logic [1:0]             PBMT
);
  logic [2:0]           Rtl, Stub;
  logic [7:0]           StubCfg[15:0];
  logic [P.PA_BITS-3:0] StubAddr[15:0];
  for (genvar i = 0; i < 16; i++) begin : pmp
    assign StubCfg[i]  = {7'b0, AnyPMP};
    assign StubAddr[i] = '0;
  end
  pmpchecker #(P) rtl(.PhysicalAddress, .EffectivePrivilegeModeW, .PMPCFG_ARRAY_REGW(Cfg), .PMPADDR_ARRAY_REGW(Addr), .ExecuteAccessF, .WriteAccessM, .ReadAccessM, .Size, .CMOpM,
    .PMPInstrAccessFaultF(Rtl[2]), .PMPLoadAccessFaultM(Rtl[1]), .PMPStoreAmoAccessFaultM(Rtl[0]));
  pmpchecker_stub #(P) stub(.PhysicalAddress, .EffectivePrivilegeModeW, .PMPCFG_ARRAY_REGW(StubCfg), .PMPADDR_ARRAY_REGW(StubAddr), .ExecuteAccessF, .WriteAccessM, .ReadAccessM, .Size, .CMOpM,
    .PMPInstrAccessFaultF(Stub[2]), .PMPLoadAccessFaultM(Stub[1]), .PMPStoreAmoAccessFaultM(Stub[0]));
  logic                 StubTranslate, StubMiss, StubFault, StubUpdateDA;
  logic [P.PA_BITS-1:0] StubPAdr;
  logic [1:0]           StubPBMT;
  tlb_stub #(P) tlb(.clk(1'b0), .reset(1'b0), .SATP_MODE({Translate, 3'b0}), .SATP_ASID('0), .STATUS_MXR(1'b0), .STATUS_SUM(1'b0), .STATUS_MPRV(1'b0), .STATUS_MPP(2'b0),
    .ENVCFG_PBMTE(1'b0), .ENVCFG_ADUE(1'b0), .EffectivePrivilegeModeW, .ReadAccess(ReadAccessM), .WriteAccess(WriteAccessM), .CMOpM, .DisableTranslation(1'b0), .VAdr('0),
    .PTE({PBMT, 3'b0, Miss, Fault, UpdateDA, PAdr}), .PageTypeWriteVal('0), .TLBWrite(1'b0), .TLBFlush(1'b0), .TLBFlushAll(1'b0),
    .TLBPAdr(StubPAdr), .TLBMiss(StubMiss), .Translate(StubTranslate), .TLBPageFault(StubFault), .UpdateDA(StubUpdateDA), .PBMemoryType(StubPBMT));
  always_comb begin
    pick_fault: assume (AnyPMP == |Rtl);
    // the accesses of pma_equiv.sv: a fetch, a load, a store, both, or one cache operation
    asm_onekind: assume ($onehot0({ExecuteAccessF, ReadAccessM | WriteAccessM, CMOpM}));
    thm_pmp:     assert (Stub == Rtl);
    thm_tlb: assert ({StubTranslate, StubPAdr, StubPBMT, StubMiss, StubFault, StubUpdateDA} == {Translate, PAdr, PBMT, Miss, Fault, UpdateDA});
    cov_store:   cover (Rtl[0] & CMOpM == 4'b0010);
    cov_load:    cover (Rtl[1] & Translate & ~Miss & ~Fault & ~UpdateDA);
  end
endmodule
