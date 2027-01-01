///////////////////////////////////////////
// busfsm.sv
//
// Written:  Rose Thompson rose@rosethompson.net 29 December 2021
// Modified:
//
// Purpose: AHB bus state machine for single transfers.
//
// Documentation: RISC-V System on Chip Design
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwfoundation/cvw
//
// Copyright (C) 2021-26 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// HCLK and clk must be the same clock!
module busfsm #(
  parameter logic READ_ONLY
)(
  input  logic       HCLK,
  input  logic       HRESETn,

  // IEU interface
  input  logic       Stall,        // Core pipeline is stalled
  input  logic       Flush,        // Pipeline stage flush. Prevents bus transaction from starting
  input  logic [1:0] BusRW,        // Memory operation read/write control: 10: read, 01: write
  input  logic       BusAtomic,    // Uncached atomic memory operation
  output logic       CaptureEn,    // Enable updating the Fetch buffer with valid data from HRDATA
  output logic       BusStall,     // Bus is busy with an in flight memory operation
  output logic       BusCommitted, // Bus is busy with an in flight memory operation and it is not safe to take an interrupt
  // AHB control signals
  input  logic       HREADY,       // AHB peripheral ready
  output logic [1:0] HTRANS,       // AHB transaction type, 00: IDLE, 10 NON_SEQ
  output logic       HWRITE        // AHB 0: Read operation 1: Write operation
);

  typedef enum logic [2:0] {ADR_PHASE, DATA_PHASE, MEM3, ATOMIC_READ_DATA_PHASE, ATOMIC_PHASE} busstatetype;
  typedef enum logic [1:0] {AHB_IDLE = 2'b00, AHB_BUSY = 2'b01, AHB_NONSEQ = 2'b10, AHB_SEQ = 2'b11} ahbtranstype;

  busstatetype CurrState, NextState;

  always_ff @(posedge HCLK)
    if (~HRESETn | Flush) CurrState <= ADR_PHASE;
    else                  CurrState <= NextState;

  always_comb begin
    case (CurrState)
      ADR_PHASE:  if (HREADY & |BusRW)          NextState = DATA_PHASE; // exclusion-tag: busfsm-adr-request
                  else                          NextState = ADR_PHASE;
      DATA_PHASE: if (HREADY & BusAtomic)       NextState = ATOMIC_READ_DATA_PHASE; // exclusion-tag: busfsm-data-atomic
                  else if (HREADY & ~BusAtomic) NextState = MEM3; // exclusion-tag: busfsm-data-done
                  else                          NextState = DATA_PHASE;
      ATOMIC_READ_DATA_PHASE: if (HREADY)       NextState = ATOMIC_PHASE; // exclusion-tag: busfsm-atomic-start
                  else                          NextState = ATOMIC_READ_DATA_PHASE;
      ATOMIC_PHASE: if (HREADY)                 NextState = MEM3;
                    else                        NextState = ATOMIC_PHASE; // exclusion-tag: busfsm-atomic-end
      MEM3:       if (Stall)                    NextState = MEM3; // exclusion-tag: busfsm-mem3-hold
                  else                          NextState = ADR_PHASE;
      default:                                  NextState = ADR_PHASE;
    endcase
  end

  assign BusStall = (CurrState == ADR_PHASE & |BusRW) |
//                  (CurrState == DATA_PHASE & ~BusRW[0]); // possible optimization here.  fails uart test, but i'm not sure the failure is valid.
                    (CurrState == ATOMIC_PHASE) |
                    (CurrState == ATOMIC_READ_DATA_PHASE) |
                    (CurrState == DATA_PHASE);

  assign BusCommitted = (CurrState != ADR_PHASE) & ~(READ_ONLY & CurrState == MEM3);

  assign HTRANS = (CurrState == ADR_PHASE & HREADY & |BusRW & ~Flush) |
                  (CurrState == ATOMIC_READ_DATA_PHASE & BusAtomic & HREADY) ? AHB_NONSEQ : AHB_IDLE;
  assign HWRITE = (BusRW[0] & ~BusAtomic) | (CurrState == ATOMIC_READ_DATA_PHASE & BusAtomic);

  assign CaptureEn = CurrState == DATA_PHASE;

endmodule
