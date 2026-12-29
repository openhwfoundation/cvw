// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Included at the end of rv64gc_refine.sv.  Written for the ledger of ../join.  The core proof gives the specification the answers T1M, T2M, D1M and D2M of the TLBs and the
// walker, and ../mmu proves that an answer is right for the address and the CSRs that the TLB had in that cycle.  Here: these are the address and the CSRs of
// the instruction that retires, and a fence reaches both TLBs before it retires.
  typedef struct packed { logic Epoch; logic [63:0] Satp; logic [1:0] Priv, MPP; logic MPRV, MXR, SUM, PBMTE, ADUE; } state_t;   // what a translation depends on
  typedef struct packed { logic [63:0] VAdr; state_t S; } asked_t;
  state_t StateNow;
  asked_t AskF, HalfAF, A1D, A2D, A1E, A2E, A1M, A2M, AskM, KeepAM, HalfAM, AD1M;
  logic   Epoch = 1'b0, SpD, SpE, SpM, IsFenceM, IsSyncM, SeenD, SeenI, AllD, AllI, NowD, NowI;
  logic [63:0] PC2M, Line2M;
  assign StateNow = {Epoch, DutCSR.Satp, DutCSR.Priv, DutCSR.MPP, DutCSR.MPRV, DutCSR.MXR, DutCSR.SUM, DutCSR.Menvcfg[62:61]};
  assign AskF     = {`TLBI.VAdr, StateNow};
  assign AskM     = Walking ? KeepAM : {`TLBD.VAdr, StateNow};               // as NowM
  assign AD1M     = AlSpill ? HalfAM : AskM;                                 // as D1M
  assign PC2M     = PCM + 64'd2;
  assign Line2M   = {MemAdrM[63:6] + 58'd1, 6'b0};
  // SFENCE.VMA and SINVAL.VMA; and those after which no older fetch may be used: SFENCE.VMA and SFENCE.INVAL.IR
  assign IsFenceM = ValidM & ~FaultM & ~IllegalM & SysM & SInstrM[31:25] inside {7'b0001001, 7'b0001011} & ~TrapM;
  assign IsSyncM  = ValidM & ~FaultM & ~IllegalM & SysM & (SInstrM[31:25] == 7'b0001001 | SInstrM[31:20] == 12'h181);
  assign NowD     = `TLBD.TLBFlush;
  assign NowI     = `TLBI.TLBFlush;
  always_ff @(posedge clk) begin
    if (Commit & IsSyncM & ~TrapM) Epoch <= ~Epoch;
    if (~SpillF)     HalfAF     <= AskF;
    if (~dut.StallD) {A1D, A2D, SpD} <= {SpillF ? HalfAF : AskF, AskF, SpillF};
    if (~dut.StallE) {A1E, A2E, SpE} <= {A1D, A2D, SpD};
    if (~dut.StallM) {A1M, A2M, SpM} <= {A1E, A2E, SpE};
    if (~Walking)    KeepAM     <= AskM;
    if (~AlSpill)    HalfAM     <= AskM;
    {SeenD, SeenI, AllD, AllI} <= {4{~reset & ValidM & ~Commit}} & {SeenD | NowD, SeenI | NowI, AllD | NowD & `TLBD.TLBFlushAll, AllI | NowI & `TLBI.TLBFlushAll};
  end
  always_comb if (~reset) begin
    // the TLBs and the walker see the CSRs of the core
    thm_seen_i: assert ({`TLBI.SATP_MODE, `TLBI.SATP_ASID, `TLBI.EffectivePrivilegeModeW, `TLBI.STATUS_MXR, `TLBI.STATUS_SUM, `TLBI.ENVCFG_PBMTE, `TLBI.ENVCFG_ADUE} ==
                        {DutCSR.Satp[63:44], DutCSR.Priv, DutCSR.MXR, DutCSR.SUM, DutCSR.Menvcfg[62:61]});
    thm_seen_d: assert ({`TLBD.SATP_MODE, `TLBD.SATP_ASID, `TLBD.STATUS_MXR, `TLBD.STATUS_SUM, `TLBD.ENVCFG_PBMTE, `TLBD.ENVCFG_ADUE} ==
                        {DutCSR.Satp[63:44], DutCSR.MXR, DutCSR.SUM, DutCSR.Menvcfg[62:61]} & (Walking | `TLBD.EffectivePrivilegeModeW == DataPriv));
    thm_seen_w: assert ({`WLK.SATP_REGW, `WLK.PrivilegeModeW, `WLK.STATUS_MPRV, `WLK.STATUS_MPP, `WLK.STATUS_MXR, `WLK.STATUS_SUM, `WLK.ENVCFG_ADUE} ==
                        {DutCSR.Satp, DutCSR.Priv, DutCSR.MPRV, DutCSR.MPP, DutCSR.MXR, DutCSR.SUM, DutCSR.Menvcfg[61]});
    if (Commit & FetchOn) begin
      thm_ask_f1: assert (A1M == {PCM, StateNow});
      if (~(FaultM & FaultAdrM == PCM) & ~CompM) thm_ask_f2: assert (A2M.VAdr[63:6] == PC2M[63:6] & A2M.S == StateNow);
    end
    if (Commit & DataOn & (LoadM | StoreM | CmoM) & (~TrapM | DataFaultM & ~dut.priv.priv.InterruptM & ~EarlyM)) begin
      thm_ask_d1: assert (AD1M == {MemAdrM, StateNow});
      if (SplitM & FirstOKM) thm_ask_d2: assert (AlSpill & AskM.VAdr[63:6] == Line2M[63:6] & AskM.S == StateNow);
    end
    if (Commit & IsFenceM) thm_fenced: assert ((SeenD | NowD) & (SeenI | NowI) & (SInstrM[24:20] != 5'd0 | (AllD | NowD & `TLBD.TLBFlushAll) & (AllI | NowI & `TLBI.TLBFlushAll)));
    // helpers
    inv_ask_half: assert (~SpillF | HalfAF == {PCF, StateNow});
    inv_ask_i:    assert (`TLBI.VAdr == dut.PCSpillF);
    inv_ask_D:    assert (~ValidD | A1D == {PCD, StateNow} & A2D.S == StateNow & A2D.VAdr[63:6] == PCD[63:6] + {57'b0, SpD} & (~SpD | (&PCD[5:1])));
    inv_ask_E:    assert (~ValidE | A1E == {PCE, StateNow} & A2E.S == StateNow & A2E.VAdr[63:6] == PCE[63:6] + {57'b0, SpE} & (~SpE | (&PCE[5:1])));
    inv_ask_M:    assert (~ValidM | A1M == {PCM, StateNow} & A2M.S == StateNow & A2M.VAdr[63:6] == PCM[63:6] + {57'b0, SpM} & (~SpM | (&PCM[5:1])));
    // an instruction of 32 bits at the end of a line is fetched in two halves, unless the first one faults
    inv_two_D:    assert (~ValidD | FlushDQ & StallDQ2 | SpD == dut.ifu.Spill.SelSpillD & (~(&PCD[5:1]) | SpD | RawD[1:0] != 2'b11 | BadD));
    inv_two_E:    assert (~ValidE | SpE == dut.ifu.Spill.SelSpillE & (~(&PCE[5:1]) | SpE | RawE[1:0] != 2'b11 | BadE));
    inv_two_M:    assert (~ValidM | ~(&PCM[5:1]) | SpM | CompM | FaultM & FaultAdrM == PCM);
    inv_fenced:   assert (~(IsFenceM & StallMQ2) | SeenD & SeenI & (SInstrM[24:20] != 5'd0 | AllD & AllI));
    inv_ask_keep: assert (~(Walking & ValidM & (LoadM | StoreM | CmoM)) | KeepAM == {`LS.IEUAdrExtM[63:0], StateNow});
    inv_ask_two:  assert (~AlSpill | HalfAM == {MemAdrM, StateNow});
  end
  cov_ask_f2: cover property (@(posedge clk) Commit & FetchOn & SpM & ~TrapM);
