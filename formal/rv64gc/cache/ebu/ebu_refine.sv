///////////////////////////////////////////
// ebu_refine.sv
//
// Purpose: src/ebu/ebu.sv passes every transfer of its two managers to the bus unchanged and once, and the answers back
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwfoundation/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// Names: thm_* is the theorem, inv_* the invariant that makes it inductive, cov_* a case that must be reachable, req_* an assumption.

`include "config.vh"
import cvw::*;
`include "parameter-defs.vh"

///////////////////////////////////////////
// One manager: ahbcacheinterface.sv of the IFU or the LSU.  Its rules, and its own view of its transfers
///////////////////////////////////////////
module manager #(parameter PA_BITS, OFFSETLEN, BEATS, MAXRUN) (
  input  logic               clk, reset,
  input  logic [1:0]         HTRANS,
  input  logic               HWRITE,
  input  logic [2:0]         HSIZE, HBURST,
  input  logic [PA_BITS-1:0] HADDR,
  input  logic [63:0]        HWDATA,
  input  logic [7:0]         HWSTRB,
  input  logic               HREADY,                      // from ebu
  output logic               Dph,                         // a transfer that it sees as accepted has not finished
  output logic [PA_BITS+8:0] Phase, Xfer,                 // address phase now; that of the transfer in Dph
  output logic [2:0]         BurstLeft,                   // beats of the burst whose address phase is still to come
  output logic [5:0]         Run                          // transfers one after the other, with no idle cycle between them
);
  logic               Accept, WaitQ;
  logic [63:0]        HWDATAQ;
  logic [7:0]         HWSTRBQ;
  logic [PA_BITS-1:0] NextAdr;
  assign Phase   = {HTRANS, HWRITE, HSIZE, HBURST, HADDR};
  assign Accept  = HTRANS[1] & HREADY;
  assign NextAdr = Xfer[PA_BITS-1:0] + PA_BITS'(8);
  always_ff @(posedge clk) begin
    if (reset)       {Dph, Run, BurstLeft} <= '0;
    else if (HREADY) {Dph, Run} <= {HTRANS[1], HTRANS[1] ? Run + 6'd1 : 6'd0};
    if (~reset & Accept) begin
      Xfer      <= Phase;
      BurstLeft <= HTRANS == 2'b11 ? BurstLeft - 3'd1 : HBURST == 0 ? 3'd0 : 3'(BEATS-1);
    end
    WaitQ <= ~reset & Dph & Xfer[PA_BITS+6] & ~HREADY;
    {HWDATAQ, HWSTRBQ} <= {HWDATA, HWSTRB};
  end
  // bus_props.svh proves each of these for both caches and for uncached accesses, whatever HREADY does.  The name of its theorem follows
  always_comb if (~reset) begin
    req_nobusy: assume (HTRANS != 2'b01);                                                          // thm_ahb_nobusy
    if (BurstLeft != 0) req_seq: assume (Phase == {2'b11, Xfer[PA_BITS+6:PA_BITS], NextAdr});      // thm_ahb_seq
    else                req_noseq: assume (HTRANS != 2'b11);                                       // thm_ahb_noseq
    if (HTRANS == 2'b10) begin
      req_ready: assume (HREADY);                                                                  // thm_ahb_ready
      req_start: assume (HBURST == 0 | HBURST == 3'b101 & HSIZE == 3 & HADDR[OFFSETLEN-1:0] == 0); // thm_ahb_start, thm_ahb_aligned
    end
    if (HTRANS != 0) req_run:  assume (Run < 6'(MAXRUN));                                          // thm_ahb_run
    if (WaitQ)       req_data: assume (HWDATA == HWDATAQ & HWSTRB == HWSTRBQ);                     // thm_ahb_datahold
  end
endmodule

module ebu_refine #(
  localparam PA_BITS = P.PA_BITS, OFFSETLEN = $clog2(P.DCACHE_LINELENINBITS/8), BEATS = P.DCACHE_LINELENINBITS/P.AHBW,
  localparam LSURUN = 2*BEATS, IFURUN = BEATS             // a write-back and a fetch; a fetch
) (
  input logic               clk, reset,
  input logic [1:0]         IFUHTRANS, LSUHTRANS,
  input logic [2:0]         IFUHSIZE, IFUHBURST, LSUHSIZE, LSUHBURST,
  input logic [PA_BITS-1:0] IFUHADDR, LSUHADDR,
  input logic               LSUHWRITE,
  input logic [63:0]        LSUHWDATA,
  input logic [7:0]         LSUHWSTRB,
  input logic               HREADY, HRESP
);
  logic                IFUHREADY, LSUHREADY, HCLK, HRESETn, HWRITE, HMASTLOCK;
  logic [PA_BITS-1:0]  HADDR;
  logic [63:0]         HWDATA;
  logic [7:0]          HWSTRB;
  logic [2:0]          HSIZE, HBURST;
  logic [3:0]          HPROT;
  logic [1:0]          HTRANS;

  ebu #(P) ebu(.clk, .reset,
    .IFUHTRANS, .IFUHSIZE, .IFUHBURST, .IFUHADDR, .IFUHREADY,
    .LSUHTRANS, .LSUHWRITE, .LSUHSIZE, .LSUHBURST, .LSUHADDR, .LSUHWDATA, .LSUHWSTRB, .LSUHREADY,
    .HREADY, .HRESP, .HCLK, .HRESETn, .HADDR, .HWDATA, .HWSTRB, .HWRITE, .HSIZE, .HBURST, .HPROT, .HTRANS, .HMASTLOCK);

  ///////////////////////////////////////////
  // The managers, free apart from their rules, so gaps of any length are possible, as with ExternalStall
  ///////////////////////////////////////////
  logic                IDph, LDph;
  logic [PA_BITS+8:0]  IPhase, LPhase, IXfer, LXfer;
  logic [2:0]          ILeft, LLeft;
  logic [5:0]          IRun, LRun;
  manager #(PA_BITS, OFFSETLEN, BEATS, IFURUN) ifu(.clk, .reset, .HTRANS(IFUHTRANS), .HWRITE(1'b0), .HSIZE(IFUHSIZE), .HBURST(IFUHBURST),
    .HADDR(IFUHADDR), .HWDATA('0), .HWSTRB('0), .HREADY(IFUHREADY), .Dph(IDph), .Phase(IPhase), .Xfer(IXfer), .BurstLeft(ILeft), .Run(IRun));
  manager #(PA_BITS, OFFSETLEN, BEATS, LSURUN) lsu(.clk, .reset, .HTRANS(LSUHTRANS), .HWRITE(LSUHWRITE), .HSIZE(LSUHSIZE), .HBURST(LSUHBURST),
    .HADDR(LSUHADDR), .HWDATA(LSUHWDATA), .HWSTRB(LSUHWSTRB), .HREADY(LSUHREADY), .Dph(LDph), .Phase(LPhase), .Xfer(LXfer), .BurstLeft(LLeft), .Run(LRun));

  ///////////////////////////////////////////
  // The bus
  ///////////////////////////////////////////
  logic                Started = 1'b0;
  logic                Dph, OfLsu;                        // a transfer is in its data phase; it is the LSU's, as HPROT[0] said
  logic [PA_BITS+8:0]  Phase, PhaseQ, Xfer;
  logic [2:0]          Left;
  logic                WaitQ, DataWaitQ;
  logic [63:0]         HWDATAQ;
  logic [7:0]          HWSTRBQ;
  logic                IWaits;                            // the IFU's transfer is not on the bus yet
  logic [5:0]          IWait, LWait;                      // cycles with HREADY = 1 that a manager has waited for the other
  assign Phase  = {HTRANS, HWRITE, HSIZE, HBURST, HADDR};
  assign IWaits = IDph & ~(Dph & ~OfLsu);
  always_comb if (~Started) req_reset: assume (reset);    // R1 of CONTRACT.md: the run starts with a reset.  One cycle is enough here
  always_ff @(posedge clk) begin
    Started <= 1'b1;
    if (reset)       {Dph, Left} <= '0;
    else if (HREADY) begin
      Dph <= HTRANS[1];
      if (HTRANS[1]) begin
        {OfLsu, Xfer} <= {HPROT[0], Phase};
        Left <= HTRANS == 2'b11 ? Left - 3'd1 : HBURST == 0 ? 3'd0 : 3'(BEATS-1);
      end
    end
    {WaitQ, DataWaitQ} <= {2{~reset & ~HREADY}} & {HTRANS != 0, Dph & Xfer[PA_BITS+6]};
    {PhaseQ, HWDATAQ, HWSTRBQ} <= {Phase, HWDATA, HWSTRB};
    if (reset)       {IWait, LWait} <= '0;
    else if (HREADY) {IWait, LWait} <= {IWaits ? IWait + 6'd1 : 6'd0, LSUHREADY ? 6'd0 : LWait + 6'd1};
  end

  ///////////////////////////////////////////
  // Theorem
  ///////////////////////////////////////////
  always_comb if (Started & reset) thm_reset: assert (HTRANS == 0);
  always_comb if (Started & ~reset) begin
    // While a manager has a transfer under way, the bus does exactly that transfer, and both see the same HREADY.
    // So HRDATA, which goes to both managers, is the answer to it in the cycle in which the manager takes it.
    if (LDph)           thm_lsu: assert (Dph & OfLsu & Xfer == LXfer & LSUHREADY == HREADY);
    if (IDph & ~IWaits) thm_ifu: assert (Xfer == IXfer & IFUHREADY == HREADY);
    // Only an instruction fetch may have to wait, for the LSU, and then it sees HREADY = 0
    if (IWaits)         thm_ifuwaits: assert (~IFUHREADY & (HTRANS[1] & HREADY & ~HPROT[0] ? Phase == IXfer : (LDph | LSUHTRANS[1])));
    // The bus does nothing else: each transfer on it belongs to one that a manager has under way, and both end together
    if (Dph)            thm_owner: assert (OfLsu ? LDph : IDph);
    if (LSUHREADY | IFUHREADY) thm_ready: assert (HREADY);
    // Write data
    if (Dph & Xfer[PA_BITS+6]) thm_write: assert (OfLsu & HWDATA == LSUHWDATA & HWSTRB == LSUHWSTRB);
    // When both ask in one cycle, the LSU goes first
    if (LSUHTRANS[1] & LSUHREADY) thm_first: assert (Phase == LPhase & HPROT[0]);
    thm_prot: assert (HPROT[3:1] == 3'b001 & ~HMASTLOCK);
    // Neither waits long, counted in cycles with HREADY = 1
    if (IWaits)              thm_time_ifu: assert (IWait < 6'(LSURUN));
    if (HREADY & ~LSUHREADY) thm_time_lsu: assert (LWait < 6'(IFURUN));
    // The rules of AHB for a manager also hold on the bus: bursts are not mixed or broken
    thm_ahb_nobusy: assert (HTRANS != 2'b01);
    if (Left != 0)  thm_ahb_seq:      assert (Phase == {2'b11, Xfer[PA_BITS+6:PA_BITS], Xfer[PA_BITS-1:0] + PA_BITS'(8)} & HPROT[0] == OfLsu);
    else            thm_ahb_noseq:    assert (HTRANS != 2'b11);
    if (WaitQ)      thm_ahb_adrhold:  assert (Phase == PhaseQ);
    if (DataWaitQ)  thm_ahb_datahold: assert (HWDATA == HWDATAQ & HWSTRB == HWSTRBQ);
  end

  ///////////////////////////////////////////
  // Invariant
  ///////////////////////////////////////////
  logic                Arb, ReqQ;                         // the IFU's address phase is saved; the IFU asked in the last cycle
  assign Arb  = ebu.ebufsmarb.CurrState == 1;
  assign ReqQ = ebu.ebufsmarb.IFUReqDelay;
  always_comb if (Started & ~reset) begin
    inv_saved: assert (Arb == IWaits & ebu.ebufsmarb.CurrState <= 1);
    if (Arb)  inv_phase:  assert ({ebu.IFUInput.HTRANSSave, ebu.IFUInput.HWRITESave, ebu.IFUInput.HSIZESave, ebu.IFUInput.HBURSTSave, ebu.IFUInput.HADDRSave} == IXfer
                                  & IXfer[PA_BITS+8 -: 2] == 2'b10 & IWait < LRun & LRun != 0 & Left == LLeft & ILeft == (IXfer[PA_BITS+2 -: 3] == 0 ? 3'd0 : 3'(BEATS-1)));
    if (~Arb) inv_left:   assert ((LLeft == 0 | ILeft == 0) & Left == (LLeft | ILeft) & (ILeft == 0 | ReqQ & Dph & ~OfLsu) & (LLeft == 0 | Dph & OfLsu));
    if (~Arb & ReqQ) inv_noload: assert (~LDph & LLeft == 0 & LWait < IRun);
    inv_run: assert ((~LDph | LRun != 0) & (~IDph | IRun != 0) & LRun <= 6'(LSURUN) & IRun <= 6'(IFURUN));
    if (IDph & IXfer[PA_BITS+2 -: 3] == 0) inv_single: assert (ILeft == 0);
  end

  ///////////////////////////////////////////
  // Covers
  ///////////////////////////////////////////
  logic                Both, Waited, Again;
  logic [2:0]          Gap;                               // cycles without any transfer
  always_ff @(posedge clk) begin
    Gap    <= reset | IFUHTRANS != 0 | LSUHTRANS != 0 | IDph | LDph ? 3'd0 : Gap + 3'(Gap != 7);
    Both   <= ~reset & (Both | IFUHTRANS == 2'b10 & LSUHTRANS == 2'b10);
    Again  <= ~reset & (Again | Both & Gap == 7);
    if (HREADY & HTRANS[1]) Waited <= IWaits & ~HPROT[0];
  end
  always_comb if (Started & ~reset) begin
    cov_both:    cover (IFUHTRANS == 2'b10 & LSUHTRANS == 2'b10 & LSUHWRITE & IFUHBURST != 0);
    cov_behind:  cover (Waited & Dph & ~OfLsu & HREADY);                             // the transfer that waited is done
    cov_burst:   cover (IFUHTRANS == 2'b10 & LSUHTRANS == 2'b11);                    // a fetch comes in the middle of a burst of the LSU
    cov_ifudone: cover (Both & IDph & IXfer[PA_BITS+8 -: 2] == 2'b11 & ILeft == 0 & IFUHREADY);  // a burst of the IFU ends after such a wait
    cov_amo:     cover (IWaits & LDph & ~LXfer[PA_BITS+6] & LSUHTRANS == 2'b10 & LSUHWRITE & HREADY); // read, then write, while the IFU waits
    cov_next:    cover (IDph & ~IWaits & HREADY & LSUHTRANS == 2'b10);               // the LSU starts in the last cycle of a fetch
    cov_slow:    cover (Dph & OfLsu & Xfer[PA_BITS+6] & DataWaitQ & HREADY & IWaits);// a write with wait states, with the IFU waiting
    cov_gap:     cover (Again & IFUHTRANS == 2'b10 & LSUHTRANS == 2'b10);            // both at once, a long pause, and both again
    cov_time_ifu: cover (IWaits & IWait == 6'(LSURUN-1) & HREADY & HTRANS[1] & ~HPROT[0]);
    cov_time_lsu: cover (HREADY & ~LSUHREADY & LWait == 6'(IFURUN-1));
  end
endmodule
