///////////////////////////////////////////
// bpholdbuf.sv
//
// Written:  Rose Thompson rose@rosethompson.net 11 December 2026
// Modified:
//
// Purpose: Lets a branch predictor table use a single-ported SRAM.
//          Updates from the Memory stage are held in a small flop buffer and written
//          to the SRAM only in cycles when Fetch does not need the read port (BPReadF low):
//          whenever Fetch is stalled, and, for a banked table, whenever Fetch reads another bank.
//          If the buffer is full when another update arrives, the predictor borrows a
//          Fetch cycle (BPBorrowF) to drain it.
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwfoundation/cvw
//
// Copyright (C) 2021-26 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
//
// Licensed under the Solderpad Hardware License v 2.1 (the “License”); you may not use this file
// except in compliance with the License, or, at your option, the Apache License version 2.0. You
// may obtain a copy of the License at
//
// https://solderpad.org/licenses/SHL-2.1/
//
// Unless required by applicable law or agreed to in writing, any work distributed under the
// License is distributed on an “AS IS” BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either
// express or implied. See the License for the specific language governing permissions and
// limitations under the License.
////////////////////////////////////////////////////////////////////////////////////////////////

module bpholdbuf #(parameter DEPTH = 1024,
                   parameter WIDTH = 2,
                   parameter ENTRIES = 2) (
  input  logic                     clk, reset,
  input  logic                     StallF, StallW, FlushW,
  // read
  input  logic                     BPReadBankNextF,  // the next Fetch PC reads this bank
  input  logic [$clog2(DEPTH)-1:0] BPReadIndexNextF, // index read for the next Fetch PC
  input  logic [$clog2(DEPTH)-1:0] BPReadIndexF,     // index of the Fetch PC whose read data is being used
  output logic [WIDTH-1:0]         BPReadDataF,      // table contents for BPReadIndexF, including buffered updates
  // update
  input  logic                     BPBankWrongM,
  input  logic [$clog2(DEPTH)-1:0] BPWriteIndexM,
  input  logic [WIDTH-1:0]         BPWriteDataM,
  output logic                     BPBorrowF,        // buffer is full and another update is arriving: stall Fetch for one cycle
  // single-ported SRAM
  output logic                     RAMce, RAMwe,
  output logic [$clog2(DEPTH)-1:0] RAMAdr,
  output logic [WIDTH-1:0]         RAMDin,
  input  logic [WIDTH-1:0]         RAMDout
);

  localparam INDEX_BITS = $clog2(DEPTH);

  // Coalescing keeps every buffered index unique, so entries may sit in any slot.  An age matrix
  // tracks their order so the oldest drains first, keeping recent updates in the buffer to coalesce.
  // The matrix stores one flop per pair of entries, ENTRIES*(ENTRIES-1)/2 in all: with the default
  // 2 entries it reduces to a single age bit (Older[1][0], set when entry 0 is older), and with 1 entry to none.
  // Stalls, flushes, and reset enter only at the entry and SRAM enables.
  logic [ENTRIES-1:0]          Older[ENTRIES-1:0];     // Older[row][col]: entry col was written before entry row
  logic [ENTRIES-1:0]          OlderBit[ENTRIES-1:0];  // flops for Older[row][col], col < row
  logic [ENTRIES-1:0]          Valid, Match, DrainSel, FreeSel, InsertSel, Insert, Clear, FwdMatch;
  logic [INDEX_BITS-1:0]       Index[ENTRIES-1:0], IndexSel[ENTRIES-1:0];
  logic [WIDTH-1:0]            Data[ENTRIES-1:0], DataSel[ENTRIES-1:0], FwdData[ENTRIES-1:0];
  logic [INDEX_BITS-1:0]       DrainIndex;
  logic [WIDTH-1:0]            DrainData;
  logic                        EnqueueM, Drain, MatchAny, Full;
  logic                        BPReadF;
  logic                        RAMDoutStale;
  logic [WIDTH-1:0]            HoldRead, HoldReadNext, TableBase, FwdRead;

  assign Full      = &Valid;
  assign MatchAny  = |Match;
  assign BPBorrowF = Full & BPBankWrongM;

  // The oldest valid entry drains next.  A new update overwrites the entry with the same index,
  // else takes the lowest free entry.  If the buffer is full (the borrow was suppressed by a flush),
  // the update takes the entry that drains next, so it is lost only if that entry does not drain.
  // Every write makes its entry the youngest.
  for (genvar row = 0; row < ENTRIES; row++) begin : age
    for (genvar col = 0; col < ENTRIES; col++) begin : pair
      if (col < row) begin : lower
        flopenr #(1) OlderReg(clk, reset, Insert[row] | Insert[col], Insert[row], OlderBit[row][col]);
        assign Older[row][col] = OlderBit[row][col];
      end else if (col == row) begin : diag
        assign OlderBit[row][col] = 1'b0;
        assign Older[row][col]    = 1'b0;
      end else begin : upper
        assign OlderBit[row][col] = 1'b0;
        assign Older[row][col]    = ~OlderBit[col][row];
      end
    end
    assign DrainSel[row] = Valid[row] & ~|(Older[row] & Valid);
  end
  priorityonehot #(ENTRIES) freesel(.a(~Valid), .y(FreeSel));
  assign InsertSel = MatchAny ? Match : Full ? DrainSel : FreeSel;

  assign EnqueueM = BPBankWrongM & ~StallW & ~FlushW;
  // The SRAM must be read this cycle for the next Fetch PC.
  assign BPReadF  = ~StallF & BPReadBankNextF;
  // The port is free whenever this SRAM is not read for the next Fetch PC.
  assign Drain    = ~BPReadF & (|Valid);

  for (genvar slot = 0; slot < ENTRIES; slot++) begin : entry
    assign Match[slot]  = Valid[slot] & (Index[slot] == BPWriteIndexM);
    assign Insert[slot] = EnqueueM & InsertSel[slot];
    assign Clear[slot]  = Drain & DrainSel[slot];

    // An insert wins over a drain of the same entry: the SRAM gets the old data and the entry keeps the new.
    flopenr #(1)          ValidReg(clk, reset, Insert[slot] | Clear[slot], Insert[slot], Valid[slot]);
    flopen  #(INDEX_BITS) IndexReg(clk, Insert[slot], BPWriteIndexM, Index[slot]);
    flopen  #(WIDTH)      DataReg(clk, Insert[slot], BPWriteDataM, Data[slot]);

    assign IndexSel[slot] = Index[slot] & {INDEX_BITS{DrainSel[slot]}};
    assign DataSel[slot]  = Data[slot] & {WIDTH{DrainSel[slot]}};

    // Forward buffered updates that the SRAM does not have yet.  Indices are unique, so at most one matches.
    assign FwdMatch[slot] = Valid[slot] & (Index[slot] == BPReadIndexF);
    assign FwdData[slot]  = Data[slot] & {WIDTH{FwdMatch[slot]}};
  end
  or_rows #(ENTRIES, INDEX_BITS) DrainIndexOr(.a(IndexSel), .y(DrainIndex));
  or_rows #(ENTRIES, WIDTH)      DrainDataOr(.a(DataSel), .y(DrainData));

  // A write changes the SRAM output, so hold the read for PCF across drains until Fetch reads again.
  // A drain while Fetch advances to another bank clobbers an output that PCF no longer uses.
  flopenr #(1) RAMDoutStaleReg(clk, reset, Drain | ~StallF, Drain, RAMDoutStale);
  assign HoldReadNext = (DrainIndex == BPReadIndexF) ? DrainData : TableBase;
  flopen #(WIDTH) HoldReadReg(clk, Drain, HoldReadNext, HoldRead);
  assign TableBase = RAMDoutStale ? HoldRead : RAMDout;

  or_rows #(ENTRIES, WIDTH) FwdOr(.a(FwdData), .y(FwdRead));
  assign BPReadDataF = (|FwdMatch) ? FwdRead : TableBase;

  assign RAMce  = BPReadF | reset | Drain;
  assign RAMwe  = Drain & ~reset;
  assign RAMAdr = Drain ? DrainIndex : BPReadIndexNextF;
  assign RAMDin = DrainData;

endmodule
