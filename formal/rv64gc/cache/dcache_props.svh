// dcache_props.svh: theorem and invariant of dcache_refine.sv
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

  logic [LOGBEATS-1:0] Beat;                              // the beat whose data is on the bus
  logic                G;                                 // the claims hold from here
  logic                SetTrack;                          // the request is for the tracked set
  logic                CleanOp;                           // cbo.clean or cbo.flush: the line that hits is written back
  logic [NUMWAYS-1:0]  WbWay, Passed;
  logic                WbTrack;                           // the line on its way to the bus is the tracked one
  logic [63:0]         Fetched;                           // the tracked beat in the fetch buffer
  logic                Touched, Filled;

  assign G        = Live & ~Alias;                        // G is needed only where Val and Mem are compared
  assign Beat     = ahb.BeatCountDelayed;
  assign SetTrack = PAdr[SETTOP-1:OFFSETLEN] == TrackSet;
  assign CleanOp  = CMOpM[1] | CMOpM[2];
  assign Fetched  = FetchBuffer[64*TrackBeat+:64];
  for (genvar i = 0; i < NUMWAYS; i++) begin : wb
    assign WbWay[i]  = H[i] & (CState == WRITEBACK ? SetTrack & (CleanOp ? TrackLine : Victim[i]) : CState == FLUSH_WRITEBACK & FlushAdr == TrackSet & FlushWay[i]);
    assign Passed[i] = TrackSet < FlushAdr | TrackSet == FlushAdr & (NUMWAYS'(1) << i) < FlushWay;
  end
  assign WbTrack = |WbWay;
  always_ff @(posedge clk) begin
    Touched <= Started & ~reset & (Touched | (CacheRW[0] | CMOpM[3]) & TrackLine & ~FlushStage);  // stored to since reset
    Filled  <= Started & ~reset & (CacheMiss | Filled & Finished & Stall);                        // the finished access was a miss
  end

  // A walk that takes the output of the cache for an uncached entry (U1's exception) gets 0, if the line was never requested as cached.
  // Such a page table entry is not valid.
  logic Held, WalkRead;
  always_ff @(posedge clk) Held <= Started & ~reset & (Held | Access & TrackLine & ~FlushStage);
  assign WalkRead = SelHPTW & cacheenv.SelHPTWQ & cacheenv.SameSet & ~Access & ~FlushCache & ~cacheenv.FlushCacheQ & ~cacheenv.ResetQ;

  ///////////////////////////////////////////
  // Theorem
  ///////////////////////////////////////////
  always_comb if (Live & ~reset & WalkRead & CState == ACCESS & TrackLine & ~Held) thm_never: assert (ReadDataWord == 0);
  // U1's other exception, a walker's write that faults: nothing starts on the bus or in the cache
  always_comb if (Live & ~reset & busenv.Uncached & Cacheable & BusRW == 2'b01) thm_unc_flushed: assert (HTRANS == 0 & BState == ADR_PHASE & CState == ACCESS & CacheBusRW == 0);
  // the excuse for a request with another set (R5) is never for one that is not flushed
  always_comb if (Live & ~reset & Access & ~FlushStage) thm_setgood: assert (~cacheenv.SetBad);
  for (genvar w = 0; w < WORDLEN/64; w++) begin : word
    logic [LOGBEATS:0] Adr;
    assign Adr = {1'b0, PAdr[OFFSETLEN-1:3]} + (LOGBEATS+1)'(w);
    always_comb if (G & ~reset & CacheRW[1] & ~cacheenv.SetBad & (~CacheStall | CacheMiss)) begin
      // a load returns the current value, and an AMO the value before its store
      if (TrackLine & Adr == {1'b0, TrackBeat}) thm_load:   assert (ReadDataWord[64*w+:64] == (Finished ? ValOld : Val));
      if (Adr[LOGBEATS])                        thm_beyond: assert (ReadDataWord[64*w+:64] == 0);
    end
  end
  always_comb if (G & ~reset) begin
    // a miss is filled and written once: CacheMiss is high in exactly one cycle before the access finishes
    if (CacheMiss)                              thm_once:     assert (~Filled & |CacheRW);
    if (Finished & |CacheRW)                    thm_filled:   assert (Filled);
    if (Finished & CMOpM[3] & TrackLine)        thm_zero:     assert (Val == 0);
    if (Finished & |CMOpM[2:0] & TrackLine)     thm_cbo:      assert (Mem == Val & ~DphWrite);
    if (Finished & (CMOpM[0] | CMOpM[2]) & TrackLine) thm_dropped: assert (H == 0);
    if (Finished & FlushCache)                  thm_fencei:   assert (Mem == Val & ~DphWrite);
    // the bus writes the current value, whole, and only if a store has touched the line
    if (DphWrite)                               thm_buswrite: assert (HWDATA == Val & HWSTRB == '1 & Touched);
    // the current value is never lost: it is in memory, or in one way that is marked dirty, or on its way during a flush
    thm_notlost: assert (Mem == Val | (|(H & D)) | (|WbWay));
    thm_oneway:  assert ((H & (H - 1'b1)) == 0);
  end

  ///////////////////////////////////////////
  // Invariant
  ///////////////////////////////////////////
  always_comb begin
    // reset
    if (Started) begin
      inv_rst1: assert (cacheenv.ResetQ == (RstCnt != 0) & (RstCnt == 0 | cacheenv.ResetQQ == (RstCnt > 1)) & dcache.cachefsm.resetDelay == cacheenv.ResetQ & busenv.ResetQ == cacheenv.ResetQ);
      inv_rst2: assert (cacheenv.Started & busenv.Started & (Live | RstCnt == 1) & RstCnt != 3);
    end else inv_rst0: assert (~Live & ~Alias & RstCnt == 0 & ~ReadSince & ~cacheenv.Started & ~busenv.Started & ~cacheenv.ResetQ & ~cacheenv.ResetQQ & ~busenv.ResetQ);
    if (Started & RstCnt != 0) inv_rst3: assert (CState == ACCESS & BState == ADR_PHASE & Beat == 0 & BeatCount == 0 & FlushAdr == 0 & ~DphRead & ~DphWrite & ~Alias & Val == Mem & ~ReadSince);
    if (Started & RstCnt > 1)  inv_rst4: assert (V == 0 & FlushWay == 1);
    if (Live & (CState != ACCESS | Access & ~reset & ~cacheenv.SetBad)) inv_readsince: assert (ReadSince);
  end
  for (genvar i = 0; i < NUMWAYS; i++) begin : ways
    always_comb if (Live) begin
      if (H[i] & G)                                        inv_data:     assert (Data[i] == Val);
      if (H[i] & ~D[i] & ~WbWay[i] & ~reset & G)           inv_clean:    assert (Mem == Val);
      if (H[i] & D[i])                                     inv_touched:  assert (Touched);
      // what is read from the arrays is what they hold
      if (ReadSince & CState != ADDRESS_SETUP)             inv_read:     assert (ValidWay[i] == VRead[i] & (~VRead[i] | DirtyWay[i] == DRead[i]));
      if ((CState == FETCH | CState == WRITE_LINE) & SetTrack & Victim[i] & H[i] & ~reset & G)
                                                           inv_evicted:  assert (Mem == Val);
      if (CState == WRITEBACK & ~CleanOp & SetTrack & Victim[i] & ~reset) inv_victim: assert (V[i] & D[i]);
      if (CState == FLUSH_WRITEBACK & FlushAdr == TrackSet & FlushWay[i]) inv_flushway: assert (V[i] & ~D[i] & (~H[i] | Touched));
      if ((CState == FLUSH | CState == FLUSH_WRITEBACK) & H[i] & Passed[i]) inv_passed: assert (~D[i]);
      if (CState == ADDRESS_SETUP & FlushCache & H[i] & ~reset) inv_allpassed: assert (~D[i]);
    end
  end
  always_comb if (Live) begin
    if (~Held)                                             inv_held:     assert (H == 0 & (reset | ~(Access & TrackLine) | CState == ACCESS));
    if (WalkRead & CState == ACCESS & ~reset)              inv_walkadr:  assert (ReadSince & TagAdr == PAdr[SETTOP-1:OFFSETLEN]);
    inv_oneway: assert ((H & (H - 1'b1)) == 0);
    if (H == 0 & G)                                            inv_absent:   assert (Mem == Val);
    if (CState == WRITEBACK & CleanOp & TrackLine & ~reset) inv_cleanhit: assert (|(H & D));
    if (CState == WRITEBACK & CleanOp & SetTrack & ~reset)  inv_cleanany: assert (HitWay != 0);
    // read addresses
    if (CState == ACCESS & Access & ~reset & ~cacheenv.SetBad) inv_tagadr:   assert (TagAdr == PAdr[SETTOP-1:OFFSETLEN]);
    if (CState == ACCESS & CacheRW[1] & ~reset & ~cacheenv.SetBad) inv_dataadr:  assert (DataAdr == PAdr[SETTOP-1:OFFSETLEN]);
    if ((CState == FETCH | CState == WRITEBACK | CState == WRITE_LINE) & ~reset)
                                                           inv_missadr:  assert (TagAdr == PAdr[SETTOP-1:OFFSETLEN] & DataAdr == PAdr[SETTOP-1:OFFSETLEN]);
    if (CState == FLUSH | CState == FLUSH_WRITEBACK)       inv_flushadr: assert (TagAdr == FlushAdr & DataAdr == FlushAdr);
    else                                                   inv_flushidle: assert (FlushAdr == 0 & FlushWay == 1);
    inv_flushonehot: assert (FlushWay != 0 & (FlushWay & (FlushWay - 1'b1)) == 0);
    // the victim is the same in every state of a miss
    if ((CState == FETCH | CState == WRITEBACK | CState == WRITE_LINE) & ~reset) inv_lrumiss: assert (CurrLRU == LRUSet);
    if (CState == ACCESS & Access & HitWay == 0 & ~reset & ~cacheenv.SetBad) inv_lru:      assert (CurrLRU == LRUSet);
    // requests
    if (~reset) begin
      if (CState == FETCH | CState == WRITE_LINE)          inv_reqmiss:  assert (|CacheRW);
      if (CState == WRITEBACK)                             inv_reqwb:    assert ((|CacheRW) | (|CMOpM[3:1]));
      if (CState == FLUSH | CState == FLUSH_WRITEBACK)     inv_reqflush: assert (FlushCache);
      if ((CState == FETCH | CState == WRITE_LINE | CState == WRITEBACK & ~CleanOp) & TrackLine) inv_miss: assert (H == 0);
    end
    // cache and bus state machines
    if (CState > FLUSH_WRITEBACK)                          inv_state:    assert (1'b0);
    if (CState == FETCH)                                   inv_busfetch: assert (BState == ADR_PHASE | BState == CACHE_FETCH);
    else if (CState == WRITEBACK | CState == FLUSH_WRITEBACK) inv_buswb: assert (BState == ADR_PHASE | BState == CACHE_WRITEBACK);
    else if (CState != ACCESS & CState != ADDRESS_SETUP)   inv_busidle:  assert (BState == ADR_PHASE);
    else                                                   inv_busunc:   assert (BState != CACHE_FETCH & BState != 7);
    if (BState == CACHE_FETCH | BState == CACHE_WRITEBACK) inv_beat:     assert (BeatCount == LOGBEATS'(Beat + 1'b1));
    else                                                   inv_nobeat:   assert (BeatCount == 0 & (Beat == 0 | BState == MEM3));   // cbo.zero ends in MEM3
    if ((CState == ACCESS | CState == ADDRESS_SETUP) & BState != ADR_PHASE & ~reset & BState != MEM3) inv_uncached: assert (busenv.Uncached & (BState != CACHE_WRITEBACK | BusCMOZero));
    if (BState == MEM3 & ~reset)                           inv_mem3:     assert (~Access & ~FlushCache);
    // the tracked doubleword on the bus
    if (DphWrite & ~reset & G)                             inv_dphwrite: assert (BState == CACHE_WRITEBACK & WbTrack & Beat == TrackBeat & HWDATA == Val & HWSTRB == '1);
    if (WbTrack & BState == CACHE_WRITEBACK & ~reset & G)  inv_wbbeat:   assert (DphWrite == (Beat == TrackBeat) & (Beat <= TrackBeat | Mem == Val));
    if (CState == FETCH & TrackLine & BState == CACHE_FETCH & ~reset) begin
      inv_fetchbeat: assert (DphRead == (Beat == TrackBeat));
      if (Beat > TrackBeat & G)                            inv_fetched:  assert (Fetched == Val);
    end
    if (CState == WRITE_LINE & TrackLine & ~reset & G)     inv_fill:     assert (Fetched == Val);
    if (CState == ADDRESS_SETUP & |CacheRW & ~reset) begin
      inv_filled: assert (Filled);
      if (TrackLine & G)                                   inv_filldata: assert (Fetched == ValOld);
    end
    if (CState != ADDRESS_SETUP)                           inv_notfilled: assert (~Filled);
    // finished cache-management operations
    if (CState == ADDRESS_SETUP & CMOpM[3] & TrackLine & ~reset & G)     inv_zero: assert (Val == 0);
    if (CState == ADDRESS_SETUP & |CMOpM[2:0] & TrackLine & ~reset & G)  inv_cbo:  assert (Mem == Val);
    if (CState == ADDRESS_SETUP & (CMOpM[0] | CMOpM[2]) & TrackLine & ~reset) inv_drop: assert (H == 0);
  end
