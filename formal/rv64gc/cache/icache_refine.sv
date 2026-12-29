///////////////////////////////////////////
// icache_refine.sv
//
// Purpose: The rv64gc instruction cache with its bus interface returns what memory held since the last invalidation: environment, theorem and invariant
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwfoundation/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// Names: thm_* is the theorem, inv_* the invariant that makes it inductive, cov_* a case that must be reachable.
// Probe is one arbitrary value that never changes.  Seen says that memory has held it at Track since the last invalidation or reset.
// A fetch that returns Probe needs Seen.  Because Probe is arbitrary, every value that a fetch returns was in memory in that time.

`include "config.vh"
import cvw::*;
`include "parameter-defs.vh"

module icache_refine #(
`ifdef SMALL                                             // quick version, to find invariants; only the full size counts
  parameter LINELEN = 256, NUMSETS = 2, NUMWAYS = 2,
`else
  parameter LINELEN = P.ICACHE_LINELENINBITS, NUMSETS = P.ICACHE_WAYSIZEINBYTES*8/P.ICACHE_LINELENINBITS, NUMWAYS = P.ICACHE_NUMWAYS,
`endif
  localparam PA_BITS = P.PA_BITS, OFFSETLEN = $clog2(LINELEN/8), SETLEN = $clog2(NUMSETS), SETTOP = OFFSETLEN+SETLEN,
  localparam BEATS = LINELEN/P.AHBW, LOGBEATS = $clog2(BEATS), WORDLEN = 32
) (
  input logic                clk, reset,
  // from ifu.sv
  input logic                Stall, FlushStage, Cacheable, InvalidateCache, InvalidateFlushStage,
  input logic                Fetch, BusFetch,             // a fetch through the cache, and one past it
  input logic [SETTOP-1:0]   NextSet,
  input logic [PA_BITS-1:0]  PAdr,
  // from the bus
  input logic                HREADY,
  input logic [63:0]         AnyHRDATA,
  input logic [63:0]         AnyMem,                      // the data cache may write any value in any cycle
  // first values
  input logic [PA_BITS-1:3]  AnyTrack,
  input logic [63:0]         AnyProbe
);
  // states of cachefsm and buscachefsm
  localparam logic [3:0] ACCESS = 0, FETCH = 1, WRITEBACK = 2, WRITE_LINE = 3, ADDRESS_SETUP = 4, FLUSH = 5, FLUSH_WRITEBACK = 6;
  localparam logic [2:0] ADR_PHASE = 0, DATA_PHASE = 1, ATOMIC_READ_DATA_PHASE = 2, ATOMIC_PHASE = 3, MEM3 = 4, CACHE_FETCH = 5, CACHE_WRITEBACK = 6;

  ///////////////////////////////////////////
  // The RTL, connected as in ifu.sv
  ///////////////////////////////////////////
  logic                CacheCommitted, CacheStall, CacheMiss, CacheAccess, CacheBusAck, HWRITE, BusStall, BusCommitted;
  logic [WORDLEN-1:0]  ReadDataWord;
  logic [LINELEN-1:0]  FetchBuffer;
  logic [1:0]          CacheRW, BusRW, CacheBusRW, HTRANS;
  logic [PA_BITS-1:0]  CacheBusAdr, HADDR, BusPAdr;
  logic [2:0]          HSIZE, HBURST, Size;
  logic [63:0]         HRDATA, HWDATA;
  logic [7:0]          HWSTRB;
  assign CacheRW = {Fetch, 1'b0};
  assign BusRW   = {BusFetch, 1'b0};
  assign BusPAdr = {PAdr[PA_BITS-1:3], 3'b0};
  assign Size    = 3'd3;

  cache #(.P(P), .PA_BITS(PA_BITS), .LINELEN(LINELEN), .NUMSETS(NUMSETS), .OFFSETLEN(OFFSETLEN), .SETLEN(SETLEN),
          .NUMWAYS(NUMWAYS), .LOGBWPL(LOGBEATS), .WORDLEN(WORDLEN), .MUXINTERVAL(16), .READ_ONLY_CACHE(1)) icache(
    .clk, .reset, .FlushStage, .Stall, .FetchBuffer, .CacheBusAck, .CacheBusAdr, .CacheStall, .CacheBusRW, .ReadDataWord, .SelHPTW('0),
    .CacheMiss, .CacheAccess, .ByteMask('0), .BeatCount('0), .SelBusBeat('0), .WriteData('0), .CacheRW, .FlushCache('0), .NextSet, .PAdr,
    .CacheCommitted, .InvalidateCache, .InvalidateFlushStage, .CMOpM('0));

  ahbcacheinterface #(P, BEATS, LOGBEATS, LINELEN, 1, 1) ahb(
    .HCLK(clk), .HRESETn(~reset), .HRDATA, .Flush(FlushStage), .CacheBusRW, .BusCMOZero(1'b0), .HSIZE, .HBURST, .HTRANS, .HWSTRB,
    .Size, .HADDR, .HREADY, .HWRITE, .CacheBusAdr, .BeatCount(), .Cacheable, .SelBusBeat(), .WriteDataM('0), .BusAtomic('0),
    .CacheBusAck, .HWDATA, .CacheableOrFlushCacheM(1'b0), .CacheReadDataWordM('0), .FetchBuffer, .PAdr(BusPAdr),
    .BusRW, .Stall, .BusStall, .BusCommitted);

  ///////////////////////////////////////////
  // Environment: the requirements of CONTRACT.md
  ///////////////////////////////////////////
  logic Access, CacheRequest;
  assign Access       = Fetch;
  assign CacheRequest = Fetch;
  cache_env #(PA_BITS, OFFSETLEN, SETLEN, WORDLEN, 1) cacheenv(.clk, .reset, .Stall, .FlushStage, .InvalidateFlushStage, .SelHPTW(1'b0),
    .CacheRW, .FlushCache(1'b0), .InvalidateCache, .CMOpM(4'b0), .NextSet, .PAdr, .WriteData('0), .CacheStall, .CacheCommitted,
    .CacheEn(icache.CacheEn), .SelAdrTag(icache.SelAdrTag), .SelFetchBuffer(icache.SelFetchBuffer));
  bus_env #(PA_BITS, 1) busenv(.clk, .reset, .Stall, .Flush(FlushStage), .CacheRequest,
    .BusRW, .BusAtomic(1'b0), .BusCMOZero(1'b0), .Cacheable, .Size, .PAdr(BusPAdr), .BusStall, .BusCommitted, .SelHPTW(1'b0), .CacheHolds(icache.SelFetchBuffer));

  logic       Started = 1'b0, Live = 1'b0;               // Live: the first reset is over, or nearly
  logic [1:0] RstCnt = 2'd0;                              // reset cycles so far, up to 3
  always_ff @(posedge clk) begin
    Started <= 1'b1;
    RstCnt  <= ~reset ? 2'd0 : RstCnt == 2'd3 ? 2'd3 : RstCnt + 2'd1;
    Live    <= reset ? RstCnt >= 2'd2 : Live;
  end

  ///////////////////////////////////////////
  // Tracked doubleword, and the memory on the bus (requirement B1)
  ///////////////////////////////////////////
  logic [PA_BITS-1:3]        Track;
  logic [SETLEN-1:0]         TrackSet;
  logic [PA_BITS-1:SETTOP]   TrackTag;
  logic [LOGBEATS-1:0]       TrackBeat;
  logic [63:0]               Mem, Probe;                  // what the bus memory holds at Track
  logic                      DphRead;                     // the data phase of a read of Track
  logic                      TrackLine, Finished;
  logic [3:0]                Seen;                        // for each halfword
  logic [3:0]                CState;
  logic [2:0]                BState;

  always_ff @(posedge clk) if (~Started) {Track, Probe} <= {AnyTrack, AnyProbe};
  assign {TrackTag, TrackSet, TrackBeat} = Track;
  assign Mem = AnyMem;
  always_ff @(posedge clk)
    if (reset)       DphRead <= 1'b0;
    else if (HREADY) DphRead <= HTRANS[1] & HADDR[PA_BITS-1:3] == Track & ~HWRITE;
  assign HRDATA    = DphRead ? Mem : AnyHRDATA;
  assign CState    = 4'(icache.cachefsm.CurrState);
  assign BState    = 3'(ahb.AHBBuscachefsm.CurrState);
  assign TrackLine = PAdr[PA_BITS-1:OFFSETLEN] == Track[PA_BITS-1:OFFSETLEN];
  assign Finished  = CState == ADDRESS_SETUP;
  for (genvar j = 0; j < 4; j++) begin : seen
    always_ff @(posedge clk)
      if (reset | InvalidateCache & ~InvalidateFlushStage) Seen[j] <= 1'b0;
      else                                                 Seen[j] <= Seen[j] | Mem[16*j+:16] == Probe[16*j+:16];
  end

  ///////////////////////////////////////////
  // Taps: the tracked set in each way
  ///////////////////////////////////////////
  logic [NUMWAYS-1:0]  VAny;                              // the way has a valid line in some set
  logic [NUMWAYS-1:0]  V, H, VRead, ValidWay, Victim, HitWay, FlushWay;
  logic [63:0]         Data [NUMWAYS-1:0];
  logic [63:0]         Fetched;
  logic [SETLEN-1:0]   TagAdr, DataAdr, FlushAdr;
  logic [NUMWAYS-2:0]  LRUSet, CurrLRU;
  logic                SetTrack, InvDelay, ReadSince = 1'b0;
  logic [LOGBEATS-1:0] Beat, BeatCount;
  for (genvar i = 0; i < NUMWAYS; i++) begin : tap
    logic [LINELEN-1:0] Line;
    assign V[i]        = icache.CacheWays[i].ValidBits[TrackSet];
    assign VAny[i]     = |icache.CacheWays[i].ValidBits;
    assign VRead[i]    = icache.CacheWays[i].ValidBits[TagAdr];
    assign H[i]        = V[i] & icache.CacheWays[i].CacheTagMem.Word == TrackTag;
    assign ValidWay[i] = icache.CacheWays[i].ValidWay;
    for (genvar s = 0; s < LINELEN/P.CACHE_SRAMLEN; s++) begin : sram
      assign Line[P.CACHE_SRAMLEN*s+:P.CACHE_SRAMLEN] = icache.CacheWays[i].word[s].wordram.CacheDataMem.Word;
    end
    assign Data[i]     = Line[64*TrackBeat+:64];
  end
  assign TagAdr    = icache.CacheWays[0].CacheTagMem.addrd;
  assign DataAdr   = icache.CacheWays[0].word[0].wordram.CacheDataMem.addrd;
  assign InvDelay  = icache.CacheWays[0].InvalidateCacheDelay;
  assign Victim    = icache.VictimWay;
  assign HitWay    = icache.HitWay;
  assign CurrLRU   = icache.vict.cacheLRU.CurrLRU;
  assign LRUSet    = icache.vict.cacheLRU.LRUMemory[PAdr[SETTOP-1:OFFSETLEN]];
  assign Fetched   = FetchBuffer[64*TrackBeat+:64];
  assign SetTrack  = PAdr[SETTOP-1:OFFSETLEN] == TrackSet;
  assign Beat      = ahb.BeatCountDelayed;
  assign BeatCount = ahb.BeatCount;
  always_ff @(posedge clk) ReadSince <= ~reset & (ReadSince | icache.CacheEn);

  // for bus_props.svh, which both caches use: this cache never writes or flushes
  localparam WBTIME = 0;
  logic        FlushCache, BusCMOZero;
  logic [63:0] BusCacheData, BusWriteData;
  assign {FlushCache, BusCMOZero, BusCacheData, BusWriteData, FlushAdr} = '0;
  assign FlushWay = NUMWAYS'(1);

  ///////////////////////////////////////////
  // Theorem
  ///////////////////////////////////////////
  logic Good [NUMWAYS-1:0];                               // the copy in this way was in memory since the last invalidation
  logic GoodBuf;
  function automatic logic was_seen(input logic [63:0] value);
    was_seen = 1'b1;
    for (int j = 0; j < 4; j++) if (value[16*j+:16] == Probe[16*j+:16] & ~Seen[j]) was_seen = 1'b0;
  endfunction
  for (genvar i = 0; i < NUMWAYS; i++) assign Good[i] = was_seen(Data[i]);
  assign GoodBuf = was_seen(Fetched);
  for (genvar h = 0; h < 2; h++) begin : half
    logic [OFFSETLEN-1:0] Adr;                            // halfword in the line; the top bit is set beyond its end
    assign Adr = {1'b0, PAdr[OFFSETLEN-1:1]} + OFFSETLEN'(h);
    always_comb if (Live & ~reset & Fetch & ~CacheStall & ~FlushStage & ~InvalidateCache) begin
      if (TrackLine & Adr[OFFSETLEN-1:2] == {1'b0, TrackBeat} & ReadDataWord[16*h+:16] == Probe[16*Adr[1:0]+:16])
                              thm_fetch:  assert (Seen[Adr[1:0]]);
      if (Adr[OFFSETLEN-1])   thm_beyond: assert (ReadDataWord[16*h+:16] == 0);
    end
  end
  always_comb if (Live & ~reset) begin
    thm_readonly: assert (~HWRITE);
    if (InvDelay & Fetch) thm_dropped: assert (HitWay == 0);
  end

  ///////////////////////////////////////////
  // Invariant
  ///////////////////////////////////////////
  always_comb begin
    if (Started) begin
      inv_rst1: assert (cacheenv.ResetQ == (RstCnt != 0) & (RstCnt == 0 | cacheenv.ResetQQ == (RstCnt > 1) & (RstCnt == 1 | cacheenv.ResetQQQ == (RstCnt > 2)))
                        & icache.cachefsm.resetDelay == cacheenv.ResetQ & busenv.ResetQ == cacheenv.ResetQ);
      inv_rst2: assert (cacheenv.Started & busenv.Started & (Live | RstCnt == 1 | RstCnt == 2) & (RstCnt != 3 | Live));
    end else inv_rst0: assert (~Live & RstCnt == 0 & ~ReadSince & ~cacheenv.Started & ~busenv.Started & ~cacheenv.ResetQ & ~cacheenv.ResetQQ & ~cacheenv.ResetQQQ & ~busenv.ResetQ);
    if (Started & RstCnt != 0) inv_rst3: assert (CState == ACCESS & BState == ADR_PHASE & Beat == 0 & BeatCount == 0 & ~DphRead & ~ReadSince & ~busenv.Busy);
    if (Started & RstCnt > 1)  inv_rst4: assert (VAny == 0);
    if (Started & RstCnt > 2)  inv_rst5: assert (ValidWay == 0);
  end
  for (genvar i = 0; i < NUMWAYS; i++) begin : ways
    always_comb if (Live) begin
      if (H[i])                                            inv_data:     assert (Good[i]);
      // what is read from the arrays is what they hold
      if (~InvDelay & CState != ADDRESS_SETUP)             inv_read:     assert (ValidWay[i] == VRead[i]);
    end
  end
  always_comb if (Live) begin
    inv_oneway: assert ((H & (H - 1'b1)) == 0);
    inv_readset: assert (TagAdr == cacheenv.SetRead & DataAdr == cacheenv.SetRead);
    if ((CState == FETCH | CState == WRITE_LINE) & ~reset) begin
      inv_missadr: assert (Fetch & TagAdr == PAdr[SETTOP-1:OFFSETLEN] & CurrLRU == LRUSet & ~InvDelay);
      if (TrackLine) inv_miss: assert (H == 0);
    end
    if (CState == FETCH | CState == WRITE_LINE | CState == ADDRESS_SETUP) inv_fillline: assert (~Fetch | reset | FlushStage | cacheenv.FillLine == PAdr[PA_BITS-1:OFFSETLEN]);
    if (cacheenv.FillLine == Track[PA_BITS-1:OFFSETLEN] & (CState == WRITE_LINE | CState == ADDRESS_SETUP)) inv_fill: assert (GoodBuf);
    // cache and bus state machines
    inv_state: assert (CState == ACCESS | CState == FETCH | CState == WRITE_LINE | CState == ADDRESS_SETUP);
    if (CState == FETCH)                 inv_busfetch: assert (BState == ADR_PHASE | BState == CACHE_FETCH);
    else if (CState == WRITE_LINE)       inv_busidle:  assert (BState == ADR_PHASE);
    else                                 inv_busunc:   assert (BState == ADR_PHASE | BState == DATA_PHASE | BState == MEM3);
    if (BState == CACHE_FETCH)           inv_beat:     assert (BeatCount == LOGBEATS'(Beat + 1'b1));
    else                                 inv_nobeat:   assert (BeatCount == 0 & Beat == 0);
    if (BState == DATA_PHASE & ~reset)   inv_uncached: assert (busenv.Uncached);
    if (~reset)                          inv_waiting:  assert (busenv.Waiting == (BState == MEM3) & (~busenv.Busy | busenv.Uncached | BState == MEM3));
    if (InvDelay)                        inv_dropped:  assert (VAny == 0 & (cacheenv.InvFirst | ValidWay == 0));
    if (RstCnt == 0)                     inv_invq:     assert (cacheenv.InvQ == InvDelay & (InvDelay | ~cacheenv.InvFirst));
    if (CState == FETCH & BState == CACHE_FETCH & ~reset & TrackLine) begin
      inv_fetchbeat: assert (DphRead == (Beat == TrackBeat));
      if (Beat > TrackBeat)              inv_fetched:  assert (GoodBuf);
    end
  end
`include "bus_props.svh"
  always_comb if (Live & busenv.Waiting & ~reset) inv_finadr: assert (UncAdr == busenv.FinAdr & FetchBuffer[63:0] == BusWord);
`include "icache_model.svh"

  ///////////////////////////////////////////
  // Covers
  ///////////////////////////////////////////
  logic SawInval, SawFill, Hold;                          // the tracked line was filled, and then invalidated
  logic [63:0] FillVal;
  always_ff @(posedge clk) begin
    SawFill  <= Started & ~reset & (SawFill | CState == WRITE_LINE & TrackLine);
    SawInval <= Started & ~reset & (SawInval | SawFill & InvalidateCache & ~InvalidateFlushStage);
    if (CState == WRITE_LINE & TrackLine & ~SawInval) FillVal <= Fetched;
    Hold     <= Fetch & ~CacheStall & Stall & ~FlushStage & ~reset & TrackLine & CState == ACCESS;
  end
  always_comb if (Live & ~reset) begin
    cov_hit:      cover (Fetch & ~CacheStall & ~FlushStage & ~InvalidateCache & HitWay != 0 & TrackLine & CState == ACCESS & PAdr[OFFSETLEN-1:3] == TrackBeat & Mem != Fetched);
    cov_waithit:  cover (Fetch & ~CacheStall & ~FlushStage & ~InvalidateCache & HitWay != 0 & TrackLine & Hold & ~Stall);
    cov_miss:     cover (Fetch & ~CacheStall & ~FlushStage & TrackLine & Finished & ~Stall);
    cov_refill:   cover (Fetch & ~CacheStall & ~FlushStage & TrackLine & Finished & SawInval & Fetched != FillVal);
    cov_evict:    cover (CState == WRITE_LINE & SetTrack & |(Victim & H) & ~TrackLine);
    cov_invgone:  cover (InvalidateCache & InvalidateFlushStage & H != 0);          // a trap takes FENCE.I away
    cov_flushed:  cover (Fetch & FlushStage & ~InvalidateCache & TrackLine & HitWay != 0);
    cov_unc:      cover (BState == MEM3 & BusRW[1] & Stall);
    cov_worst:    cover (Fetch & CacheStall & Age == 16'(BEATS + 1));                                // the time limit is reached
    cov_nextline: cover (Fetch & ~CacheStall & ~FlushStage & PAdr[OFFSETLEN-1:1] == '1 & HitWay != 0);
  end
endmodule
