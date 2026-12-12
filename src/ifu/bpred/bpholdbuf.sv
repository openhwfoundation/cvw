///////////////////////////////////////////
// bpholdbuf.sv
//
// Written:  Rose Thompson rose@rosethompson.net 11 December 2026
// Modified:
//
// Purpose: Lets a branch predictor table use a single-ported SRAM.
//          Updates from the Memory stage are held in a small flop buffer and written
//          to the SRAM only in cycles when Fetch does not need the read port (ReadF low):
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
  input  logic                     ReadF,        // the SRAM must be read this cycle for the next Fetch PC
  input  logic [$clog2(DEPTH)-1:0] RdIdxNextF,   // index read for the next Fetch PC
  input  logic [$clog2(DEPTH)-1:0] RdIdxF,       // index of the Fetch PC whose read data is being used
  output logic [WIDTH-1:0]         TableRdF,     // table contents for RdIdxF, including buffered updates
  // update
  input  logic                     WriteM,
  input  logic [$clog2(DEPTH)-1:0] WrIdxM,
  input  logic [WIDTH-1:0]         WrDataM,
  output logic                     BPBorrowF,    // buffer is full and another update is arriving: stall Fetch for one cycle
  // single-ported SRAM
  output logic                     RAMce, RAMwe,
  output logic [$clog2(DEPTH)-1:0] RAMAdr,
  output logic [WIDTH-1:0]         RAMDin,
  input  logic [WIDTH-1:0]         RAMDout
);

  localparam IW = $clog2(DEPTH);

  // Entry 0 is the oldest.  Valid entries are packed toward entry 0.
  logic [ENTRIES-1:0]  Valid, ValidPop, ValidNext;
  logic [IW-1:0]       Idx[ENTRIES-1:0], IdxPop[ENTRIES-1:0], IdxNext[ENTRIES-1:0];
  logic [WIDTH-1:0]    Data[ENTRIES-1:0], DataPop[ENTRIES-1:0], DataNext[ENTRIES-1:0];
  logic [ENTRIES-1:0]  MatchPop, Ins, FwdMatch;
  logic [WIDTH-1:0]    FwdData[ENTRIES-1:0];
  logic                EnqM, Drain, Coalesce, FullPop;
  logic                Clobbered, ClobberedNext;
  logic [WIDTH-1:0]    HoldRd, HoldNext, TableBase, FwdRd;

  assign EnqM = WriteM & ~StallW & ~FlushW;
  // The port is free whenever this SRAM is not read for the next Fetch PC.
  assign Drain = ~ReadF & Valid[0] & ~reset;
  assign BPBorrowF = Valid[ENTRIES-1] & WriteM;

  // Remove the oldest entry when it drains, then insert the update.
  // An update to an index already in the buffer overwrites that entry.
  // If the buffer is still full (the borrow was suppressed by a flush), the update replaces the newest entry.
  assign FullPop = ValidPop[ENTRIES-1];
  for (genvar i = 0; i < ENTRIES; i++) begin : entry
    if (i < ENTRIES-1) begin : shift
      assign ValidPop[i] = Drain ? Valid[i+1] : Valid[i];
      assign IdxPop[i]   = Drain ? Idx[i+1]   : Idx[i];
      assign DataPop[i]  = Drain ? Data[i+1]  : Data[i];
    end else begin : last
      assign ValidPop[i] = Valid[i] & ~Drain;
      assign IdxPop[i]   = Idx[i];
      assign DataPop[i]  = Data[i];
    end
    assign MatchPop[i] = ValidPop[i] & (IdxPop[i] == WrIdxM);

    if (i == ENTRIES-1) begin : newest
      if (i == 0) assign Ins[i] = EnqM & (Coalesce | FullPop | ~ValidPop[i]);
      else        assign Ins[i] = EnqM & (Coalesce ? MatchPop[i] : FullPop | (~ValidPop[i] & ValidPop[i-1]));
    end else if (i == 0) begin : oldest
      assign Ins[i] = EnqM & (Coalesce ? MatchPop[i] : ~ValidPop[i]);
    end else begin : middle
      assign Ins[i] = EnqM & (Coalesce ? MatchPop[i] : ~ValidPop[i] & ValidPop[i-1]);
    end

    assign ValidNext[i] = ValidPop[i] | Ins[i];
    assign IdxNext[i]   = Ins[i] ? WrIdxM  : IdxPop[i];
    assign DataNext[i]  = Ins[i] ? WrDataM : DataPop[i];

    flop #(IW)    IdxReg(clk, IdxNext[i], Idx[i]);
    flop #(WIDTH) DataReg(clk, DataNext[i], Data[i]);

    // Forward buffered updates that the SRAM does not have yet.  Coalescing keeps at most one match.
    assign FwdMatch[i] = Valid[i] & (Idx[i] == RdIdxF);
    assign FwdData[i]  = Data[i] & {WIDTH{FwdMatch[i]}};
  end
  assign Coalesce = |MatchPop;
  flopr #(ENTRIES) ValidReg(clk, reset, ValidNext, Valid);

  // A write changes the SRAM output, so hold the read for PCF across drains until Fetch reads again.
  // A drain while Fetch advances to another bank clobbers an output that PCF no longer uses.
  assign ClobberedNext = Drain | (Clobbered & StallF);
  flopr #(1) ClobberedReg(clk, reset, ClobberedNext, Clobbered);
  assign HoldNext = (Idx[0] == RdIdxF) ? Data[0] : TableBase;
  flopen #(WIDTH) HoldReg(clk, Drain, HoldNext, HoldRd);
  assign TableBase = Clobbered ? HoldRd : RAMDout;

  or_rows #(ENTRIES, WIDTH) FwdOr(.a(FwdData), .y(FwdRd));
  assign TableRdF = (|FwdMatch) ? FwdRd : TableBase;

  assign RAMce  = ReadF | reset | Drain;
  assign RAMwe  = Drain;
  assign RAMAdr = Drain ? Idx[0] : RdIdxNextF;
  assign RAMDin = Data[0];

endmodule
