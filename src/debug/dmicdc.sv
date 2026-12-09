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


// Only one 1-bit toggle crosses in each direction. The request and
// response payloads are held stable in their source domain while the
// toggle is in flight, so they are sampled directly by the other
// domain without synchronizers (bundled data). One request may be in
// flight at a time; Busy is high from launch until the response
// is delivered to TCK (it is low in the RspValid cycle).
//
// Request:  TCK: ReqToggle flips  -> clk: DMIVALID one-cycle pulse
// Response: clk: AckToggle flips on DMIRSPVALID -> TCK: RspValid pulse
//
// Reset: TRST and the core reset are decoupled, so either side can be
// reset or cleared while a transfer is in flight. A
// dmi_reset_ctrl_half in each domain walks both sides through
// isolate, then clear, then resume:
//
//   * reset_b is asynchronous and forces ISOLATE, so the other side
//     sees the request even if this side's clock is stopped. On TCK
//     that is TRST (trstn); on the core it is the system reset.
//   * DTMClear is a synchronous start request (Test-Logic-Reset
//     without TRST, or dtmhardreset). The one-cycle pulse is held
//     until the FSM accepts it (Start && Echo == IDLE).
//   * Isolate stops new traffic on both sides before any handshake
//     flop is cleared: TCK blocks ReqLaunch and suppresses RspValid;
//     the core ignores the request edge detector and will not flip
//     AckToggle. Busy stays high so dmistat = 3 for the sequence.
//   * Clear then resets the toggle path, including the two-flop
//     synchronizers, so a leftover edge cannot become a phantom
//     request or a duplicated abstract command.
//
// The Echo path is required: the initiator advances only when the
// other side has finished the same phase (dmi_reset_fsm.sv,
// ISOLATE/CLEAR/POST_CLEAR). That is the two-way handshake.

module dmicdc #(parameter ABITS = 7) (
  // TCK domain (DTM side)
  input  logic                tck,
  input  logic                trstn,        // asynchronous TCK-side reset_b (TRST)
  input  logic                DTMClear,     // synchronous start (TLR or dtmhardreset)
  input  logic                ReqSend,      // one-TCK-cycle strobe to launch a request
  input  logic [ABITS+34-1:0] dmi,          // scanned {address, data, op}; sampled on launch
  output logic                Busy,         // request in flight, or a reset sequence
  output logic                RspValid,     // one-TCK-cycle pulse when the response arrives
  output logic [31:0]         RspData,
  output logic [1:0]          RspOp,

  // clk domain (DM side)
  input  logic                clk,
  input  logic                reset,

  // DMI REQUEST
  output logic [ABITS-1:0]    DMIADDR,
  output logic [31:0]         DMIDATA,
  output logic [1:0]          DMIOP,
  output logic                DMIREADY,
  output logic                DMIVALID,

  // DMI RESPONSE
  input  logic [31:0]         DMIRSPDATA,
  input  logic [1:0]          DMIRSPOP,
  /* verilator lint_off UNUSEDSIGNAL */
  input  logic                DMIRSPREADY,  // unused: the DM doesn't backpressure for now
  /* verilator lint_on UNUSEDSIGNAL */
  input  logic                DMIRSPVALID
);

  // TCK domain
  logic                Isolate, Clear;
  logic                Start, StartHold;
  logic [1:0]          PhaseOut, EchoOut;
  logic                ClrAck;
  logic                ReqLaunch;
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

  // Latch a one-cycle (or short) start request until the local FSM
  // leaves IDLE, which is when Start is accepted. TRST clears the
  // latch: reset_b already started the sequence.
  always_ff @(posedge tck, negedge trstn)
    if (~trstn)                 StartHold <= 1'b0;
    else if (DTMClear)          StartHold <= 1'b1;
    else if (PhaseOut != 2'b00) StartHold <= 1'b0;

  assign Start = StartHold;

  dmi_reset_ctrl_half tckrst (
    .clock(tck), .reset_b(trstn),
    .Start, .IsoAck(1'b1), .ClrAck(1'b1),
    .PhaseIn(DMPhase), .EchoIn(DMEcho),
    .Isolate, .Clear, .PhaseOut, .EchoOut
  );

  // The core has no synchronous clear request; its reset_b is the
  // (active-high) system reset, inverted for ResetCtrl.
  dmi_reset_ctrl_half dmrst (
    .clock(clk), .reset_b(~reset),
    .Start(1'b0), .IsoAck(1'b1), .ClrAck(1'b1),
    .PhaseIn(PhaseOut), .EchoIn(EchoOut),
    .Isolate(DMIsolate), .Clear(DMClear), .PhaseOut(DMPhase), .EchoOut(DMEcho)
  );

  ///////////////////////////////////////////
  // Request: TCK -> clk
  ///////////////////////////////////////////

  // Launch only when idle. Isolate blocks a launch for the whole
  // reset sequence, including the cycles after Clear has already
  // dropped the in-flight Busy term.
  assign ReqLaunch = ReqSend & ~Busy & ~Isolate;

  // Payload (hold) register. No reset: the DM only samples it on
  // DMIVALID, which can't occur until after a launch has loaded it.
  flopen #(ABITS+34) reqholdreg (tck, ReqLaunch, dmi, ReqHold);
  assign {DMIADDR, DMIDATA, DMIOP} = ReqHold;

  // Toggle and its synchronizer. Cleared only in the CLEAR phase,
  // after both sides have isolated, so a mid-flight edge cannot
  // appear as a new request on the other side.
  flopenr #(1) reqtogglereg (tck, Clear, ReqLaunch, ~ReqToggle, ReqToggle);

  // TCK -> clk synchronizer
  syncr reqsync (clk, DMClear, ReqToggle,  ReqToggleClk);
  flopr #(1) reqtoggleprev (clk, DMClear, ReqToggleClk, ReqToggleClkPrev);

  assign DMIVALID = ~DMIsolate & (ReqToggleClk ^ ReqToggleClkPrev);

  // The CDC can always take a response; the DM answers the cycle after
  // DMIVALID and never applies backpressure.
  assign DMIREADY = 1'b1;

  ///////////////////////////////////////////
  // Response: clk -> TCK
  ///////////////////////////////////////////

  // Capture the response and flip the ack toggle on the same edge.
  // The response register holds until the next accepted DMIRSPVALID.
  // Isolate/Clear drop an in-flight DM response so it cannot come
  // out as RspValid after the crossing is cleared.
  assign AckToggleNext = ~AckToggle;
  assign AckEn         = DMIRSPVALID & ~DMIsolate;

  flopenr #(1) acktogglereg (clk, DMClear, AckEn, AckToggleNext, AckToggle);
  flopen #(34) rspdatareg   (clk, AckEn,
                             {DMIRSPDATA, DMIRSPOP},
                             {RspData, RspOp});

  // clk -> TCK Synchronizer
  syncr acksync (tck, Clear, AckToggle, AckToggleTck);
  flopr #(1) acktoggleprev (tck, Clear, AckToggleTck, AckToggleTckPrev);

  assign RspValid = ~Isolate & (AckToggleTck ^ AckToggleTckPrev);
  assign Busy     = Isolate | (ReqToggle ^ AckToggleTck);

endmodule
