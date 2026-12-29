// dcache_model.svh: cache_model.sv runs beside the RTL, with its free choices set to the RTL's, and its outputs are equal
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

  logic                        WitHit, WitDirty, WitEvict, WitSample;
  logic [PA_BITS-1:OFFSETLEN]  WitLine;
  logic [63:0]                 WitMem;
  logic [PA_BITS-1:SETTOP]     VictimTag;
  always_comb begin
    VictimTag = '0;
    for (int i = 0; i < NUMWAYS; i++) if (Victim[i]) VictimTag = VictimTag | ReadTag[i];
  end
  assign WitHit    = HitWay != 0;
  assign WitDirty  = CleanOp ? dcache.HitLineDirty : dcache.LineDirty;
  assign WitEvict  = DphWrite & HREADY;                   // the tracked doubleword reaches the bus memory
  assign WitSample = 1'b0;
  assign WitLine   = FlushCache ? CacheBusAdr[PA_BITS-1:OFFSETLEN] : {VictimTag, PAdr[SETTOP-1:OFFSETLEN]};
  assign WitMem    = AnyMem;

  logic                MCacheCommitted, MCacheStall, MCacheMiss, MCacheAccess;
  logic [WORDLEN-1:0]  MReadDataWord;
  logic [1:0]          MCacheBusRW;
  logic [PA_BITS-1:0]  MCacheBusAdr;
  cache_model #(.P(P), .PA_BITS(PA_BITS), .LINELEN(LINELEN), .NUMSETS(NUMSETS), .OFFSETLEN(OFFSETLEN), .SETLEN(SETLEN),
          .NUMWAYS(NUMWAYS), .LOGBWPL(LOGBEATS), .WORDLEN(WORDLEN), .MUXINTERVAL(P.LLEN), .READ_ONLY_CACHE(0)) model(
    .clk, .reset, .Stall, .SelBusBeat, .FlushStage, .CacheRW, .FlushCache, .NextSet, .PAdr, .ByteMask, .BeatCount, .WriteData, .SelHPTW,
    .CacheStall(MCacheStall), .CacheMiss(MCacheMiss), .CacheAccess(MCacheAccess), .CacheCommitted(MCacheCommitted), .CacheBusAdr(MCacheBusAdr),
    .ReadDataWord(MReadDataWord), .FetchBuffer, .CacheBusRW(MCacheBusRW), .CacheBusAck,
    .InvalidateCache(1'b0), .InvalidateFlushStage(FlushStage), .CMOpM);

  logic AliasEver = 1'b0, GM;                             // the model does not see uncached stores, not even after a reset
  always_ff @(posedge clk) AliasEver <= AliasEver | AliasNow;
  assign GM = G & ~AliasEver;

  logic VictimPhase, WbPending;                           // the tracked line is the victim of a miss; it is still to be written
  assign VictimPhase = (CState == WRITEBACK | CState == FETCH | CState == WRITE_LINE) & ~CleanOp & SetTrack & |(Victim & H);
  assign WbPending   = WbTrack & (BState == ADR_PHASE | Beat <= TrackBeat);
  always_comb begin
    if (GM & ~reset) begin
      thm_model_commit: assert (MCacheCommitted == CacheCommitted);
      thm_model_stall:  assert (MCacheStall == CacheStall);
      thm_model_miss:   assert (MCacheMiss == CacheMiss);
      thm_model_access: assert (MCacheAccess == CacheAccess);
      thm_model_rw:     assert (MCacheBusRW == CacheBusRW);
      thm_model_adr:    assert (MCacheBusAdr == CacheBusAdr);
      thm_model_data: assert (MReadDataWord == ReadDataWord);
      inv_m_asked:    assert (model.Asked == Held);
    end
    if (Started) begin
      inv_m_track:    assert (model.Started & model.Track == Track);
      if (RstCnt != 0) inv_m_reset: assert (model.State == ACCESS & model.FlushCount == 0 & ~model.Dirty & ~model.HitHeld & ~model.AfterFill & model.Val == model.Mem & (AliasEver | model.Mem == Mem));
    end else inv_m_start: assert (~model.Started);
    inv_m_alias: assert (~Alias | AliasEver);
    if (Started)      inv_m_delay: assert (model.cachefsm.resetDelay == dcache.cachefsm.resetDelay);
    if (GM) begin
      if (~cacheenv.ResetQ) inv_m_stallq: assert (model.env.CacheStallQ == cacheenv.CacheStallQ);
      inv_m_setbad:   assert (model.env.SetBadQ == cacheenv.SetBadQ);
      inv_m_val:      assert (model.Val == Val & model.Mem == Mem);
      if (~model.Dirty) inv_m_clean: assert (Mem == Val);
      if (~reset) begin
        if (|(H & D) & ~VictimPhase & ~(CState == WRITEBACK & WbTrack)) inv_m_dirty: assert (model.Dirty);
        if (VictimPhase & CState != WRITEBACK)            inv_m_gone:  assert (~model.Dirty);
        if (WbPending)                                    inv_m_wb:    assert (model.Dirty);
        if (WbTrack & BState == CACHE_WRITEBACK & Beat > TrackBeat) inv_m_wbdone: assert (~model.Dirty);
        if (model.Dirty)                                  inv_m_absent: assert (|(H & D) | WbPending);
        if (CState == ADDRESS_SETUP & |CacheRW & TrackLine) inv_m_old: assert (model.Filled == ValOld);
        if (CState == ADDRESS_SETUP) inv_m_after: assert (model.AfterFill == Filled);
      end
    end
    if (Live & ~AliasEver) begin
      inv_m_state:    assert (model.State == CState);
      inv_m_count:    assert (16'(model.FlushCount) == Position);
      if (CState != ADDRESS_SETUP) inv_m_nofill: assert (~model.AfterFill);
      // the access that hit is still there, or it has gone away and nothing has taken its place
      if (model.HitHeld & ~reset)    inv_m_hit: assert (CMOpM == 0 & ~FlushCache & (CacheRW == 0 | HitWay != 0));
      if (model.HitHeld)             inv_m_held: assert (CState == ACCESS);
    end
    if (GM & ~reset & (CState == WRITEBACK | CState == FLUSH_WRITEBACK)) inv_m_line: assert (model.WbLineQ == CacheBusAdr[PA_BITS-1:OFFSETLEN] | CacheBusAck);
  end
