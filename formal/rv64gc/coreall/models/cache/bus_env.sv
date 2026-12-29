///////////////////////////////////////////
// bus_env.sv
//
// Purpose: What ahbcacheinterface.sv requires of lsu.sv or ifu.sv: requirements U1 to U4 of CONTRACT.md
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwfoundation/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

`ifndef CACHE_REQ
  `define CACHE_REQ assert
`endif

module bus_env #(parameter PA_BITS, READ_ONLY_CACHE) (
  input logic               clk, reset, Stall, Flush,
  input logic               CacheRequest,              // the cache has a request: CacheRW, CMOpM or FlushCache is not 0
  input logic [1:0]         BusRW,
  input logic               BusAtomic, BusCMOZero, Cacheable,
  input logic [2:0]         Size,
  input logic [PA_BITS-1:0] PAdr,
  input logic               BusStall, BusCommitted,
  input logic               SelHPTW,                   // the page-table walker has the LSU
  input logic               CacheHolds                 // SelFetchBuffer of the instruction cache: a cached fetch is in the fetch buffer
);
  logic               Started = 1'b0, ResetQ = 1'b0;
  logic               Uncached, UncachedQ, CacheRequestQ, FlushQ, BusStallQ, DoneQ, Done;
  logic [1:0]         BusRWQ;
  logic               BusAtomicQ, BusCMOZeroQ, CacheableQ, Same;
  logic [2:0]         SizeQ;
  logic [PA_BITS-1:0] PAdrQ;

  logic               Busy, Waiting;                   // a fetch has started, or has finished and waits for Stall
  logic [PA_BITS-1:0] FinAdr;                          // its address
  always_ff @(posedge clk) begin
    Busy <= ~reset & ~Flush & (Uncached & BusStall | Busy & Stall);
    if (Uncached & BusStall) FinAdr <= PAdr;
  end
  assign Waiting  = Busy & ~BusStall;
  assign Uncached = (|BusRW) | BusCMOZero;
  assign Done     = BusCommitted & ~BusStall;          // a finished uncached access waits for Stall (or the last beat of a line waits for HREADY)
  always_ff @(posedge clk) begin
    {Started, ResetQ} <= {1'b1, reset};
    {UncachedQ, CacheRequestQ, FlushQ, BusStallQ, DoneQ} <= {Uncached, CacheRequest, Flush, BusStall, Done};
    {BusRWQ, BusAtomicQ, BusCMOZeroQ, CacheableQ, SizeQ, PAdrQ} <= {BusRW, BusAtomic, BusCMOZero, Cacheable, Size, PAdr};
  end
  assign Same = BusRW == BusRWQ & BusAtomic == BusAtomicQ & BusCMOZero == BusCMOZeroQ & Size == SizeQ & PAdr == PAdrQ;

  always_comb
    if (Started & ~reset) begin
      // U1: an access is either cached or uncached, and Cacheable says which
      // Except: Cacheable is also 1 while FENCE.I is in M (CacheableOrFlushCacheM in lsu.sv), when the walker reads uncached memory,
      // or when its write faults, which is then flushed
      if (Uncached)     req_uncached: `CACHE_REQ (~CacheRequest & (~Cacheable | SelHPTW & (BusRW == 2'b10 | BusRW == 2'b01 & Flush)) & ~(BusCMOZero & |BusRW));
      if (CacheRequest) req_cached:   `CACHE_REQ (Cacheable);
      if (BusAtomic & Uncached) req_atomic: `CACHE_REQ (BusRW == 2'b11);
      if (BusRW == 2'b11)       req_amo:    `CACHE_REQ (BusAtomic);
      // a load, store or AMO that is not flushed is aligned and no wider than the bus
      if (|BusRW & ~Flush)      req_aligned: `CACHE_REQ (Size == 0 | Size == 1 & ~PAdr[0] | Size == 2 & PAdr[1:0] == 0 | Size == 3 & PAdr[2:0] == 0);
      if (~ResetQ) begin
        // U2: an uncached access that the bus stalls stays as it is
        if (UncachedQ & BusStallQ & ~FlushQ) req_bushold: `CACHE_REQ (Same & Cacheable == CacheableQ);
        // U3: a finished uncached access that waits for Stall stays or goes away, and nothing else comes before Stall falls
        if (Done & DoneQ & ~CacheRequestQ)   req_buswait: `CACHE_REQ (~CacheRequest & (~Uncached | UncachedQ & Same & Cacheable == CacheableQ));
        // U4: nothing that the bus has started is flushed
        if (BusCommitted)                    req_busnoflush: `CACHE_REQ (~Flush);
        // U5: the fetch buffer holds that fetch, so no uncached one starts
        if (READ_ONLY_CACHE != 0 & CacheHolds & ~Flush) req_bushold2: `CACHE_REQ (~Uncached);
        // U3 for the instruction side, whose BusCommitted falls when the word has arrived
        if (READ_ONLY_CACHE != 0 & Waiting & ~Flush) req_busfetch: `CACHE_REQ (~CacheRequest & (~Uncached | PAdr == FinAdr));
      end
    end
endmodule
