///////////////////////////////////////////
// fencei_refine.sv
//
// Purpose: FENCE.I: a fetch after it returns what the data cache side held then or later, although the two caches meet only in the bus memory
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwfoundation/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// Both caches are cache_model.sv, which dcache_refine and icache_refine prove to allow everything that the RTL does.
// They track the same doubleword, and the instruction cache is filled from the memory that the data cache writes.
// FENCE.I is done in the cycle in which it leaves the M stage: the data cache has finished FlushCache, and InvalidateCache is high.
// Probe is an arbitrary value.  Seen says that the current value of the tracked doubleword has been Probe since the last FENCE.I or reset.

`include "config.vh"
import cvw::*;
`include "parameter-defs.vh"

module fencei_refine #(
`ifdef SMALL                                             // for the covers, because the flush looks at every line
  parameter NUMSETS = 2, NUMWAYS = 2,
`else
  parameter NUMSETS = P.DCACHE_WAYSIZEINBYTES*8/P.DCACHE_LINELENINBITS, NUMWAYS = P.DCACHE_NUMWAYS,
`endif
  localparam PA_BITS = P.PA_BITS, LINELEN = P.DCACHE_LINELENINBITS, OFFSETLEN = $clog2(LINELEN/8), SETLEN = $clog2(NUMSETS), SETTOP = OFFSETLEN+SETLEN,
  localparam WORDLEN = 2*P.LLEN, LOGBEATS = $clog2(LINELEN/P.AHBW)
) (
  input logic                 clk, reset,
  // data side
  input logic                 StallM, FlushStageM, SelHPTW, FlushCache, AckM,
  input logic [1:0]           CacheRWM,
  input logic [3:0]           CMOpM,
  input logic [SETTOP-1:0]    NextSetM,
  input logic [PA_BITS-1:0]   PAdrM,
  input logic [WORDLEN/8-1:0] ByteMask,
  input logic [WORDLEN-1:0]   WriteData,
  // instruction side
  input logic                 StallF, FlushStageF, InvalidateCache, InvalidateFlushStage, Fetch, AckF,
  input logic [SETTOP-1:0]    NextSetF,
  input logic [PA_BITS-1:0]   PAdrF,
  // first values
  input logic [PA_BITS-1:3]   AnyTrack,
  input logic [63:0]          AnyProbe
);
  localparam logic [3:0] ACCESS = 0, FETCH = 1, WRITEBACK = 2, WRITE_LINE = 3, ADDRESS_SETUP = 4, FLUSH = 5, FLUSH_WRITEBACK = 6;
  logic               Started = 1'b0, Live = 1'b0;
  logic [1:0]         RstCnt = 2'd0;
  logic [PA_BITS-1:3] Track;
  logic [63:0]        Probe, Mem, Val;
  logic [3:0]         Seen, Now;                          // for each halfword
  logic               CacheStallM, CacheStallF, FenceDone, TrackLine;
  logic [31:0]        InstrF;

  always_ff @(posedge clk) begin
    Started <= 1'b1;
    RstCnt  <= ~reset ? 2'd0 : RstCnt == 2'd3 ? 2'd3 : RstCnt + 2'd1;
    Live    <= reset ? RstCnt >= 2'd2 : Live;
    if (~Started) {Track, Probe} <= {AnyTrack, AnyProbe};
  end

  cache_model #(.P(P), .PA_BITS(PA_BITS), .LINELEN(LINELEN), .NUMSETS(NUMSETS), .OFFSETLEN(OFFSETLEN), .SETLEN(SETLEN),
          .NUMWAYS(NUMWAYS), .LOGBWPL(LOGBEATS), .WORDLEN(WORDLEN), .MUXINTERVAL(P.LLEN), .READ_ONLY_CACHE(0)) dcache(
    .clk, .reset, .Stall(StallM), .SelBusBeat(1'b0), .FlushStage(FlushStageM), .CacheRW(CacheRWM), .FlushCache, .NextSet(NextSetM), .PAdr(PAdrM), .ByteMask,
    .BeatCount('0), .WriteData, .SelHPTW, .CacheStall(CacheStallM), .CacheMiss(), .CacheAccess(), .CacheCommitted(), .CacheBusAdr(),
    .ReadDataWord(), .FetchBuffer('0), .CacheBusRW(), .CacheBusAck(AckM), .InvalidateCache(1'b0), .InvalidateFlushStage(FlushStageM), .CMOpM);
  cache_model #(.P(P), .PA_BITS(PA_BITS), .LINELEN(LINELEN), .NUMSETS(NUMSETS), .OFFSETLEN(OFFSETLEN), .SETLEN(SETLEN),
          .NUMWAYS(NUMWAYS), .LOGBWPL(LOGBEATS), .WORDLEN(32), .MUXINTERVAL(16), .READ_ONLY_CACHE(1)) icache(
    .clk, .reset, .Stall(StallF), .SelBusBeat(1'b0), .FlushStage(FlushStageF), .CacheRW({Fetch, 1'b0}), .FlushCache(1'b0), .NextSet(NextSetF), .PAdr(PAdrF), .ByteMask('0),
    .BeatCount('0), .WriteData('0), .SelHPTW(1'b0), .CacheStall(CacheStallF), .CacheMiss(), .CacheAccess(), .CacheCommitted(), .CacheBusAdr(),
    .ReadDataWord(InstrF), .FetchBuffer('0), .CacheBusRW(), .CacheBusAck(AckF), .InvalidateCache, .InvalidateFlushStage, .CMOpM('0));

  assign Mem       = dcache.Mem;                          // ICACHE_MEM
  assign Val       = dcache.Val;
  assign TrackLine = PAdrF[PA_BITS-1:OFFSETLEN] == Track[PA_BITS-1:OFFSETLEN];
  // NOFLUSH and NOINVAL leave out one half of FENCE.I, to show that the theorem then fails
`ifdef NOFLUSH
  assign FenceDone = InvalidateCache & ~InvalidateFlushStage & ~reset;
`elsif NOINVAL
  assign FenceDone = FlushCache & ~CacheStallM & ~StallM & ~FlushStageM & ~reset;
`else
  assign FenceDone = FlushCache & ~CacheStallM & ~StallM & ~FlushStageM & InvalidateCache & ~InvalidateFlushStage & ~reset;
`endif
  for (genvar j = 0; j < 4; j++) begin : seen
    assign Now[j] = Seen[j] | Val[16*j+:16] == Probe[16*j+:16];
    always_ff @(posedge clk) Seen[j] <= ~(reset | FenceDone) & Now[j];
  end

  logic        WasDirty;                                 // the line was dirty in the last cycle with state ACCESS
  always_ff @(posedge clk) if (dcache.State == ACCESS) WasDirty <= dcache.Dirty & ~FlushStageM;
  logic        Stored, HadCopy;                          // the old value was fetched, then stored over, then FENCE.I
  logic [63:0] OldCopy;

  function automatic logic was_seen(input logic [63:0] value);
    was_seen = 1'b1;
    for (int j = 0; j < 4; j++) if (value[16*j+:16] == Probe[16*j+:16] & ~Now[j]) was_seen = 1'b0;
  endfunction

  for (genvar h = 0; h < 2; h++) begin : half
    logic [OFFSETLEN-1:0] Adr;
    assign Adr = {1'b0, PAdrF[OFFSETLEN-1:1]} + OFFSETLEN'(h);
    always_comb if (Live & ~reset & Fetch & ~CacheStallF & ~FlushStageF & ~InvalidateCache)
      if (TrackLine & Adr[OFFSETLEN-1:2] == {1'b0, Track[OFFSETLEN-1:3]} & InstrF[16*h+:16] == Probe[16*Adr[1:0]+:16])
        thm_fetch: assert (Now[Adr[1:0]]);
  end
  always_comb begin
    if (Live & FenceDone) thm_written: assert (Mem == Val);   // everything stored before FENCE.I is in memory
    // cbo.clean and cbo.flush have written the line back when they finish (promise 5 follows from the model)
    if (Live & ~reset & (CMOpM[1] | CMOpM[2]) & PAdrM[PA_BITS-1:OFFSETLEN] == Track[PA_BITS-1:OFFSETLEN] & ~CacheStallM) begin
      thm_clean: assert (Mem == Val & ~dcache.Dirty);
      cov_clean: cover (WasDirty);
    end
    // invariant
    if (Started) begin
      inv_start: assert (dcache.Started & icache.Started & dcache.Track == Track & icache.Track == Track & dcache.env.Started & icache.env.Started
                         & (Live | RstCnt == 1 | RstCnt == 2) & (RstCnt != 3 | Live)
                         & icache.env.ResetQ == (RstCnt != 0) & dcache.env.ResetQ == (RstCnt != 0)
                         & (RstCnt == 0 | icache.env.ResetQQ == (RstCnt > 1) & (RstCnt == 1 | icache.env.ResetQQQ == (RstCnt > 2))));
      if (RstCnt != 0) inv_reset: assert (dcache.State == ACCESS & icache.State == ACCESS & ~icache.AfterFill & ~dcache.Dirty & ~icache.Present & Seen == 0 & Mem == Val);
    end else inv_first: assert (~Live & RstCnt == 0 & ~dcache.Started & ~icache.Started & ~dcache.env.Started & ~icache.env.Started
                                & ~icache.env.ResetQ & ~icache.env.ResetQQ & ~icache.env.ResetQQQ & ~dcache.env.ResetQ & ~dcache.env.ResetQQ);
    if (Live) begin
      if (~dcache.Dirty) inv_clean: assert (Mem == Val);
      if (dcache.State == ADDRESS_SETUP & FlushCache & ~reset) inv_flushed: assert (~dcache.Dirty);
      if (dcache.State inside {FETCH, WRITEBACK, WRITE_LINE} & ~reset) inv_miss:  assert (~FlushCache & ((|CacheRWM) | (|CMOpM)));
      if (dcache.State inside {FETCH, WRITE_LINE} & ~reset)            inv_fill:  assert (|CacheRWM);
      if (dcache.State == WRITEBACK & ~reset)                          inv_wb:    assert (~CMOpM[0]);
      if (dcache.State inside {FLUSH, FLUSH_WRITEBACK} & ~reset)       inv_flush: assert (FlushCache);
      inv_mem: assert (was_seen(Mem));
      if (icache.Present) inv_copy: assert (was_seen(icache.Val));
      inv_state: assert (icache.State == ACCESS | icache.State == FETCH | icache.State == WRITE_LINE | icache.State == ADDRESS_SETUP);
      inv_after: assert (icache.AfterFill == (icache.State == ADDRESS_SETUP));
      if (icache.State != ACCESS) inv_filled: assert (was_seen(icache.Filled));
    end
    // covers: a store, FENCE.I, and then a fetch that returns the new value, first as a miss and then as a hit
    cov_miss: cover (Live & ~reset & Fetch & ~CacheStallF & ~FlushStageF & TrackLine & PAdrF[OFFSETLEN-1:3] == Track[OFFSETLEN-1:3] & Stored & icache.State == ADDRESS_SETUP);
    cov_hit:  cover (Live & ~reset & Fetch & icache.Hit & ~InvalidateCache & ~CacheStallF & ~FlushStageF & TrackLine & PAdrF[OFFSETLEN-1:3] == Track[OFFSETLEN-1:3] & Stored & icache.State == ACCESS);
  end
  always_ff @(posedge clk) begin
    HadCopy <= Started & ~reset & (HadCopy | icache.Present);
    if (icache.Present & ~HadCopy) OldCopy <= icache.Val;
    Stored  <= Started & ~reset & (Stored | FenceDone & HadCopy & Val[15:0] != OldCopy[15:0] & Val[31:16] != OldCopy[31:16]);
  end
endmodule
