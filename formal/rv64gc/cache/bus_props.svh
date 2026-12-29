// bus_props.svh: bus rules, uncached accesses and time limits; used by dcache_refine.sv and icache_refine.sv
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

  localparam logic [2:0] LINEBURST = BEATS == 4 ? 3'b011 : BEATS == 8 ? 3'b101 : 3'b111;
  localparam NLINES = NUMSETS*NUMWAYS;

  ///////////////////////////////////////////
  // Bus transfers
  ///////////////////////////////////////////
  logic                Accept;                            // a transfer passes its address phase
  logic [LOGBEATS-1:0] BurstLeft;                         // beats of the burst whose address phase is still to come
  logic [PA_BITS-1:0]  BurstAdr, HADDRQ;
  logic                BurstWrite, DphW, WaitQ, DphWaitQ, HWRITEQ;
  logic [1:0]          HTRANSQ;
  logic [2:0]          HSIZEQ, HBURSTQ;
  logic [63:0]         HWDATAQ, WriteQ;
  logic [7:0]          HWSTRBQ, StrobeQ, Strobe;
  assign Accept = HTRANS[1] & HREADY & ~reset;
  logic [5:0]          Run = '0, BurstDone;               // transfers one after the other, with no idle cycle between them
  always_ff @(posedge clk) if (reset) Run <= '0; else if (HREADY) Run <= HTRANS[1] ? Run + 1'b1 : '0;
  assign BurstDone = ahb.BeatCount == 0 ? 6'(BEATS) : 6'(ahb.BeatCount);
  always_comb if (Live) begin
    if (BState == ADR_PHASE | BState == MEM3 | BState == ATOMIC_READ_DATA_PHASE) inv_run0: assert (Run == 0);
    if (BState == DATA_PHASE | BState == ATOMIC_PHASE)                 inv_run1: assert (Run == 1);
    if (BState == CACHE_FETCH | BState == CACHE_WRITEBACK)             inv_runb: assert (Run == BurstDone | WBTIME != 0 & BState == CACHE_FETCH & Run == BurstDone + 6'(BEATS));
  end
  always_comb                                             // byte strobes for the size and address on the bus
    for (int b = 0; b < 8; b++) Strobe[b] = HWRITE & (HSIZE == 3 | HSIZE == 2 & b/4 == HADDR[2] | HSIZE == 1 & b/2 == HADDR[2:1] | HSIZE == 0 & b == HADDR[2:0]);
  always_ff @(posedge clk) begin
    if (reset)       BurstLeft <= '0;
    else if (Accept) BurstLeft <= HTRANS == 2'b11 ? BurstLeft - 1'b1 : HBURST == 0 ? '0 : LOGBEATS'(BEATS-1);
    if (Accept)      {BurstAdr, BurstWrite} <= {HADDR + PA_BITS'(8), HWRITE};
    WaitQ <= HTRANS != 0 & ~HREADY & ~reset;
    {HTRANSQ, HADDRQ, HWRITEQ, HSIZEQ, HBURSTQ} <= {HTRANS, HADDR, HWRITE, HSIZE, HBURST};
    if (reset)       DphW <= 1'b0;                        // the data phase of a write
    else if (HREADY) DphW <= HTRANS[1] & HWRITE;
    DphWaitQ <= DphW & ~HREADY & ~reset;
    {HWDATAQ, HWSTRBQ} <= {HWDATA, HWSTRB};
    if (Accept)      {WriteQ, StrobeQ} <= {Cacheable ? BusCacheData : BusWriteData, Strobe};
  end
  always_comb if (Live & ~reset) begin
    // the rules of AHB that a manager has to follow
    thm_ahb_nobusy: assert (HTRANS != 2'b01);
    if (WaitQ)          thm_ahb_adrhold:  assert ({HTRANS, HADDR, HWRITE, HSIZE, HBURST} == {HTRANSQ, HADDRQ, HWRITEQ, HSIZEQ, HBURSTQ});
    if (DphWaitQ)       thm_ahb_datahold: assert (HWDATA == HWDATAQ & HWSTRB == HWSTRBQ);
    // a line is one unbroken burst of doublewords from its first address
    if (BurstLeft != 0) thm_ahb_seq:      assert (HTRANS == 2'b11 & HADDR == BurstAdr & HWRITE == BurstWrite & HSIZE == 3 & HBURST == LINEBURST);
    else                thm_ahb_noseq:    assert (HTRANS != 2'b11);
    if (HTRANS == 2'b10) begin
      thm_ahb_start:   assert (HBURST == (CacheRequest | BusCMOZero ? LINEBURST : 3'b000));
      if (HBURST != 0) thm_ahb_aligned:   assert (HADDR[OFFSETLEN-1:0] == 0 & HSIZE == 3);
      // a transfer is offered only in a cycle in which it is accepted, and the bus is soon left for one cycle (ebu relies on both)
      thm_ahb_ready:   assert (HREADY);
      // nothing starts without a request that is waiting for it, or for a flushed one
      thm_ahb_reason:  assert (~FlushStage & (CacheRequest & CacheStall | busenv.Uncached & BusStall));
    end
    if (HTRANS != 0)    thm_ahb_run:      assert (Run < (WBTIME != 0 ? 2*BEATS : BEATS));
    if (DphW)           thm_ahb_write:    assert (HWDATA == WriteQ & HWSTRB == StrobeQ);
  end

  ///////////////////////////////////////////
  // Uncached accesses
  ///////////////////////////////////////////
  logic       UncDone, UncReadDph;
  logic [3:0] Reads, Writes;                              // transfers made for this access
  logic [63:0] BusWord;                                   // what the bus returned
  logic [PA_BITS-1:0] UncAdr;                             // address of the last uncached transfer
  assign UncDone = BState == MEM3;
  always_ff @(posedge clk) begin
    if (reset | FlushStage | ~busenv.Uncached | UncDone) {Reads, Writes} <= '0;
    else if (Accept)                                     {Reads, Writes} <= {Reads + 4'(!HWRITE), Writes + 4'(HWRITE)};
    if (reset)       UncReadDph <= 1'b0;
    else if (HREADY) UncReadDph <= HTRANS[1] & ~HWRITE & busenv.Uncached;
    if (UncReadDph & HREADY) BusWord <= HRDATA;
    if (Accept & busenv.Uncached) UncAdr <= HADDR;
  end
  logic UncHeld = 1'b0;                                   // a finished access still waits for the pipeline
  always_ff @(posedge clk) UncHeld <= Started & ~reset & ~FlushStage & busenv.Stall & (UncDone | UncHeld);
  always_comb if (UncHeld)                    inv_uncheld:      assert (UncDone);
  always_comb if (Live & ~reset) begin
    if (UncHeld)                              thm_unc_norepeat: assert (HTRANS == 0);   // it is not done again
    if (HTRANS[1] & ~Cacheable & ~BusCMOZero) thm_unc_transfer: assert (HADDR == BusPAdr & HSIZE == Size);
    if (HTRANS == 2'b10 & BusCMOZero)         thm_unc_zero:     assert (HWRITE & HADDR == {BusPAdr[PA_BITS-1:OFFSETLEN], {OFFSETLEN{1'b0}}});
    // the last stalled cycle: every transfer of the access has been made, and nothing more
    if (busenv.Uncached & BusStall & HREADY & BState != ADR_PHASE & 3'(ahb.AHBBuscachefsm.NextState) == MEM3)
                                              thm_unc_once:     assert ({Reads, Writes} == {4'(BusRW[1]), BusCMOZero ? 4'(BEATS) : 4'(BusRW[0])});
    if (UncDone) begin
      thm_unc_quiet:  assert (HTRANS == 0 & ~BusStall & BusCommitted == (WBTIME != 0));   // the instruction side may be interrupted here
      if (BusRW[1] & ~FlushStage)             thm_unc_load:     assert (FetchBuffer[63:0] == BusWord & (UncAdr == BusPAdr | Cacheable));   // Cacheable: U1's exception, whose address is wrong
    end
    if (BusRW == 2'b11 & Accept & HWRITE)     thm_unc_amo:      assert (FetchBuffer[63:0] == BusWord & Reads == 1);
  end
  always_comb if (Live) begin
    if (~reset) begin
      if (BState == ADR_PHASE | ~busenv.Uncached | FlushStage & BState == ADR_PHASE) inv_unc0: assert (UncDone | {Reads, Writes} == 0);
      if (busenv.Uncached & BState == DATA_PHASE)             inv_unc1: assert (|BusRW & {Reads, Writes} == {4'(BusRW[1]), 4'(BusRW == 2'b01)} & UncReadDph == BusRW[1] & (BusRW[1] | DphW));
      if (busenv.Uncached & BState == ATOMIC_READ_DATA_PHASE) inv_unc2: assert (BusRW == 2'b11 & Reads == 1 & Writes == 0 & ~UncReadDph);
      if (busenv.Uncached & BState == ATOMIC_PHASE)           inv_unc3: assert (BusRW == 2'b11 & Reads == 1 & Writes == 1 & ~UncReadDph & DphW);
      if (busenv.Uncached & BState == CACHE_WRITEBACK)        inv_unc4: assert (BusCMOZero & Reads == 0 & Writes == 4'(Beat) + 4'd1 & ~UncReadDph & DphW);
      if ((BState == ATOMIC_READ_DATA_PHASE | BState == ATOMIC_PHASE | BState == MEM3) & BusRW[1] & ~FlushStage) inv_uncword: assert (FetchBuffer[63:0] == BusWord & (UncAdr == BusPAdr | Cacheable));
      if (BState == DATA_PHASE & BusRW[1])                    inv_uncadr:  assert (UncAdr == BusPAdr | Cacheable);
    end
    if (Cacheable & BState != ADR_PHASE & ~reset & CacheRequest) inv_uncread: assert (~UncReadDph);
    if (BState == ADR_PHASE | BState == MEM3)                 inv_unc5: assert (~UncReadDph & ~DphW & BurstLeft == 0);
    if (BState == CACHE_FETCH | BState == CACHE_WRITEBACK) begin
      inv_burst: assert (BurstLeft == LOGBEATS'(0 - BeatCount) & BurstWrite == (BState == CACHE_WRITEBACK) & DphW == BurstWrite);
      if (BeatCount != 0 & ~reset) inv_burstadr: assert (BurstAdr == HADDR);
    end else inv_noburst: assert (BurstLeft == 0);
    if (DphW) inv_hwdata: assert (HWDATA == WriteQ & HWSTRB == StrobeQ);
    if (WaitQ & ~reset) inv_wait: assert ((BState == CACHE_FETCH | BState == CACHE_WRITEBACK) & HTRANSQ == 2'b11 & BeatCount != 0 & HWRITEQ == BurstWrite & HADDRQ == BurstAdr & HSIZEQ == 3 & HBURSTQ == LINEBURST);
    if (DphWaitQ) inv_dphwait: assert (DphW & HWDATAQ == HWDATA & HWSTRBQ == HWSTRB);
  end

  ///////////////////////////////////////////
  // Time limits, in cycles in which the bus is ready
  ///////////////////////////////////////////
  localparam FILLTIME = WBTIME == 0 ? 0 : WBTIME + 1;     // the write-back and the step to the fill
  logic [15:0] Age;                                       // stalled cycles of this request with HREADY high
  logic [15:0] Position;                                  // lines that FlushCache has looked at
  always_ff @(posedge clk)
    if (reset | FlushStage | ~(CacheStall | BusStall)) Age <= '0;
    else if (HREADY)                                   Age <= Age + 1'b1;
  always_comb begin
    Position = 16'(FlushAdr) * 16'(NUMWAYS);
    for (int i = 0; i < NUMWAYS; i++) if (FlushWay[i]) Position = Position + 16'(i);
  end
  always_comb if (Live & ~reset) begin
    if (Access & CacheStall)     thm_time_access:   assert (Age < 16'(FILLTIME + BEATS + 2));         // D$: two bursts and three more cycles.  I$: one burst and two
    if (FlushCache & CacheStall) thm_time_flush:    assert (Age < 16'(NLINES*(BEATS+2) + 1));
    if (busenv.Uncached & BusStall) thm_time_uncached: assert (Age < (BusCMOZero ? 16'(BEATS+1) : BusRW == 2'b11 ? 16'd4 : 16'd2));
    if (Access & BusStall)       thm_time_same:     assert (CacheStall);                               // the bus never stalls longer than the cache
    case (CState)
      ACCESS, ADDRESS_SETUP: if (busenv.Uncached & BusStall)
                                         inv_age0: assert (Age <= (BState == ADR_PHASE ? 16'd0 : BState == CACHE_WRITEBACK ? 16'(Beat) + 16'd1 : 16'(BState)));
                             else        inv_age1: assert (Age == 0 | CState == ADDRESS_SETUP | BState == MEM3);
      WRITEBACK:                         inv_age2: assert (Age <= (BState == ADR_PHASE ? 16'd1 : 16'(Beat) + 16'd2));
      FETCH:                             inv_age3: assert (Age <= (BState == ADR_PHASE ? 16'(FILLTIME != 0) : 16'(Beat) + 16'(FILLTIME + 1)));
      WRITE_LINE:                        inv_age4: assert (Age <= 16'(FILLTIME + BEATS + 1));
      FLUSH:                             inv_age5: assert (Age <= Position*16'(BEATS+2) + 16'd1);
      default:                           inv_age6: assert (Age <= Position*16'(BEATS+2) + (BState == ADR_PHASE ? 16'd2 : 16'(Beat) + 16'd3));
    endcase
  end

  ///////////////////////////////////////////
  // Everything that ebu_refine.sv assumes of this manager (thm_man_*): module manager from there, with assert in place of assume
  ///////////////////////////////////////////
  logic                ManDph;
  logic [PA_BITS+8:0]  ManPhase, ManXfer;
  logic [2:0]          ManLeft;
  logic [5:0]          ManRun;
  manager_check #(PA_BITS, OFFSETLEN, BEATS, WBTIME != 0 ? 2*BEATS : BEATS) man(.clk, .reset, .HTRANS, .HWRITE, .HSIZE, .HBURST, .HADDR, .HWDATA, .HWSTRB, .HREADY,
    .Dph(ManDph), .Phase(ManPhase), .Xfer(ManXfer), .BurstLeft(ManLeft), .Run(ManRun));
  always_comb if (Live) begin
    inv_man1: assert (ManLeft == BurstLeft & ManRun == Run & man.WaitQ == DphWaitQ & DphW == (ManDph & ManXfer[PA_BITS+6]));
    inv_man2: assert (man.HWDATAQ == HWDATAQ & man.HWSTRBQ == HWSTRBQ);
    if (BurstLeft != 0) inv_man3: assert (ManXfer[PA_BITS+6:PA_BITS] == {BurstWrite, 3'd3, LINEBURST} & ManXfer[PA_BITS-1:0] + PA_BITS'(8) == BurstAdr);
  end
