// why.svh: each exclusion of rv64gc_refine.sv happens only for the reason that README.md gives, stated on the program and the inputs of the core
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

  ///////////////////////////////////////////
  // What the inputs and the program did since reset.  Each flag has the present cycle in it.
  ///////////////////////////////////////////
  logic       StallSeen, SinvalSeen, WfiSeen, TypeSeen, GoodProgram;
  logic       StallEver, SinvalEver, WfiEver, TypeEver, StallQ;
  logic [2:0] ModesUsed, ModesSeen;      // values Sv57, Sv48 and Sv39 of satp.MODE with which translation was on since the last SFENCE.VMA with rs2 = x0 that retired
  logic       TwoModes, TransOn, InM, SinvalM, WfiLateM, FullFenceM, TypeRead;
  logic [3:0] SpecMode;
  function automatic logic [2:0] ModeBit(input logic [3:0] Mode);
    ModeBit = {Mode == 4'd10, Mode == 4'd9, Mode == 4'd8};
  endfunction
  assign SpecMode   = SpecCSR.Satp[63:60];
  // translation is on for fetches, or for loads and stores (also through MPRV)
  assign TransOn    = SpecMode != 4'd0 & (SpecCSR.Priv != M | SpecCSR.MPRV & SpecCSR.MPP != M);
  assign ModesSeen  = ModesUsed | (TransOn ? ModeBit(SpecMode) : 3'd0);
  // the next instruction of the program is in M, and its fetch did not fault
  assign InM        = ValidM & ~FaultM & PCM == SpecPC;
  assign SinvalM    = InM & ~IllegalM & SysM & SInstrM[31:25] == 7'b0001011 & SInstrM[11:7] == 5'd0 & SInstrM[24:20] != 5'd0 & SpecMode != 4'd0 & SpecCSR.Priv == SUP & ~SpecCSR.TVM;
  // a WFI whose time limit applies reaches it, 2**WFI_TIMEOUT_BIT cycles, with translation on
  assign WfiLateM   = InM & SInstrM == 32'h10500073 & (SpecCSR.Priv == U | SpecCSR.Priv == SUP & SpecCSR.TW) & SpecMode != 4'd0 & WaitCycles[P.WFI_TIMEOUT_BIT];
  assign FullFenceM = InM & ~IllegalM & SysM & SInstrM[31:25] == 7'b0001001 & SInstrM[24:20] == 5'd0 & ~TrapM;
  // the walker gets a valid entry with a memory type from memory: a leaf, or at the last level (Walker is L0_RD) any entry, for the RTL puts that into the TLB too
  logic [63:0] Entry;
  assign Entry      = dut.lsu.ReadDataM;
  assign TypeRead   = WalkRead & ~dut.lsu.DCacheBusStallM & Entry[0] & Entry[62:61] != 2'b00 & (Entry[3:1] != 3'b000 | Walker == 4'd1);
  assign StallSeen  = StallEver | ExternalStall;
  assign SinvalSeen = SinvalEver | SinvalM;
  assign WfiSeen    = WfiEver | WfiLateM;
  assign TypeSeen   = TypeEver | TypeRead;
  assign TwoModes   = (ModesSeen & (ModesSeen - 3'd1)) != 3'd0;
  always_ff @(posedge clk) begin
    StallQ <= ExternalStall;
    {StallEver, SinvalEver, WfiEver, TypeEver} <= {4{~reset}} & {StallSeen, SinvalSeen, WfiSeen, TypeSeen};
    ModesUsed <= reset | Commit & FullFenceM ? 3'd0 : ModesSeen;
  end
  // The conditions of the second corollary: on the program, on its page tables, and on the input ExternalStall
  assign GoodProgram = ~StallSeen & ~SinvalSeen & ~WfiSeen & ~TypeSeen & ~TwoModes;

  ///////////////////////////////////////////
  // The reasons.  These are claimed also in the cycle of the exclusion itself
  ///////////////////////////////////////////
  always_comb if (~reset) begin
    // 1. a trap or an interrupt that ExternalStall held in M in the cycle before is gone, and M still has the same instruction
    if (Withdrawn) thm_why_withdrawn: assert (StallQ & InterruptQ & StallMQ2 & ValidM & PCM == SpecPC);
    if (Withdrawn) thm_why_gone:      assert (~IntEnabledM);                       // the program would not take an interrupt here any more
    if (LostFault) thm_why_lostfault: assert (StallQ & StallMQ2 & InM & (LoadM | StoreM | CmoM) & SpecMode != 4'd0);
    //    the trap comes in this cycle, and ExternalStall is high in it
    if (SpillLost) thm_why_spilllost: assert (ExternalStall & dut.TrapM & PCM == SpecPC & (FaultM | (LoadM | StoreM) & (&MemAdrM[5:3])));
    if (~StallSeen) thm_why_nostall:  assert (~(Withdrawn | LostFault | SpillLost));
    // 2. a legal SINVAL.VMA with rs2 other than x0 is in M, in supervisor mode with translation on, while the walker works for a fetch
    if (WalkMoves) thm_why_walkmoves: assert (SinvalM & FetchWalk);
    // 3. translation was on with two of the values Sv39, Sv48 and Sv57 of satp.MODE since the last SFENCE.VMA with rs2 = x0
    if (ModeMix)   thm_why_modemix:   assert (TwoModes & SpecMode != 4'd0);
    // 4. a WFI whose time limit applies is in M, below machine mode, for 2**WFI_TIMEOUT_BIT cycles, and translation is on
    if (WfiLimit)  thm_why_wfilimit:  assert (WfiLateM);
    // 5. a walk has read a leaf entry with a memory type, whatever menvcfg.PBMTE says
    if (TypeLost)  thm_why_typelost:  assert (TypeEver & SpecMode != 4'd0);
    //    that entry is what the program has in memory (DVal, see thm_mem), for every address, as A is arbitrary
    if (WalkRead & ~dut.lsu.DCacheBusStallM & ~WalkBad & WalkAtA) thm_why_entry: assert (Entry == DVal);
    // The second corollary
    if (GoodProgram) thm_why_none:    assert (~Undefined);
    // helpers
    inv_why_mode:  assert (SpecMode inside {4'd0, 4'd8, 4'd9, 4'd10} & (~Walking | TransOn));
    inv_why_fillD: assert (mixd.Empty | mixd.FillMode inside {4'd8, 4'd9, 4'd10} & (ModeBit(mixd.FillMode) & ~ModesSeen) == 3'd0);
    inv_why_fillI: assert (mixi.Empty | mixi.FillMode inside {4'd8, 4'd9, 4'd10} & (ModeBit(mixi.FillMode) & ~ModesSeen) == 3'd0);
    inv_why_fence: assert ((~AllD | mixd.Empty | mixd.FillMode == SpecMode & TransOn) & (~AllI | mixi.Empty | mixi.FillMode == SpecMode & TransOn));
    inv_why_typed: assert (TypeEver | ~`TLBD.Typed & ~`TLBI.Typed & (~`TLBD.Kept | `TLBD.KeptAnswer[P.PA_BITS+1:P.PA_BITS] == 2'b00) & (~`TLBI.Kept | `TLBI.KeptAnswer[P.PA_BITS+1:P.PA_BITS] == 2'b00));
    inv_why_entry: assert (TypeEver | ~(dut.lsu.PTE[0] & dut.lsu.PTE[62:61] != 2'b00 & (dut.lsu.PTE[3:1] != 3'b000 | Walker == LEAF)));
  end

  // Each of them happens in a run from reset (cover.sh)
  logic TypeI, WrongPathF;
  logic AfterWfi, AfterSinval;           // the instruction before was one of these, with translation on
  always_ff @(posedge clk)
    if (reset | Commit) begin
      AfterWfi    <= ~reset & InM & ~TrapM & SInstrM == 32'h10500073 & SpecCSR.Priv == SUP & ~SpecCSR.TW & SpecMode != 4'd0 & WaitCycles > 2;
      AfterSinval <= ~reset & InM & ~TrapM & SInstrM == 32'h16000073 & SpecCSR.Priv == SUP & SpecMode != 4'd0;
    end
  assign TypeI      = dut.ifu.immu.immu.PBMemoryType != 2'b00;
  assign WrongPathF = ValidD & RawD == 32'hfe0008e3 & PCF == PCD + 64'd4 & ~ValidE & ~ValidM;   // the fetch after a branch that is always taken
  always_comb begin
    cov_withdrawn: cover (~reset & Withdrawn);
    cov_lostfault: cover (~reset & LostFault);
    cov_spilllost: cover (~reset & SpillLost & ~FaultM);
    cov_spillbits: cover (~reset & SpillLost & FaultM);                                      // the bits of a faulted fetch look like a load or store across a line
    cov_walkmoves: cover (~reset & WalkMoves);
    cov_modemix:   cover (~reset & ModeMix);
    cov_goodmodes: cover (Commit & Commits == 4'd14 & LoadM & ~TrapM & WalkedD & Walked39 & SpecMode == 4'd9);   // from Sv39 to Sv48 with the fence
    cov_goodwfi:   cover (Commit & ~TrapM & AfterWfi);                              // the program goes on after a WFI in supervisor mode that has waited
    cov_goodsinval: cover (Commit & ~TrapM & AfterSinval);                          // the same for SINVAL.VMA with rs2 = x0
    cov_wfilimit:  cover (~reset & WfiLimit);
    cov_typeres:   cover (~reset & TypeLost & ~TypeI & ~SpecCSR.Menvcfg[62]);                // PBMT is reserved, and the access will have a page fault
    cov_type:      cover (~reset & TypeLost & ~TypeI & SpecCSR.Menvcfg[62]);
    cov_typewrong: cover (~reset & TypeLost & TypeI & WrongPathF);                           // the program never uses this page
  end
`ifdef GUIDE
  always_comb if (GUIDE inside {[80:95]}) begin
    if (GUIDE != 80 & GUIDE != 81) assume (~MTimerInt & ~MExtInt & (~SExtInt | GUIDE == 94) & ~MSwInt);
    if (GUIDE inside {94, 95}) assume (~BPWrongE & dut.lsu.PTE inside {64'd0, 64'h20400401, 64'h200800cf});   // two levels, 2 MiB at 0x80200000
    if (GUIDE inside {82, 86, 88}) assume (~ExternalStall | Commits >= 4'd10);
    if (GUIDE inside {83, 84, 85, 87, [90:93]}) assume (~ExternalStall);
    if (GUIDE inside {[82:84], 86, 88, 90, 91, 93}) assume (~BPWrongE);
    if (GUIDE == 89)          assume (~ExternalStall | Commits >= 4'd5);
    if (GUIDE == 82)          assume (dut.lsu.PTE == 64'd0);                               // an entry that is not valid
    if (GUIDE inside {83, 90}) assume (dut.lsu.PTE inside {64'd0, 64'h200000ef});           // a global gigapage
    if (GUIDE == 91)          assume (dut.lsu.PTE inside {64'd0, 64'h20400401, 64'h200000df});   // a gigapage, two levels down in Sv48 and one of 2 MiB in Sv39
    if (GUIDE == 84)          assume (dut.lsu.PTE inside {64'd0, 64'h200000df});
    if (GUIDE inside {86, 88}) assume (dut.lsu.PTE inside {64'd0, 64'h20000000200000df});   // a gigapage with PBMT = NC
    if (GUIDE == 93)          assume (dut.lsu.PTE inside {64'd0, 64'h2000005f, 64'h20000000200000df});
    if (GUIDE == 92)          assume (dut.lsu.PTE inside {64'd0, 64'h20000401, 64'h200000cf});
    if (GUIDE == 85)          assume (dut.lsu.PTE inside {64'd0, 64'h20000401, 64'h200000df});
    if (GUIDE == 87)          assume (dut.lsu.PTE inside {64'd0, 64'h20000401, 64'h200000df, 64'h20000000201000df});   // the second megapage has PBMT = NC
  end
`endif
