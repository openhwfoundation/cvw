///////////////////////////////////////////
// cache_env.sv
//
// Purpose: What cache.sv requires of lsu.sv or ifu.sv: requirements R1 to R9 of CONTRACT.md
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwfoundation/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// The proof of the cache assumes these (CACHE_REQ = assume).  The core proof, with cache_model.sv in place of the
// cache, asserts the same file (CACHE_REQ = assert, the default), so that the two lists cannot differ.
`ifndef CACHE_REQ
  `define CACHE_REQ assert
`endif

module cache_env #(parameter PA_BITS, OFFSETLEN, SETLEN, WORDLEN, READ_ONLY_CACHE) (
  input logic                        clk, reset,
  input logic                        Stall, FlushStage, InvalidateFlushStage, SelHPTW,
  input logic [1:0]                  CacheRW,
  input logic                        FlushCache, InvalidateCache,
  input logic [3:0]                  CMOpM,
  input logic [OFFSETLEN+SETLEN-1:0] NextSet,
  input logic [PA_BITS-1:0]          PAdr,
  input logic [WORDLEN-1:0]          WriteData,
  input logic                        CacheStall, CacheCommitted,
  input logic                        CacheEn, SelAdrTag,    // outputs of cachefsm: the arrays are read, and with the set of PAdr
  input logic                        SelFetchBuffer         // output of cachefsm: the read data comes from the fetch buffer
);
  localparam SETTOP = OFFSETLEN + SETLEN;
  localparam RESETCYCLES = READ_ONLY_CACHE ? 3 : 2;      // what each proof needs; a longer reset is a fair assumption

  logic                        Started = 1'b0, ResetQ = 1'b0, ResetQQ = 1'b0, ResetQQQ = 1'b0;
  logic [5:0]                  Kinds;
  logic                        Access, AccessQ;          // load, store, AMO or CBO of the line at PAdr
  logic                        StallQ, FlushStageQ, SelHPTWQ, FlushCacheQ, CacheStallQ;
  logic [1:0]                  CacheRWQ;
  logic [3:0]                  CMOpQ;
  logic [SETTOP-1:OFFSETLEN]   NextSetQ;
  logic [PA_BITS-1:OFFSETLEN]  LineQ;
  logic                        SameLine, SameSet, SameOp, SetBad, SetBadQ = 1'b0;
  logic [SETTOP-1:OFFSETLEN]   SetRead;                  // the set that the instruction cache read last
  logic [PA_BITS-1:OFFSETLEN]  FillLine;                 // the line that it fetched last
  logic                        InvNow, InvQ, InvFirst;   // an invalidation takes effect; it did in the last cycle, for the first time

  assign Access = (|CacheRW) | (|CMOpM);
  assign Kinds  = {|CacheRW, CMOpM, FlushCache};
  always_ff @(posedge clk) begin
    Started <= 1'b1;
    {ResetQQQ, ResetQQ, ResetQ} <= {ResetQQ, ResetQ, reset}; // reset in the last three cycles
    {AccessQ, StallQ, FlushStageQ, SelHPTWQ, FlushCacheQ, CacheStallQ} <= {Access, Stall, FlushStage, SelHPTW, FlushCache, CacheStall};
    {CacheRWQ, CMOpQ, NextSetQ, LineQ} <= {CacheRW, CMOpM, NextSet[SETTOP-1:OFFSETLEN], PAdr[PA_BITS-1:OFFSETLEN]};
  end
  always_ff @(posedge clk)
    if (CacheEn) SetRead <= SelAdrTag & ~FlushStage ? PAdr[SETTOP-1:OFFSETLEN] : NextSet[SETTOP-1:OFFSETLEN];
  assign InvNow = InvalidateCache & ~InvalidateFlushStage & ~reset;
  always_ff @(posedge clk) {InvQ, InvFirst} <= {InvNow, InvNow & ~InvQ};
  always_ff @(posedge clk) if (Access & CacheStall) FillLine <= PAdr[PA_BITS-1:OFFSETLEN];
  assign SameLine = PAdr[PA_BITS-1:OFFSETLEN] == LineQ;
  assign SameSet  = PAdr[SETTOP-1:OFFSETLEN] == LineQ[SETTOP-1:OFFSETLEN];
  // the arrays were read with another set than that of this request
  assign SetBad   = Access & (SelHPTWQ ? ~SameSet : CacheStallQ | StallQ ? ~(AccessQ & SameSet) | SetBadQ : PAdr[SETTOP-1:OFFSETLEN] != NextSetQ);
  always_ff @(posedge clk) SetBadQ <= ~reset & SetBad;
  assign SameOp   = CacheRW == CacheRWQ & CMOpM == CMOpQ & FlushCache == FlushCacheQ;

  always_comb begin
    // R1: the run starts in reset, a reset lasts at least RESETCYCLES cycles, and after its first cycle nothing asks for a write
    if (~Started)                                        req_start:  `CACHE_REQ (reset);
    if (ResetQ & ~(ResetQQ & (RESETCYCLES == 2 | ResetQQQ))) req_reset: `CACHE_REQ (reset);
    if (reset & ResetQ)                                  req_quiet:  `CACHE_REQ (~CacheRW[0] & CMOpM == 0 & ~FlushCache);
    if (Started & ~reset)
      // R2: one kind of request at a time
      req_onekind: `CACHE_REQ ((Kinds & (Kinds - 6'd1)) == 0);
    if (Started & ~reset & ~ResetQ) begin
      // R3: a request that the cache stalls stays as it is
      if (CacheStallQ & ~FlushStageQ)                    req_hold:   `CACHE_REQ (SameOp & (SameLine | FlushCache));
      // R4: a request that is finished, or flushed, while Stall is high stays or goes away
      // (a flushed fetch may be replaced; the instruction cache then reads NextSet, and req_setread covers it)
      if (AccessQ & StallQ & ~CacheStallQ & Access & ~(READ_ONLY_CACHE != 0 & FlushStageQ))
                                                         req_wait:   `CACHE_REQ (SameOp & SameLine);
      if (FlushCache & StallQ & ~CacheStallQ & ~FlushStageQ)
                                                         req_waitflush: `CACHE_REQ (FlushCacheQ);
      if (READ_ONLY_CACHE == 0) begin
        // R5: the set of a data access is announced one cycle ahead
        // a flushed request may come with another set, if no request that is not flushed relies on it
        if (Access & FlushCacheQ)                        req_afterflush: `CACHE_REQ (1'b0);
        else if (Access & ~FlushStage & SelHPTWQ)        req_setwalk:    `CACHE_REQ (SameSet);
        else if (Access & ~FlushStage & (CacheStallQ | StallQ)) req_setstall: `CACHE_REQ (AccessQ & SameSet & ~SetBadQ);
        else if (Access & ~FlushStage)                   req_setnext:    `CACHE_REQ (PAdr[SETTOP-1:OFFSETLEN] == NextSetQ);
        // R6: a load or AMO follows a store directly only in the same set
        if (CacheRW[1] & CacheRWQ[0])                    req_loadstore:  `CACHE_REQ (SameSet);
      end
      // R7: nothing that the cache has started is flushed
      if (CacheCommitted)                                req_noflush:    `CACHE_REQ (~FlushStage);
    end
    // after a reset there is no data access for two cycles
    if (Started & ~reset & (ResetQ | ResetQQ) & READ_ONLY_CACHE == 0) req_setreset: `CACHE_REQ (~Access & ~FlushCache);
    if (Started & ~reset & SelHPTW)                      req_walkstall: `CACHE_REQ (~Stall);     // part of R5
    if (Started & ~reset) begin
      // R8: cbo.zero comes with zero data
      if (CMOpM[3])                                      req_zero:       `CACHE_REQ (WriteData == 0);
      if (READ_ONLY_CACHE) begin
        // R5 for the instruction cache: a fetch that is not flushed is from the set that was read last, or from the line in the fetch buffer
        if (Access & ~FlushStage & SelFetchBuffer)       req_fillline: `CACHE_REQ (PAdr[PA_BITS-1:OFFSETLEN] == FillLine);
        if (Access & ~FlushStage & ~SelFetchBuffer)      req_setread:  `CACHE_REQ (PAdr[SETTOP-1:OFFSETLEN] == SetRead);
        // R9: the instruction cache only reads, and an instruction that is fetched while it is invalidated is flushed
        req_readonly: `CACHE_REQ (~CacheRW[0] & CMOpM == 0 & ~FlushCache & ~SelHPTW);
        if (InvalidateCache & ~InvalidateFlushStage)     req_invflush:   `CACHE_REQ (FlushStage);
        // R10: an invalidation lasts two cycles or more, because the first one still reads the old valid bits
        if (InvFirst)                                    req_invhold:    `CACHE_REQ (InvalidateCache);
      end else                                           req_noinv:      `CACHE_REQ (~InvalidateCache);
    end
  end
endmodule
