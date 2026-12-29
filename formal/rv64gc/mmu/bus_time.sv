///////////////////////////////////////////
// bus_time.sv
//
// Purpose: When the arbiter keeps a ready bus from the LSU or the IFU: the rules bus_rules of walk_rules.sv, which lsu_walk.sv uses to count cycles
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// Real: ebu.sv, ebufsmarb.sv, controllerinput.sv, buscachefsm.sv of both sides, and the I$ but for its memories.  Their inputs are arbitrary

`include "config.vh"
import cvw::*;
`include "parameter-defs.vh"

localparam LINEBEATS = P.DCACHE_LINELENINBITS/P.AHBW;
localparam OFFBITS = $clog2(P.ICACHE_LINELENINBITS/8), SETS = P.ICACHE_WAYSIZEINBYTES*8/P.ICACHE_LINELENINBITS, SETBITS = $clog2(SETS);

module bus_time (
  input logic                 clk, reset, HREADY, HRESP,
  input logic                 LSUStall, LSUFlush, LSUAtomic, LSUZero, IFUStall, IFUFlush,
  input logic [1:0]           LSURW, LSUCacheRW,
  input logic                 IFURead, ICacheRead, ICacheStall, ICacheFlush, Invalidate, InvalidateFlush,       // the IFU never writes (thm_readonly in ifu_walk.sv)
  input logic [P.PA_BITS-1:0] ICachePAdr,
  input logic [SETBITS+OFFBITS-1:0] ICacheNextSet,
  input logic [P.ICACHE_LINELENINBITS-1:0] FetchBuffer,
  input logic [P.PA_BITS-1:0] LSUHADDR, IFUHADDR,
  input logic [2:0]           LSUHSIZE, IFUHSIZE,
  input logic [P.AHBW-1:0]    LSUHWDATA,
  input logic [P.XLEN/8-1:0]  LSUHWSTRB
);
  localparam logic [2:0]      ADR = 0, DATA = 1, MEM3 = 4, CFETCH = 5, CWRITE = 6;       // buscachefsm.sv
  logic                       IFUHREADY, LSUHREADY, LSUHWRITE, LSUBusy, FetchBusy;
  logic [1:0]                 LSUHTRANS, IFUHTRANS;
  logic [2:0]                 LSUHBURST, IFUHBURST, LBus, IBus;
  logic [1:0]                 IFUCacheRW;
  logic                       ICacheAck;
  // the same instance as in ifu.sv
  cache #(.P(P), .PA_BITS(P.PA_BITS), .LINELEN(P.ICACHE_LINELENINBITS), .NUMSETS(SETS), .OFFSETLEN(OFFBITS), .SETLEN(SETBITS), .NUMWAYS(P.ICACHE_NUMWAYS), .LOGBWPL($clog2(LINEBEATS)),
    .WORDLEN(32), .MUXINTERVAL(16), .READ_ONLY_CACHE(1)) icache(.clk, .reset, .FlushStage(ICacheFlush), .Stall(ICacheStall), .FetchBuffer, .CacheBusAck(ICacheAck), .CacheBusAdr(), .CacheStall(),
    .CacheBusRW(IFUCacheRW), .ReadDataWord(), .SelHPTW('0), .CacheMiss(), .CacheAccess(), .ByteMask('0), .BeatCount('0), .SelBusBeat('0), .WriteData('0), .CacheRW({ICacheRead, 1'b0}),
    .FlushCache('0), .NextSet(ICacheNextSet), .PAdr(ICachePAdr), .CacheCommitted(), .InvalidateCache(Invalidate), .InvalidateFlushStage(InvalidateFlush), .CMOpM('0));
  logic [$clog2(LINEBEATS)-1:0] LBeat, IBeat;
  buscachefsm #(LINEBEATS-1, $clog2(LINEBEATS), 0, P.BURST_EN) lsufsm(.HCLK(clk), .HRESETn(~reset), .Stall(LSUStall), .Flush(LSUFlush), .BusRW(LSURW), .BusAtomic(LSUAtomic), .BusCMOZero(LSUZero),
    .BusStall(), .BusCommitted(), .CaptureEn(), .CacheBusRW(LSUCacheRW), .CacheBusAck(), .BeatCount(LBeat), .BeatCountDelayed(), .SelBusBeat(),
    .HREADY(LSUHREADY), .HTRANS(LSUHTRANS), .HWRITE(LSUHWRITE), .HBURST(LSUHBURST));
  buscachefsm #(LINEBEATS-1, $clog2(LINEBEATS), 1, P.BURST_EN) ifufsm(.HCLK(clk), .HRESETn(~reset), .Stall(IFUStall), .Flush(IFUFlush), .BusRW({IFURead, 1'b0}), .BusAtomic(1'b0), .BusCMOZero(1'b0),
    .BusStall(), .BusCommitted(), .CaptureEn(), .CacheBusRW(IFUCacheRW), .CacheBusAck(ICacheAck), .BeatCount(IBeat), .BeatCountDelayed(), .SelBusBeat(),
    .HREADY(IFUHREADY), .HTRANS(IFUHTRANS), .HWRITE(), .HBURST(IFUHBURST));
  ebu #(P) ebu(.*, .HCLK(), .HRESETn(), .HADDR(), .HWDATA(), .HWSTRB(), .HWRITE(), .HSIZE(), .HBURST(), .HPROT(), .HTRANS(), .HMASTLOCK());
  assign LBus = lsufsm.CurrState;
  assign IBus = ifufsm.CurrState;
  assign LSUBusy   = LBus != ADR | LSUHTRANS != 0;
  assign FetchBusy = IBus inside {DATA, CFETCH};
  bus_rules #(0) bus(.*);
  // a burst on the bus is not flushed: BusCommittedM and BusCommittedF hold back the trap.  Proved in lsu_walk.sv and in ifu_walk.sv
  flush_rule lsuburst(.reset, .Flush(LSUFlush), .State(LBus));
  flush_rule ifuburst(.reset, .Flush(IFUFlush), .State(IBus));

  logic                       Started = 1'b0;
  always_ff @(posedge clk) Started <= 1'b1;
  always_comb first_reset: assume (reset | Started);
  always_comb if (~reset) begin
    inv_noevict: assert (icache.cachefsm.CurrState inside {0, 1, 3, 4});      // ACCESS, FETCH, WRITE_LINE, SETUP
    inv_states: assert (LBus <= CWRITE & IBus inside {ADR, DATA, MEM3, CFETCH});
    if (ebu.ebufsmarb.CurrState)   inv_arbitrate: assert (~(LBus inside {ADR, MEM3}) & FetchBusy);
    if (ebu.ebufsmarb.IFUReqDelay) inv_request:   assert (FetchBusy);
    inv_beat: assert (IBus == CFETCH ? IBeat == ifufsm.BeatCountDelayed + 3'd1 : IBeat == 0 & ifufsm.BeatCountDelayed == 0);
    inv_beatl: assert (LBeat == (LBus inside {CFETCH, CWRITE} ? lsufsm.BeatCountDelayed + 3'd1 : 3'd0));
    cov_lsuwaits: cover (HREADY & ~LSUHREADY & LSURW != 0);
    cov_ifuwaits: cover (HREADY & ~IFUHREADY & LBus == CFETCH & IBus == CFETCH);
  end
endmodule
