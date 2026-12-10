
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
  input  logic              StallW,
  // CSR access
  input  logic              CSRSWriteM, CSRMWriteM,
  input  logic [11:0]       CSRAdrM,
  input  logic [P.XLEN-1:0] CSRWriteValM,
  output logic [P.XLEN-1:0] CSRTReadValM,
  output logic              IllegalCSRTAccessM,        // not an Sdtrig CSR
  // privilege and context
  input  logic [1:0]        PrivilegeModeW,
  input  logic [P.XLEN-1:0] SATP_REGW,                 // ASID
  // traps
  input  logic              InstrValidM, InstrValidNotFlushedM,
  input  logic              TrapM, InterruptM, ExceptionM, mretM,
  input  logic              MTrapM, STrapM,            // trap into M and S mode
  input  logic [4:0]        CauseM,
  // Memory stage matches
  input  logic [P.XLEN-1:0] PCM, IEUAdrM, WriteDataM,
  input  logic [31:0]       InstrOrigM,
  input  logic [2:0]        Funct3M,
  input  logic [1:0]        MemRWM,
  input  logic [3:0]        CMOpM,
  input  logic              FpLoadStoreM,
  // Writeback stage load data matches
  input  logic              InstrValidW,
  input  logic [P.XLEN-1:0] IEUAdrW,
  input  logic [P.LLEN-1:0] ReadDataW,
  input  logic [2:0]        Funct3W,
  input  logic [1:0]        MemRWW,
  input  logic [3:0]        CMOpW,
  input  logic              FpLoadStoreW,
  // breakpoints
  output logic              InstrTriggerM,             // execute, icount, itrigger, or etrigger
  output logic              ZeroTvalTriggerM,          // icount, itrigger, or etrigger: xtval = 0
  output logic              DataTriggerM,              // load/store
  output logic              WStageTriggerM,            // load data
  output logic [P.XLEN-1:0] WStageTvalM,               // load data xtval
  output logic              TriggerM                   // any breakpoint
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
  logic [3:0]                TypeM[P.NUM_TRIGGERS];
  logic [P.NUM_TRIGGERS-1:0] ChainedM;
  logic [P.NUM_TRIGGERS-1:0] MatchM, SetPendingM, FireM, WStageTrigger;

  ///////////////////////////////////////////
  // CSRs
  ///////////////////////////////////////////

  csrt #(P) csrt(.clk, .reset, .CSRSWriteM, .CSRMWriteM, .CSRAdrM, .CSRWriteValM,
    .MTrapM, .StallW, .mretM, .MatchM, .SetPendingM, .FireM, .WStageTrigger,
    .CSRTReadValM, .IllegalCSRTAccessM,
    .TDATA1_REGW, .TypeM, .ChainedM, .TDATA2_REGW, .TDATA3_REGW, .TCONTROL_REGW, .SCONTEXT_REGW, .MCONTEXT_REGW);

  ///////////////////////////////////////////
  // Trigger match
  ///////////////////////////////////////////

  trigger #(P) trigger(.clk, .reset, .PrivilegeModeW, .SATP_REGW, .InstrValidM, .InstrValidNotFlushedM,
    .TrapM, .InterruptM, .ExceptionM, .CauseM, .StallW, .STrapM,
    .PCM, .IEUAdrM, .WriteDataM, .InstrOrigM, .ReadDataW, .Funct3M, .MemRWM, .CMOpM,
    .IEUAdrW, .Funct3W, .MemRWW, .CMOpW, .InstrValidW, .FpLoadStoreM, .FpLoadStoreW,
    .TDATA1_REGW, .TypeM, .ChainedM, .TDATA2_REGW, .TDATA3_REGW, .TCONTROL_REGW, .SCONTEXT_REGW, .MCONTEXT_REGW,
    .MatchM, .SetPendingM, .FireM, .WStageTrigger, .InstrTriggerM, .ZeroTvalTriggerM, .DataTriggerM, .WStageTriggerM, .WStageTvalM, .TriggerM);

endmodule
