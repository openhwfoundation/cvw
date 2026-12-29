///////////////////////////////////////////
// walk_rank.sv
//
// Purpose: How many cycles a page-table walk still needs at most.  For lsu_walk.sv, and for a bound on progress of the core
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// Rank counts this cycle and all later ones until the walker is back in IDLE, but only cycles in which the bus is ready for the LSU (LSUHREADY).
// In state FAULT with CommittedF = 1 the walker waits for a fetch, and the cycles in which the bus is ready for the IFU count instead.
// ExternalStall does not hold the walker, so Rank also falls in cycles with ExternalStall = 1.
// ACCESS: an access of the walker, with both bursts.  The cache contract (Time) says less than 19 stalled cycles; the last cycle is not stalled.
// FETCH: fetch_time of walk_rules.sv, proved in ifu_walk.sv

module walk_rank #(parameter ACCESS = 20, FETCH = 10) (
  input  logic [3:0] Walker, First,                    // state of hptw.sv, and the first state of a walk in this paging mode
  input  logic       DTLBWalkPending, ITLBWalkPending,
  input  logic       UpdateDA, Valid,                  // of the entry in state LEAF
  input  logic [3:0] DState,                           // cachefsm.sv
  input  logic [2:0] LBus, Beat,                       // buscachefsm.sv: state and BeatCountDelayed
  input  logic       CommittedF,
  input  logic [3:0] FetchAge,                         // counted cycles since CommittedF rose
  output logic [8:0] Walk,                             // a whole walk: 85 for Sv39, 106 for Sv48, 127 for Sv57
  output logic [8:0] Rank
);
  localparam logic [3:0] LEAF = 10, IDLE = 11, UPDATE_PTE = 12, FAULT = 13;
  localparam LAST  = ACCESS + 2;                       // LEAF, the write of A and D, and LEAF again
  localparam LEVEL = ACCESS + 1;
  logic [8:0]        Access, This;
  always_comb
    case (DState)
      4'd0:    Access = LBus == 1 ? 9'd2 : LBus == 4 ? 9'd1 : 9'(ACCESS);                     // uncached: DATA, MEM3
      4'd2:    Access = LBus == 6 ? 9'(ACCESS - 2) - 9'(Beat) : 9'(ACCESS - 1);               // write back the victim
      4'd1:    Access = LBus == 5 ? 9'd10 - 9'(Beat) : 9'd11;                                 // read the line
      4'd3:    Access = 9'd2;
      default: Access = 9'd1;
    endcase
  // states 0 to 9 are L0_ADR, L0_RD, L1_ADR, ..., L4_RD
  always_comb
    if (Walker < LEAF)              This = 9'(LEVEL) * 9'(Walker[3:1]) + 9'(LAST) + (Walker[0] ? Access : 9'(LEVEL));
    else if (Walker == LEAF)        This = ~Valid ? 9'(FETCH + 2) : UpdateDA ? 9'(LAST) : 9'd1;
    else if (Walker == UPDATE_PTE)  This = Access + 9'd1;
    else if (Walker == FAULT)       This = 9'd1 + (CommittedF ? 9'(FETCH) - 9'(FetchAge) : 9'd0);
    else                            This = 9'd0;
  assign Walk = 9'(LEVEL) * (9'(First[3:1]) + 9'd1) + 9'(LAST);
  assign Rank = This + (Walker != FAULT & Walker != IDLE & DTLBWalkPending & ITLBWalkPending ? Walk : 9'd0);     // then the walk for the fetch
endmodule
