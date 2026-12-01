
///////////////////////////////////////////
// sdtrig.sv
//
// Written: David_Harris@hmc.edu 14 March 2026 & Pclark@hmc.edu 10 Nov 2026
// Modified:
//
// Purpose: Sdtrig debug trigger extension
//          Wrapper connecting the CSRs (csrt) to the trigger match logic (trigger)
//
// Documentation: RISC-V System on Chip Design
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwfoundation/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

module sdtrig  import cvw::*;  #(parameter cvw_t P) (
  input  logic              clk, reset,
  input  logic              CSRSWriteM, CSRMWriteM,    // CSR write from S or M mode
  input  logic [11:0]       CSRAdrM,                   // CSR address
  input  logic [P.XLEN-1:0] CSRWriteValM,              // CSR write value
  input  logic [1:0]        PrivilegeModeW,            // current privilege mode
  input  logic [P.XLEN-1:0] SATP_REGW,                 // ASID for textra
  input  logic              InstrValidM, InstrValidNotFlushedM,
  input  logic              TrapM, InterruptM, ExceptionM,
  input  logic              StallW, mretM,
  input  logic [1:0]        NextPrivilegeModeM,        // privilege mode after trap
  input  logic [4:0]        CauseM,                    // trap cause for itrigger/etrigger
  input  logic              CommittedF,                // fetch on bus; no etrigger
  input  logic [P.XLEN-1:0] PCM, IEUAdrM, WriteDataM,  // mcontrol6 match values
  input  logic [31:0]       InstrM, InstrOrigM,        // decompressed and original instruction
  input  logic [P.LLEN-1:0] ReadDataW,                 // load data
  input  logic [2:0]        Funct3M,                   // load/store size
  input  logic [1:0]        MemRWM,                    // load, store or AMO
  output logic [P.XLEN-1:0] CSRTReadValM,              // Sdtrig CSR read value
  output logic              IllegalCSRTAccessM,        // not an Sdtrig CSR
  output logic              InstrTriggerM,             // instruction breakpoint
  output logic              DataTriggerM,              // load/store breakpoint
  output logic              TriggerM                   // either breakpoint: squash the access
);

  ///////////////////////////////////////////
  // Signals
  ///////////////////////////////////////////

  logic [P.XLEN-1:0]         TDATA1_REGW[P.NUM_TRIGGERS];
  logic [P.XLEN-1:0]         TDATA2_REGW[P.NUM_TRIGGERS];
  logic [P.XLEN-1:0]         TDATA3_REGW[P.NUM_TRIGGERS];
  logic [P.XLEN-1:0]         TCONTROL_REGW;
  logic [P.XLEN-1:0]         SCONTEXT_REGW;
  logic [P.XLEN-1:0]         MCONTEXT_REGW;
  logic [P.NUM_TRIGGERS-1:0] MatchM, SetPendingM, FireM;

  ///////////////////////////////////////////
  // CSRs
  ///////////////////////////////////////////

  csrt #(P) csrt(.clk, .reset, .CSRSWriteM, .CSRMWriteM, .CSRAdrM, .CSRWriteValM,
    .TrapM, .StallW, .mretM, .NextPrivilegeModeM, .MatchM, .SetPendingM, .FireM,
    .CSRTReadValM, .IllegalCSRTAccessM,
    .TDATA1_REGW, .TDATA2_REGW, .TDATA3_REGW, .TCONTROL_REGW, .SCONTEXT_REGW, .MCONTEXT_REGW);

  ///////////////////////////////////////////
  // Trigger match
  ///////////////////////////////////////////

  trigger #(P) trigger(.PrivilegeModeW, .SATP_REGW, .InstrValidM, .InstrValidNotFlushedM,
    .TrapM, .InterruptM, .ExceptionM, .CauseM, .CommittedF,
    .PCM, .IEUAdrM, .WriteDataM, .InstrM, .InstrOrigM, .ReadDataW, .Funct3M, .MemRWM,
    .TDATA1_REGW, .TDATA2_REGW, .TDATA3_REGW, .TCONTROL_REGW, .SCONTEXT_REGW, .MCONTEXT_REGW,
    .MatchM, .SetPendingM, .FireM, .InstrTriggerM, .DataTriggerM, .TriggerM);

endmodule
