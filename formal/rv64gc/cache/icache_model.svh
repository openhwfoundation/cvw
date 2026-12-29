// icache_model.svh: cache_model.sv runs beside the RTL, with its free choices set to the RTL's, and its outputs are equal
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

  logic                        WitHit, WitDirty, WitEvict, WitSample;
  logic [PA_BITS-1:OFFSETLEN]  WitLine;
  logic [63:0]                 WitMem;
  assign WitHit    = HitWay != 0;
  assign WitDirty  = 1'b0;
  assign WitEvict  = 1'b0;
  assign WitSample = DphRead & HREADY;                    // the bus returns the tracked doubleword
  assign WitLine   = PAdr[PA_BITS-1:OFFSETLEN];
  assign WitMem    = AnyMem;

  logic                MCacheCommitted, MCacheStall, MCacheMiss, MCacheAccess;
  logic [WORDLEN-1:0]  MReadDataWord;
  logic [1:0]          MCacheBusRW;
  logic [PA_BITS-1:0]  MCacheBusAdr;
  cache_model #(.P(P), .PA_BITS(PA_BITS), .LINELEN(LINELEN), .NUMSETS(NUMSETS), .OFFSETLEN(OFFSETLEN), .SETLEN(SETLEN),
          .NUMWAYS(NUMWAYS), .LOGBWPL(LOGBEATS), .WORDLEN(WORDLEN), .MUXINTERVAL(16), .READ_ONLY_CACHE(1)) model(
    .clk, .reset, .FlushStage, .Stall, .FetchBuffer, .CacheBusAck, .CacheBusAdr(MCacheBusAdr), .CacheStall(MCacheStall), .CacheBusRW(MCacheBusRW),
    .ReadDataWord(MReadDataWord), .SelHPTW('0), .CacheMiss(MCacheMiss), .CacheAccess(MCacheAccess), .ByteMask('0), .BeatCount('0), .SelBusBeat('0),
    .WriteData('0), .CacheRW, .FlushCache('0), .NextSet, .PAdr, .CacheCommitted(MCacheCommitted), .InvalidateCache, .InvalidateFlushStage, .CMOpM('0));

  always_comb begin
    if (Live & ~reset) begin
      thm_model_commit: assert (MCacheCommitted == CacheCommitted);
      thm_model_stall:  assert (MCacheStall == CacheStall);
      thm_model_miss:   assert (MCacheMiss == CacheMiss);
      thm_model_access: assert (MCacheAccess == CacheAccess);
      thm_model_rw:     assert (MCacheBusRW == CacheBusRW);
      thm_model_adr:    assert (MCacheBusAdr == CacheBusAdr);
      if (~InvalidateCache) thm_model_data: assert (MReadDataWord == ReadDataWord);   // nobody uses it while the cache is invalidated
    end
    if (Started) begin
      inv_m_track: assert (model.Started & model.Track == Track);
      inv_m_delay: assert (model.cachefsm.resetDelay == icache.cachefsm.resetDelay);
      if (RstCnt != 0) inv_m_reset: assert (model.State == ACCESS & ~model.HitHeld & ~model.AfterFill & ~model.Present);
    end else inv_m_start: assert (~model.Started);
    if (Live) begin
      inv_m_state: assert (model.State == CState);
      if (model.HitHeld & ~reset) inv_m_hit: assert (CacheRW == 0 | HitWay != 0);
      if (CState != ADDRESS_SETUP) inv_m_nofill: assert (~model.AfterFill);
      else                         inv_m_after:  assert (model.AfterFill);
      if (cacheenv.FillLine == Track[PA_BITS-1:OFFSETLEN] & (CState == WRITE_LINE | CState == ADDRESS_SETUP)) inv_m_filled: assert (model.Filled == Fetched);
      if (CState == FETCH & BState == CACHE_FETCH & ~reset & TrackLine & Beat > TrackBeat) inv_m_sample: assert (model.Filled == Fetched);
    end
  end
  for (genvar i = 0; i < NUMWAYS; i++) begin : modelways
    always_comb if (Live & H[i]) inv_m_copy: assert (model.Present & model.Val == Data[i]);
  end
