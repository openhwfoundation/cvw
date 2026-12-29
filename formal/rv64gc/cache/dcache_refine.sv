///////////////////////////////////////////
// dcache_refine.sv
//
// Purpose: The rv64gc data cache with its bus interface behaves as plain memory: environment, theorem and inductive invariant
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwfoundation/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// Names: thm_* is the theorem, inv_* the invariant that makes it inductive, cov_* a case that must be reachable.

`include "config.vh"
import cvw::*;
`include "parameter-defs.vh"

module dcache_refine #(
`ifdef SMALL                                             // quick version, to find invariants; only the full size counts
  parameter LINELEN = 256, NUMSETS = 2, NUMWAYS = 2,
`else
  parameter LINELEN = P.DCACHE_LINELENINBITS, NUMSETS = P.DCACHE_WAYSIZEINBYTES*8/P.DCACHE_LINELENINBITS, NUMWAYS = P.DCACHE_NUMWAYS,
`endif
  localparam PA_BITS = P.PA_BITS, OFFSETLEN = $clog2(LINELEN/8), SETLEN = $clog2(NUMSETS), SETTOP = OFFSETLEN+SETLEN,
  localparam BEATS = LINELEN/P.AHBW, LOGBEATS = $clog2(BEATS), WORDLEN = 2*P.LLEN
) (
  input logic                clk, reset,
  // from lsu.sv
  input logic                Stall, BusStageStall, FlushStage, SelHPTW, FlushCache, Cacheable, BusAtomic, BusCMOZero,
  input logic [1:0]          CacheRW, BusRW,
  input logic [3:0]          CMOpM,
  input logic [SETTOP-1:0]   NextSet,
  input logic [PA_BITS-1:0]  PAdr,
  input logic [WORDLEN/8-1:0] ByteMask,
  input logic [WORDLEN-1:0]  WriteData,
  input logic [P.LLEN-1:0]   BusWriteData,
  input logic [2:0]          Size,
  // from the bus
  input logic                HREADY,
  input logic [63:0]         AnyHRDATA,
  // first values
  input logic [PA_BITS-1:3]  AnyTrack,
  input logic [63:0]         AnyMem
);
  // states of cachefsm and buscachefsm
  localparam logic [3:0] ACCESS = 0, FETCH = 1, WRITEBACK = 2, WRITE_LINE = 3, ADDRESS_SETUP = 4, FLUSH = 5, FLUSH_WRITEBACK = 6;
  localparam logic [2:0] ADR_PHASE = 0, DATA_PHASE = 1, ATOMIC_READ_DATA_PHASE = 2, ATOMIC_PHASE = 3, MEM3 = 4, CACHE_FETCH = 5, CACHE_WRITEBACK = 6;

  ///////////////////////////////////////////
  // The RTL, connected as in lsu.sv
  ///////////////////////////////////////////
  logic                CacheCommitted, CacheStall, CacheMiss, CacheAccess, CacheBusAck, SelBusBeat, HWRITE, BusStall, BusCommitted;
  logic [WORDLEN-1:0]  ReadDataWord;
  logic [LINELEN-1:0]  FetchBuffer;
  logic [LOGBEATS-1:0] BeatCount;
  logic [1:0]          CacheBusRW, HTRANS;
  logic [PA_BITS-1:0]  CacheBusAdr, HADDR;
  logic [2:0]          HSIZE, HBURST;
  logic [63:0]         HRDATA, HWDATA;
  logic [7:0]          HWSTRB;

  cache #(.P(P), .PA_BITS(PA_BITS), .LINELEN(LINELEN), .NUMSETS(NUMSETS), .OFFSETLEN(OFFSETLEN), .SETLEN(SETLEN),
          .NUMWAYS(NUMWAYS), .LOGBWPL(LOGBEATS), .WORDLEN(WORDLEN), .MUXINTERVAL(P.LLEN), .READ_ONLY_CACHE(0)) dcache(
    .clk, .reset, .Stall, .SelBusBeat, .FlushStage, .CacheRW, .FlushCache, .NextSet, .PAdr, .ByteMask, .BeatCount, .WriteData, .SelHPTW,
    .CacheStall, .CacheMiss, .CacheAccess, .CacheCommitted, .CacheBusAdr, .ReadDataWord, .FetchBuffer, .CacheBusRW, .CacheBusAck,
    .InvalidateCache(1'b0), .InvalidateFlushStage(FlushStage), .CMOpM);

  ahbcacheinterface #(.P(P), .BEATSPERLINE(BEATS), .AHBWLOGBWPL(LOGBEATS), .LINELEN(LINELEN), .LLENPOVERAHBW(1), .READ_ONLY_CACHE(0)) ahb(
    .HCLK(clk), .HRESETn(~reset), .Flush(FlushStage), .HRDATA, .HWDATA, .HWSTRB, .HSIZE, .HBURST, .HTRANS, .HWRITE, .HREADY,
    .BeatCount, .SelBusBeat, .CacheReadDataWordM(ReadDataWord[P.LLEN-1:0]), .WriteDataM(BusWriteData),
    .Size, .HADDR, .CacheBusAdr, .CacheBusRW, .BusAtomic, .BusCMOZero, .CacheableOrFlushCacheM(Cacheable),
    .CacheBusAck, .FetchBuffer, .PAdr, .Cacheable, .BusRW, .Stall(BusStageStall), .BusStall, .BusCommitted);

  ///////////////////////////////////////////
  // Environment: the requirements of CONTRACT.md
  ///////////////////////////////////////////
  logic       Access, CacheRequest;
  localparam WBTIME = BEATS;                              // for bus_props.svh: a miss may have to write a line back first
  logic [PA_BITS-1:0] BusPAdr;                            // address of an uncached access
  logic [63:0]        BusCacheData;                       // what the cache gives the bus
  assign BusPAdr = PAdr;
  assign BusCacheData = ReadDataWord[63:0];
  assign CacheRequest = Access | FlushCache;
  cache_env #(PA_BITS, OFFSETLEN, SETLEN, WORDLEN, 0) cacheenv(.clk, .reset, .Stall, .FlushStage, .InvalidateFlushStage(FlushStage), .SelHPTW,
    .CacheRW, .FlushCache, .InvalidateCache(1'b0), .CMOpM, .NextSet, .PAdr, .WriteData, .CacheStall, .CacheCommitted,
    .CacheEn(dcache.CacheEn), .SelAdrTag(dcache.SelAdrTag), .SelFetchBuffer(dcache.SelFetchBuffer));
  bus_env #(PA_BITS, 0) busenv(.clk, .reset, .Stall(BusStageStall), .Flush(FlushStage), .CacheRequest,
    .BusRW, .BusAtomic, .BusCMOZero, .Cacheable, .Size, .PAdr, .BusStall, .BusCommitted, .SelHPTW, .CacheHolds(1'b0));

  logic       Started = 1'b0, Live = 1'b0;               // Live: the first reset is over, or nearly
  logic [1:0] RstCnt = 2'd0;                              // reset cycles so far, up to 2
  logic       ReadSince = 1'b0;                           // the arrays have been read since reset
  assign Access = (|CacheRW) | (|CMOpM);
  always_ff @(posedge clk) begin
    Started <= 1'b1;
    RstCnt  <= ~reset ? 2'd0 : RstCnt == 2'd2 ? 2'd2 : RstCnt + 2'd1;
    Live    <= reset ? RstCnt >= 2'd1 : Live;
    ReadSince <= ~reset & (ReadSince | dcache.CacheEn);
  end

  ///////////////////////////////////////////
  // Tracked doubleword, and the memory on the bus (requirement B1)
  ///////////////////////////////////////////
  logic [PA_BITS-1:3]        Track;
  logic [SETLEN-1:0]         TrackSet;
  logic [PA_BITS-1:SETTOP]   TrackTag;
  logic [LOGBEATS-1:0]       TrackBeat;
  logic [63:0]               Mem;                         // what the bus memory holds at Track
  logic                      DphRead, DphWrite;           // the data phase of a transfer at Track

  always_ff @(posedge clk) if (~Started) Track <= AnyTrack;
  assign {TrackTag, TrackSet, TrackBeat} = Track;
  always_ff @(posedge clk)
    if (reset)       {DphRead, DphWrite} <= 2'b00;
    else if (HREADY) {DphRead, DphWrite} <= {2{HTRANS[1] & HADDR[PA_BITS-1:3] == Track}} & {~HWRITE, HWRITE};
  assign HRDATA = DphRead ? Mem : AnyHRDATA;
  for (genvar b = 0; b < 8; b++) begin : membytes
    always_ff @(posedge clk)
      if (~Started)                               Mem[8*b+:8] <= AnyMem[8*b+:8];
      else if (HREADY & DphWrite & HWSTRB[b] & ~reset) Mem[8*b+:8] <= HWDATA[8*b+:8];
  end

  // The theorem stops when the program stores to the tracked doubleword uncached (a Svpbmt alias of cacheable memory).
  logic Alias = 1'b0, AliasNow;
  assign AliasNow = HTRANS[1] & HWRITE & ~Cacheable & HADDR[PA_BITS-1:3] == Track & ~reset;
  always_ff @(posedge clk) Alias <= Started & ~reset & (Alias | AliasNow);

  ///////////////////////////////////////////
  // Specification: a plain memory
  ///////////////////////////////////////////
  logic [63:0] Val, ValOld;                               // current value, and the value before the last store
  logic        TrackLine, Finished;
  logic        StoreNow, ZeroNow, InvalNow;               // when each operation takes effect
  logic [7:0]  Mask;
  logic [63:0] NewData;
  logic [3:0]  CState;
  logic [2:0]  BState;

  assign CState    = 4'(dcache.cachefsm.CurrState);
  assign BState    = 3'(ahb.AHBBuscachefsm.CurrState);
  assign TrackLine = PAdr[PA_BITS-1:OFFSETLEN] == Track[PA_BITS-1:OFFSETLEN];
  assign Finished  = CacheCommitted & ~CacheStall;        // the request has been done and waits for Stall
  assign StoreNow  = CacheRW[0] & ~FlushStage & ~reset & TrackLine & (CacheMiss | ~CacheStall & ~Stall & ~CacheCommitted);
  assign ZeroNow   = CMOpM[3] & dcache.SetValid & ~FlushStage & ~reset & TrackLine;
  assign InvalNow  = CMOpM[0] & CState == ACCESS & ~FlushStage & ~reset & TrackLine;
  always_comb begin
    {Mask, NewData} = '0;
    NewData = WriteData[64*(TrackBeat % (WORDLEN/64))+:64];                        // the data comes in lanes, like on a bus
    for (int w = 0; w < WORDLEN/64; w++)
      if ({1'b0, PAdr[OFFSETLEN-1:3]} + (LOGBEATS+1)'(w) == {1'b0, TrackBeat}) Mask = ByteMask[8*w+:8];
  end
  always_ff @(posedge clk) begin
    if (~Started)      Val <= AnyMem;
    else if (reset | InvalNow) Val <= Mem;
    else if (ZeroNow)  Val <= '0;
    else if (StoreNow) for (int b = 0; b < 8; b++) if (Mask[b]) Val[8*b+:8] <= NewData[8*b+:8];
    if (~Finished)     ValOld <= Val;
  end

  ///////////////////////////////////////////
  // Taps: the tracked set in each way
  ///////////////////////////////////////////
  logic [NUMWAYS-1:0]  V, D, H, ValidWay, DirtyWay, Victim, HitWay, FlushWay, TagAtTrack;
  logic [63:0]         Data [NUMWAYS-1:0];
  logic [SETLEN-1:0]   TagAdr, DataAdr, FlushAdr;
  logic [NUMWAYS-2:0]  LRUSet, CurrLRU;                  // the replacement bits of the request's set, in the memory and as read
  logic [NUMWAYS-1:0]  VRead, DRead;                     // valid and dirty bits of the set that was read last
  logic [PA_BITS-1:SETTOP] ReadTag [NUMWAYS-1:0];
  for (genvar i = 0; i < NUMWAYS; i++) begin : tap
    logic [LINELEN-1:0] Line;
    assign V[i]          = dcache.CacheWays[i].ValidBits[TrackSet];
    assign D[i]          = dcache.CacheWays[i].DirtyBits[TrackSet];
    assign TagAtTrack[i] = dcache.CacheWays[i].CacheTagMem.Word == TrackTag;
    assign VRead[i]      = dcache.CacheWays[i].ValidBits[TagAdr];
    assign DRead[i]      = dcache.CacheWays[i].DirtyBits[TagAdr];
    assign H[i]          = V[i] & TagAtTrack[i];          // this way holds the tracked line
    assign ReadTag[i]    = dcache.CacheWays[i].ReadTag;
    assign ValidWay[i]   = dcache.CacheWays[i].ValidWay;
    assign DirtyWay[i]   = dcache.CacheWays[i].Dirty;
    for (genvar s = 0; s < LINELEN/P.CACHE_SRAMLEN; s++) begin : sram
      assign Line[P.CACHE_SRAMLEN*s+:P.CACHE_SRAMLEN] = dcache.CacheWays[i].word[s].wordram.CacheDataMem.Word;
    end
    assign Data[i]       = Line[64*TrackBeat+:64];
  end
  assign TagAdr   = dcache.CacheWays[0].CacheTagMem.addrd;
  assign DataAdr  = dcache.CacheWays[0].word[0].wordram.CacheDataMem.addrd;
  assign Victim   = dcache.VictimWay;
  assign HitWay   = dcache.HitWay;
  assign FlushWay = dcache.FlushWay;
  assign FlushAdr = dcache.flushlogic.NextFlushAdr;
  assign CurrLRU  = dcache.vict.cacheLRU.CurrLRU;
  assign LRUSet   = dcache.vict.cacheLRU.LRUMemory[PAdr[SETTOP-1:OFFSETLEN]];
`include "dcache_props.svh"
`include "bus_props.svh"
`include "dcache_model.svh"

  ///////////////////////////////////////////
  // Covers: the cases that the theorem is about are reached from reset
  ///////////////////////////////////////////
  logic [63:0] FirstMem;
  logic        SawStore, SawEvict, SawFlushWb, SawClean, WaitHit, Ran, Known;
  assign Known = CacheRW[1] & TrackLine & PAdr[OFFSETLEN-1:3] == TrackBeat & ~CacheStall & ~FlushStage;   // a load of Track finishes
  always_ff @(posedge clk) begin
    if (~Started) FirstMem <= AnyMem;
    SawStore   <= Started & ~reset & (SawStore | StoreNow & Mask != 0 & Mask != '1);
    SawEvict   <= Started & ~reset & (SawEvict | CState == WRITEBACK & ~CleanOp & WbTrack & CacheBusAck);
    SawFlushWb <= Started & ~reset & (SawFlushWb | CState == FLUSH_WRITEBACK & WbTrack & CacheBusAck);
    SawClean   <= Started & ~reset & (SawClean & CleanOp | CState == WRITEBACK & CleanOp & WbTrack & CacheBusAck);
    WaitHit    <= Known & ~Finished & Stall & ~reset;
    Ran        <= Started & (Ran | SawStore);
  end
  always_comb if (G & ~reset) begin
    cov_setbad:    cover (cacheenv.SetBad & cacheenv.SelHPTWQ & CState == ACCESS & CacheRW[0] & HitWay != 0);   // flushed, with a false hit after a walk
    cov_loadhit:   cover (Known & ~Finished & SawStore & Val != Mem);
    cov_waithit:   cover (Known & ~Finished & WaitHit & ~Stall);
    cov_loadmiss:  cover (Known & Finished & ~SawStore);
    cov_reload:    cover (Known & Finished & SawEvict & SawStore & Val != FirstMem);        // stored, evicted, fetched again
    cov_upper:     cover (CacheRW[1] & ~CacheStall & TrackLine & PAdr[OFFSETLEN-1:3] + 1'b1 == TrackBeat & TrackBeat != 0 & Val != FirstMem);
    cov_amomiss:   cover (CacheMiss & CacheRW == 2'b11 & TrackLine & Mask != 0);
    cov_zero:      cover (Finished & CMOpM[3] & TrackLine & FirstMem != 0);
    cov_zerowb:    cover (CMOpM[3] & CState == WRITEBACK & CacheBusAck & WbTrack & Val != FirstMem);  // evicts Track to zero another line
    cov_clean:     cover (Finished & CMOpM[1] & SawClean & Mem != FirstMem);
    cov_cboflush:  cover (Finished & CMOpM[2] & SawClean & Mem != FirstMem);
    cov_inval:     cover (InvalNow & Val != Mem);
    cov_flushed:   cover (CacheRW[0] & FlushStage & TrackLine & HitWay != 0 & Mask != 0 & SawStore & ~Stall);
    cov_fencei:    cover (Finished & FlushCache & SawFlushWb & Mem != FirstMem);
    cov_slowbus:   cover (DphWrite & ~HREADY & DphWaitQ);
    cov_rereset:   cover (Ran & Known & Finished);
    cov_unc_load:  cover (UncDone & BusRW == 2'b10 & BusStageStall);
    cov_unc_store: cover (UncDone & BusRW == 2'b01 & Size == 1);
    cov_unc_amo:   cover (UncDone & BusRW == 2'b11);
    cov_unc_zero:  cover (UncDone & BusCMOZero);
    cov_walk:      cover (UncDone & Cacheable & SelHPTW & CState == ACCESS & TrackLine & HitWay == 0 & |ValidWay & BusWord != 0);   // U1's exception
    cov_never:     cover (WalkRead & CState == ACCESS & TrackLine & ~Held & |ValidWay);
    cov_walkfault: cover (busenv.Uncached & Cacheable & BusRW == 2'b01);                                  // its other exception
    cov_worst:     cover (Access & CacheStall & Age == 16'(2*BEATS + 2));                   // the time limit is reached
  end
`ifdef GUIDE
  // only to find cov_fencei at full size quickly: no waits, one cbo.zero, then the flush
  logic [2:0] Step = '0;
  always_ff @(posedge clk) Step <= Step == 7 ? 3'd7 : Step + 1'b1;
  always_comb begin
    assume (HREADY & ~FlushStage & ~SelHPTW & ~Stall & BusRW == 0 & ~BusCMOZero & CacheRW == 0);
    assume (reset == (Step < 2));
    assume (FlushCache == (Step == 7));
    assume (Track[SETTOP-1:OFFSETLEN] <= 1 | ~Started);
  end
`endif
endmodule
