///////////////////////////////////////////
// cache_model.sv
//
// Purpose: Takes the place of src/cache/cache.sv: tracks one doubleword of memory, and the rest of the cache is arbitrary
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwfoundation/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// CONTRACT.md describes this model.  It keeps the real cachefsm.sv, so that all timing is the RTL's, and replaces the
// tag, data, valid, dirty and LRU arrays and their multiplexers.  Every input of the state machine that depends on
// those arrays (hit, dirty) is a free choice.  Keep the real ahbcacheinterface.sv and buscachefsm.sv behind it.
//
// Optional macros connect the free inputs of the model to signals of the proof that uses it:
//   CACHE_TRACK        the tracked doubleword address, [PA_BITS-1:3], constant after the first cycle
//   ICACHE_MEM         what the bus memory holds there, for the instruction cache (normally Mem of the data cache)

module cache import cvw::*; #(parameter cvw_t P,
                              parameter PA_BITS, LINELEN, NUMSETS, OFFSETLEN, SETLEN, NUMWAYS, LOGBWPL, WORDLEN, MUXINTERVAL, READ_ONLY_CACHE) (
  input  logic                   clk,
  input  logic                   reset,
  input  logic                   Stall,
  input  logic                   FlushStage,
  input  logic                   InvalidateFlushStage,
  input  logic [1:0]             CacheRW,
  input  logic                   FlushCache,
  input  logic                   InvalidateCache,
  input  logic [3:0]             CMOpM,
  input  logic [OFFSETLEN+SETLEN-1:0] NextSet,
  input  logic [PA_BITS-1:0]     PAdr,
  input  logic [(WORDLEN-1)/8:0] ByteMask,
  input  logic [WORDLEN-1:0]     WriteData,
  output logic                   CacheCommitted,
  output logic                   CacheStall,
  output logic [WORDLEN-1:0]     ReadDataWord,
  output logic                   CacheMiss,
  output logic                   CacheAccess,
  input  logic                   SelHPTW,
  input  logic                   CacheBusAck,
  input  logic                   SelBusBeat,
  input  logic [LOGBWPL-1:0]     BeatCount,
  input  logic [LINELEN-1:0]     FetchBuffer,
  output logic [1:0]             CacheBusRW,
  output logic [PA_BITS-1:0]     CacheBusAdr
);
  localparam logic [3:0] ACCESS = 0, FETCH = 1, WRITEBACK = 2, WRITE_LINE = 3, ADDRESS_SETUP = 4, FLUSH = 5, FLUSH_WRITEBACK = 6; // cachefsm states
  localparam HALVES = WORDLEN/16;                                 // halfwords in ReadDataWord
  localparam LINEHALFBITS = OFFSETLEN - 1;                        // address bits of a halfword in a line

  ///////////////////////////////////////////
  // Free choices, new in every cycle
  ///////////////////////////////////////////
  logic                        AnyHit;                            // the request hits
  logic                        AnyDirty;                          // the line that has to go is dirty
  logic                        AnyEvict;                          // the tracked doubleword has reached the bus memory
  logic                        AnySample;                         // the bus returns the tracked doubleword in this cycle
  logic [PA_BITS-1:OFFSETLEN]  AnyLine, AnyBusLine;               // address of the line that is written back, or of nothing
  logic [WORDLEN-1:0]          AnyData;                           // read data that is not known
  logic [63:0]                 AnyMem;
`ifdef CACHE_WITNESS                                              // only for the proof that the model allows what the RTL does
  `include "cache_witness.svh"
`else
  any #(4)                          anybits({AnyHit, AnyDirty, AnyEvict, AnySample});
  any #(2*(PA_BITS-OFFSETLEN))      anylines({AnyLine, AnyBusLine});
  any #(WORDLEN)                    anydata(AnyData);
  any #(64)                         anymem(AnyMem);
`endif

  ///////////////////////////////////////////
  // State for the tracked doubleword
  ///////////////////////////////////////////
  logic                        Started = 1'b0;
  logic [PA_BITS-1:3]          Track;                             // its address
  logic [63:0]                 Val;                               // D$: its current value.  I$: the copy in the cache
  logic [63:0]                 Mem;                               // D$: what the bus memory holds.  I$: input
  logic                        Dirty;                             // D$: Mem may be older than Val
  logic                        Present;                           // I$: the cache may hold a copy
  logic [63:0]                 Filled;                            // D$: Val before the last fill.  I$: value that the fill brought
  logic                        AfterFill;                         // ADDRESS_SETUP after a fill: the read data is Filled

  logic [3:0]                  State;
  logic                        TrackLine;                         // the request is for the tracked line
  logic                        Hit, LineDirty, HitLineDirty, HitHeld, DirtyHit;
  logic                        FlushLast;
  logic [$clog2(NUMSETS*NUMWAYS)-1:0] FlushCount;
  logic [PA_BITS-1:OFFSETLEN]  WbLine, WbLineQ;
  logic                        SelAdrData, SelAdrTag, SelVictim, ClearDirty, SetDirty, SetValid, ClearValid, SelWriteback;
  logic                        FlushAdrCntEn, FlushWayCntEn, FlushCntRst, SelFetchBuffer, CacheEn, LRUWriteEn;

`ifdef CACHE_TRACK
  assign Track = `CACHE_TRACK;
`else
  logic [PA_BITS-1:3]          AnyTrack;
  any #(PA_BITS-3)             anytrack(AnyTrack);
  always_ff @(posedge clk) if (~Started) Track <= AnyTrack;
`endif
  always_ff @(posedge clk) Started <= 1'b1;

  assign TrackLine = PAdr[PA_BITS-1:OFFSETLEN] == Track[PA_BITS-1:OFFSETLEN];

  ///////////////////////////////////////////
  // The RTL's state machine, with free hit and dirty inputs
  ///////////////////////////////////////////
  // A hit that waits for Stall stays a hit.  The instruction cache hits the tracked line only if it has a copy, and never in
  // the first cycle after reset.  With FlushStage = 1 it may have read another set, so anything may hit.
  always_ff @(posedge clk) HitHeld <= ~reset & State == ACCESS & |CacheRW & Hit & Stall & ~FlushStage & ~InvalidateCache;
  // The tracked line is in the data cache, and dirty there, when Mem may be old: every request for it hits
  assign DirtyHit     = READ_ONLY_CACHE == 0 & ~env.SetBad & State == ACCESS & TrackLine & Dirty & ((|CacheRW) | (|CMOpM));
  assign Hit          = (HitHeld | AnyHit | DirtyHit) & ~(READ_ONLY_CACHE == 1 & (cachefsm.resetDelay | TrackLine & ~Present & ~FlushStage));
  // the tracked line is written back only if a store or cbo.zero has changed it, and cbo.clean and cbo.flush do so then
  assign LineDirty    = AnyDirty;
  assign HitLineDirty = AnyDirty & ~(TrackLine & ~Dirty) | DirtyHit;
  // a whole-cache flush looks at every line once
  assign FlushLast = &FlushCount;
  always_ff @(posedge clk)
    if (reset | FlushCntRst) FlushCount <= '0;
    else if (FlushWayCntEn)  FlushCount <= FlushCount + 1'b1;

  cachefsm #(READ_ONLY_CACHE) cachefsm(.clk, .reset, .CacheBusRW, .CacheBusAck,
    .FlushStage, .InvalidateFlushStage, .CacheRW, .Stall,
    .Hit, .LineDirty, .HitLineDirty, .CacheStall, .CacheCommitted,
    .CacheMiss, .CacheAccess, .SelAdrData, .SelAdrTag, .SelVictim,
    .ClearDirty, .SetDirty, .SetValid, .ClearValid, .SelWriteback,
    .FlushAdrCntEn, .FlushWayCntEn, .FlushCntRst,
    .FlushAdrFlag(FlushLast), .FlushWayFlag(FlushLast), .FlushCache, .SelFetchBuffer,
    .InvalidateCache, .CMOpM, .CacheEn, .LRUWriteEn);
  assign State = 4'(cachefsm.CurrState);

  ///////////////////////////////////////////
  // Bus address
  ///////////////////////////////////////////
  // The line written back is chosen when the victim is, and stays during the burst.
  always_ff @(posedge clk) WbLineQ <= WbLine;
  always_comb
    if (State == WRITEBACK | State == FLUSH_WRITEBACK)              WbLine = WbLineQ;
    else if (CMOpM[CMO_CLEAN] | CMOpM[CMO_FLUSH])                   WbLine = PAdr[PA_BITS-1:OFFSETLEN];
    else if (AnyLine == Track[PA_BITS-1:OFFSETLEN] & ~Dirty)        WbLine = ~AnyLine;
    else                                                            WbLine = AnyLine;
  assign CacheBusAdr = {READ_ONLY_CACHE == 0 & env.SetBad ? AnyBusLine : CacheBusRW[0] ? WbLine : CacheBusRW[1] ? PAdr[PA_BITS-1:OFFSETLEN] : AnyBusLine, {OFFSETLEN{1'b0}}};

  ///////////////////////////////////////////
  // Read data
  ///////////////////////////////////////////
  // Known in every cycle in which a read is not stalled, and in WRITE_LINE, where an AMO computes its store data.
  logic              ReadKnown;
  // A walk that reads the output of the data cache without a request gets 0 from a line that no request since reset was for
  // (the exception in U1 of bus_env.sv).  CACHE_NEVER says that PAdr is in the set of lines to watch.
  logic              Watched, Asked, NeverRead;
`ifdef CACHE_NEVER
  assign Watched   = `CACHE_NEVER;
`else
  assign Watched   = TrackLine;
`endif
  always_ff @(posedge clk) Asked <= Started & ~reset & (Asked | Watched & ((|CacheRW) | (|CMOpM)) & ~FlushStage);
  assign NeverRead = READ_ONLY_CACHE == 0 & Watched & ~Asked & State == ACCESS & SelHPTW & env.SelHPTWQ & env.SameSet &
                     CacheRW == 0 & CMOpM == 0 & ~FlushCache & ~env.FlushCacheQ & ~env.ResetQ;
  logic [63:0]       ReadVal;
  always_ff @(posedge clk) AfterFill <= ~reset & ~FlushStage & (State == WRITE_LINE | AfterFill & State == ADDRESS_SETUP & Stall);
  assign ReadKnown = CacheRW[1] & ~(READ_ONLY_CACHE == 1 ? FlushStage : env.SetBad) & (State == ACCESS & Hit | State == WRITE_LINE | State == ADDRESS_SETUP & AfterFill);
  if (READ_ONLY_CACHE) assign ReadVal = State == ACCESS ? Val : Filled;
  else                 assign ReadVal = State == ADDRESS_SETUP ? Filled : Val;
  for (genvar h = 0; h < HALVES; h++) begin : half
    logic [LINEHALFBITS:0] Adr;                                   // this halfword in the line; the top bit is set beyond its end
    assign Adr = {1'b0, PAdr[OFFSETLEN-1:$clog2(MUXINTERVAL/8)], {($clog2(MUXINTERVAL/8)-1){1'b0}}} + (LINEHALFBITS+1)'(h);
    always_comb
      if (NeverRead | ReadKnown & Adr[LINEHALFBITS])                ReadDataWord[16*h+:16] = '0;
      else if (ReadKnown & TrackLine & Adr[LINEHALFBITS-1:2] == Track[OFFSETLEN-1:3])
                                                                    ReadDataWord[16*h+:16] = ReadVal[16*Adr[1:0]+:16];
      else                                                          ReadDataWord[16*h+:16] = AnyData[16*h+:16];
  end

  ///////////////////////////////////////////
  // Tracked doubleword
  ///////////////////////////////////////////
  if (READ_ONLY_CACHE) begin : content
`ifdef ICACHE_MEM
    assign Mem = `ICACHE_MEM;
`else
    assign Mem = AnyMem;
`endif
    assign Dirty = 1'b0;
    always_ff @(posedge clk) begin
      // the fill brings what the bus memory held in some cycle since the request
      if (State == ACCESS | State == FETCH & AnySample) Filled <= Mem;
      if (State == WRITE_LINE & TrackLine & ~FlushStage) Val <= Filled;
      if (reset | InvalidateCache & ~InvalidateFlushStage) Present <= 1'b0;
      else if (State == WRITE_LINE & TrackLine & ~FlushStage) Present <= 1'b1;
    end
  end else begin : content
    logic        Write, Zero, Clean, Inval;
    logic [63:0] WriteVal, ValNext, NewData;
    logic [7:0]  Mask;

    logic        Evict;

    assign Present = 1'b1;
    assign Evict = AnyEvict & ~Inval;                            // the bus is idle when cbo.inval drops the line
    assign Zero  = CMOpM[CMO_ZERO];
    assign Write = SetDirty & CacheEn & ~FlushStage & ~reset & TrackLine;                       // a store or cbo.zero takes effect
    assign Clean = TrackLine & (CMOpM[CMO_CLEAN] | CMOpM[CMO_FLUSH]) & ~FlushStage &            // cbo.clean or cbo.flush is done
                   State == WRITEBACK & CacheBusAck | FlushCntRst;                                // and FENCE.I
    assign Inval = State == ACCESS & CMOpM[CMO_INVAL] & TrackLine & ~FlushStage;                // cbo.inval drops what was not written back
    // the lower half of ByteMask is for the doubleword at PAdr and the upper half for the next one in the same line,
    // but the data comes in lanes: WriteData[63:0] for an even doubleword and WriteData[127:64] for an odd one
    always_comb begin
      Mask    = '0;
      NewData = WriteData[64*(Track[OFFSETLEN-1:3] % (WORDLEN/64))+:64];
      for (int w = 0; w < WORDLEN/64; w++)
        if ({1'b0, PAdr[OFFSETLEN-1:3]} + (OFFSETLEN-2)'(w) == {1'b0, Track[OFFSETLEN-1:3]})
          Mask = ByteMask[8*w+:8];
    end
    for (genvar b = 0; b < 8; b++) begin : bytes
      assign ValNext[8*b+:8] = Zero ? 8'b0 : Mask[b] ? NewData[8*b+:8] : Val[8*b+:8];
    end

    always_ff @(posedge clk) begin
      if (~Started) Mem <= AnyMem;
      else if (Dirty & ~reset & (Evict | Clean)) Mem <= Val;
      if (~Started)      Val <= AnyMem;
      else if (reset)    Val <= Mem;                               // reset drops the contents of the cache
      else if (Write)    Val <= ValNext;
      else if (Inval)    Val <= Mem;
      if (reset)         Dirty <= 1'b0;
      else if (Write)    Dirty <= 1'b1;
      else if (Evict | Clean | Inval) Dirty <= 1'b0;
      if (State != ADDRESS_SETUP) Filled <= Val;
    end
  end

  ///////////////////////////////////////////
  // What the cache requires of the core
  ///////////////////////////////////////////
  cache_env #(PA_BITS, OFFSETLEN, SETLEN, WORDLEN, READ_ONLY_CACHE) env(.clk, .reset, .Stall, .FlushStage, .InvalidateFlushStage, .SelHPTW,
    .CacheRW, .FlushCache, .InvalidateCache, .CMOpM, .NextSet, .PAdr, .WriteData, .CacheStall, .CacheCommitted, .CacheEn, .SelAdrTag, .SelFetchBuffer);
endmodule
