///////////////////////////////////////////
// dmicdc.sv
//
// Written: Jacob Pease jacobpease@protonmail.com
// Created: November 9th, 2026
// Modified:
//
// Purpose: Two-phase (toggle) bundled-data clock-domain crossing
//          between the TCK-side DTM and the clk-side Debug Module
//          Interface (DMI, Debug Spec v1.0 Appendix A.3).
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
// License is distributed on an “AS IS” BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND,
// either express or implied. See the License for the specific language governing permissions
// and limitations under the License.
////////////////////////////////////////////////////////////////////////////////////////////////

// One toggle crosses each way; the payloads are held stable while it is in
// flight, so they cross without synchronizers (bundled data). One access at a
// time. A dmi_reset_ctrl_half on each side runs the isolate/clear/resume
// handshake when either side resets, so leftover toggle edges can't become
// phantom requests. See docs/debug/dmicdc.md for the reset and replay cases.

module dmicdc #(parameter ABITS = 7) (
  // TCK domain (DTM side)
  input  logic                tck,
  input  logic                trstn,        // JTAG TRST, asynchronous
  input  logic                DTMClear,     // dtmhardreset or Test-Logic-Reset entry (one cycle)
  input  logic                ReqSend,      // Update-DR of an accepted read or write (one cycle)
  input  logic [ABITS+34-1:0] dmi,          // {address, data, op} scanned in
  output logic                Busy,         // reported busy (dmistat/op = 3)
  output logic                RspValid,     // response delivered (one cycle)
  output logic [31:0]         RspData,
  output logic [1:0]          RspOp,

  // clk domain (DM side)
  input  logic                clk,
  input  logic                reset,

  // DMI REQUEST
  output logic [ABITS-1:0]    DMIADDR,
  output logic [31:0]         DMIDATA,
  output logic [1:0]          DMIOP,
  input  logic                DMIREADY,     // unused: the DM accepts a request every cycle
  output logic                DMIVALID,

  // DMI RESPONSE
  input  logic [31:0]         DMIRSPDATA,
  input  logic [1:0]          DMIRSPOP,
  /* verilator lint_off UNUSEDSIGNAL */
  output logic                DMIRSPREADY,
  /* verilator lint_on UNUSEDSIGNAL */
  input  logic                DMIRSPVALID
);

  // TCK domain
  logic                Isolate, Clear;
  logic                DTMClearHold;
  logic [1:0]          PhaseOut, EchoOut;
  logic                ClrAck;
  logic                ReqLaunch, ReqNew, ReqDefer, Replay;
  logic                ReplayPend, InFlight;
  logic                TckResetActive, TckResetTail, TckReset;
  logic                Outstanding, LaunchBlocked;
  logic                ReqToggle;
  logic [ABITS+34-1:0] ReqHold;
  logic                AckToggleTck, AckToggleTckPrev;


  // clk domain
  logic                DMIsolate, DMClear;
  logic [1:0]          DMPhase, DMEcho;
  logic                DMClrAck;
  logic                ReqToggleClkMid, ReqToggleClk, ReqToggleClkPrev;
  logic                AckToggle, AckToggleNext, AckEn;

  ///////////////////////////////////////////
  // Reset controller (both sides)
  ///////////////////////////////////////////

  // Hold the DTMClear pulse until the TCK FSM leaves IDLE; a pulse during a
  // running sequence merges into it
  always_ff @(posedge tck, negedge trstn)
    if (~trstn)                 DTMClearHold <= 1'b0;
    else if (DTMClear)          DTMClearHold <= 1'b1;
    else if (PhaseOut != 2'b00) DTMClearHold <= 1'b0;

  // TCK side: TRST forces a sequence through aresetn; DTMClear starts one
  dmi_reset_ctrl_half tckrst (
    .clock(tck), .aresetn(trstn), .reset(1'b0),
    .Start(DTMClearHold), .IsoAck(1'b1), .ClrAck(1'b1),
    .PhaseIn(DMPhase), .EchoIn(DMEcho),
    .Isolate, .Clear, .PhaseOut, .EchoOut
  );

  // Core side: only the system reset starts a sequence
  dmi_reset_ctrl_half dmrst (
    .clock(clk), .aresetn(1'b1), .reset,
    .Start(1'b0), .IsoAck(1'b1), .ClrAck(1'b1),
    .PhaseIn(PhaseOut), .EchoIn(EchoOut),
    .Isolate(DMIsolate), .Clear(DMClear), .PhaseOut(DMPhase), .EchoOut(DMEcho)
  );

  ///////////////////////////////////////////
  // Request: TCK -> clk
  ///////////////////////////////////////////

  // -----------------------------------------
  // TCK-side resets: forget, don't replay
  // -----------------------------------------
  // dtmhardreset, Test-Logic-Reset and TRST forget any outstanding access
  // (spec: dtmhardreset) and are not reported busy. TckReset spans the
  // pending start, the FSM's phases, and the tail until Isolate drops.
  assign TckResetActive = DTMClearHold | (PhaseOut != 2'b00);
  always_ff @(posedge tck, negedge trstn)
    if (~trstn)              TckResetTail <= 1'b1;
    else if (TckResetActive) TckResetTail <= 1'b1;
    else if (~Isolate)       TckResetTail <= 1'b0;
  assign TckReset = TckResetActive | TckResetTail;

  // -----------------------------------------
  // Launch, hold and replay
  // -----------------------------------------
  // An access whose Capture-DR reported not-busy must complete. If a core
  // reset sequence blocks or wipes it, hold it in ReqHold and launch it
  // when the sequence is over; Busy stays high until it completes.
  // InFlight also counts the response cycle, which Isolate may block.
  assign InFlight      = (ReqToggle ^ AckToggleTck) | (AckToggleTck ^ AckToggleTckPrev);
  assign Outstanding   = ReplayPend | (ReqToggle ^ AckToggleTck);
  assign LaunchBlocked = Isolate | DTMClearHold | Outstanding;

  assign ReqNew    = ReqSend & ~LaunchBlocked;  // launch now
  assign ReqDefer  = ReqSend & LaunchBlocked;   // hold for launch after the sequence

  // Nothing can be in flight here: CLEAR reset the toggles (monitor check c)
  assign Replay    = ReplayPend & ~Isolate & ~TckResetActive;
  assign ReqLaunch = ReqNew | Replay;

  // Replay an access a core reset wiped in flight; DTMClear forgets it
  always_ff @(posedge tck, negedge trstn)
    if (~trstn)                                           ReplayPend <= 1'b0;
    else if (DTMClear | Replay)                           ReplayPend <= 1'b0;
    else if (ReqDefer | (Isolate & InFlight & ~TckReset)) ReplayPend <= 1'b1;

  // -----------------------------------------
  // Request crossing
  // -----------------------------------------
  // Payload: sampled by the DM only after a launch has loaded it (trstn must
  // reset the TCK side at power-up); a replay relaunches the value held
  flopen #(ABITS+34) reqholdreg (tck, ReqNew | ReqDefer, dmi, ReqHold);
  assign {DMIADDR, DMIDATA, DMIOP} = ReqHold;

  // Toggle and synchronizers are cleared only in CLEAR, after both sides isolate
  flopenr #(1) reqtogglereg (tck, Clear, ReqLaunch, ~ReqToggle, ReqToggle);
  syncr reqsync (clk, DMClear, ReqToggle,  ReqToggleClk);

  // Edge detector holds while isolated, so a replay launched just before the
  // core leaves isolation waits instead of being lost
  flopenr #(1) reqtoggleprev (clk, DMClear, ~DMIsolate, ReqToggleClk, ReqToggleClkPrev);

  assign DMIVALID = ~DMIsolate & (ReqToggleClk ^ ReqToggleClkPrev);
  assign DMIRSPREADY = 1'b1;   // a response is always accepted

  ///////////////////////////////////////////
  // Response: clk -> TCK
  ///////////////////////////////////////////

  // Capture the response and flip the ack toggle together; dropped while isolated
  assign AckToggleNext = ~AckToggle;
  assign AckEn         = DMIRSPVALID & ~DMIsolate;

  flopenr #(1) acktogglereg (clk, DMClear, AckEn, AckToggleNext, AckToggle);
  flopen #(34) rspdatareg   (clk, AckEn,
                             {DMIRSPDATA, DMIRSPOP},
                             {RspData, RspOp});

  syncr acksync (tck, Clear, AckToggle, AckToggleTck);
  flopr #(1) acktoggleprev (tck, Clear, AckToggleTck, AckToggleTckPrev);

  // DTMClearHold drops a forgotten access's response before Isolate rises
  assign RspValid = ~Isolate & ~DTMClearHold & (AckToggleTck ^ AckToggleTckPrev);
  // During a TCK-side reset only an access held for later launch is busy
  assign Busy     = TckReset ? ReplayPend : LaunchBlocked;

endmodule
