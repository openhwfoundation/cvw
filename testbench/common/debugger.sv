///////////////////////////////////////////
// debugger.sv
//
// Written: Jacob Pease jacob.pease@okstate.edu, James Stine james.stine@okstate.edu
// Modified:
//
// Purpose:
//   Testbench JTAG driver that emulates a RISC-V debugger to exercise the
//   Debug Transport/Module (DTM/DM) via IR/DR scans and DMI transactions.
// Key functions:
//   - Bit-bangs JTAG (TCK/TMS/TDI) and samples TDO with a programmable TCK period.
//   - write_instr(): shifts JTAG instructions (IR) into the DTM.
//   - JTAG_DR class: generic DR read/write (parameterized width).
//   - DMI class (41-bit): convenience tasks to read/write DM registers
//       (dmcontrol, dmstatus, abstractcs, command, data0).
//   - Debugger class: higher-level flows to initialize DTM, enable DM,
//       halt/resume the hart, issue abstract commands, read GPRs/CSRs,
//       and print/verify results.
//   - Testvector harness: parses vectors from a file, drives DMI sequences,
//       and checks responses against expected (pass/fail reporting).
// Operation:
//   On reset deassertion, initializes JTAG/DTM, then runs the testvectors
//   in a loop, comparing FPGA/simulation results and reporting mismatches.
//
// A component of the Wally configurable RISC-V project.
//
// Copyright (C) 2025 Harvey Mudd College & Oklahoma State University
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

module debugger import cvw::*;  #(parameter cvw_t P)(
  input  logic clk, reset,
  output logic tck, tms, tdi,
  output logic trstn,         // active-low TRST ("trst" lines)
  output logic sysreset_req,  // pulse/hold the SoC reset_ext ("sysreset" lines)
  input  logic tdo,
  input string filename,
  output int unsigned DebuggerErrors
);
  // TCK delays come from tcktime at runtime (set by "tck" lines); always
  // a whole, nonzero number of ns, never #0.
  /* verilator lint_off ZERODLY */

  // TCK half-period in time units (whole ns; the testbench has no
  // timescale). A "tck <n>" testvector line changes it until the end of
  // that test. The smallest is 1, which makes TCK 5 times faster than
  // clk (10 ns period). It never changes the system clock.
  localparam int unsigned TCKTIME = 52;
  int unsigned tcktime = TCKTIME;

  // Instruction currently in the DTM's IR, as far as the debugger knows.
  // Raw "ir"/"tlr" testvector lines change it; DMI lines reselect dmi.
  logic [4:0] cur_ir = 5'h11;

  // Run-Test/Idle cycles before each raw scan ("rti <n>" lines). 0 goes
  // from Update-xR straight to Select-DR-Scan.
  int rti_cycles = 1;

  // TRST request, set by jtag_trst(). Verilator doesn't reevaluate
  // combinational logic on a write from the debugger's tasks, and trstn
  // only reaches combinational logic in the DUT (unlike tck, which
  // clocks flops directly). So trstn follows the request through an
  // edge-triggered process, which gets its own trigger.
  logic trstnReq = 1'b1;
  always @(posedge trstnReq, negedge trstnReq) trstn <= trstnReq;

  // Same Verilator trigger as trstn: sysreset_req only reaches
  // combinational logic in the testbench (it is ORed into reset_ext).
  logic sysresetReq = 1'b0;
  always @(posedge sysresetReq, negedge sysresetReq) sysreset_req <= sysresetReq;
  // Set for the whole sysreset task so the initial block's
  // @(negedge reset) does not treat a mid-test core reset as the
  // start of a new test (that would restart the replay forever).
  bit mid_test_reset = 1'b0;

  // "sysresetscan <bit> <len>" (testbench only): pulse reset_ext for
  // <len> TCK cycles, starting at shift bit <bit> of the next raw scan.
  int scan_reset_bit = -1;
  int scan_reset_len = 0;

  // "sysresetafter <clks> <len>" (testbench only): after the next raw
  // scan's Update-xR, take one more TCK edge (so a DMI access is
  // launched), wait <clks> clk cycles with TCK stopped, then pulse
  // reset_ext for <len> clk cycles.
  int after_reset_clks = -1;
  int after_reset_len = 0;

  // ANSII color codes
  string red     = "\033[1;31m"; // Red text
  string green   = "\033[1;32m"; // Green text
  string yellow  = "\033[1;33m"; // Yellow text
  string normal  = "\033[0m";    // Reset to default
  string bold    = "\033[1m";

  //enum logic {RUN, WAIT} debugger_state;

  int unsigned DebuggerErrors_int;

  // -----------------------------------------------------------------
  // DebuggerErrors function for Verilator scoping
  // -----------------------------------------------------------------

  function void setDebuggerErrors(input int unsigned errors);
    DebuggerErrors_int = errors;
  endfunction

  assign DebuggerErrors = DebuggerErrors_int;

  // Setters for the raw-JTAG state, which the Debugger class changes
  // (Verilator can't write module variables directly from a class).
  function void setTckTime(input int unsigned t);
    tcktime = t;
  endfunction

  function void setRtiCycles(input int n);
    rti_cycles = n;
  endfunction

  function void setAfterReset(input int clks, input int len);
    after_reset_clks = clks;
    after_reset_len = len;
  endfunction

  function void setScanReset(input int bitno, input int len);
    scan_reset_bit = bitno;
    scan_reset_len = len;
  endfunction

  function void setCurIr(input logic [4:0] ir);
    cur_ir = ir;
  endfunction

  function logic [4:0] getCurIr();
    return cur_ir;
  endfunction

  function int unsigned getCdcErrors();
    return CdcErrors;
  endfunction

  // ----------------------------------------------------------------
  //  DMI clock-domain-crossing monitor
  // ----------------------------------------------------------------
  // Watches the DTM's TCK side through hierarchical references, so it
  // checks every debug test, not only the ones that try to break it.
  // Failures are added to DebuggerErrors in reportErrors().
  //
  // (a) A DMI op accepted at Update-DR (read or write, no sticky error)
  //     must complete before a Capture-DR reports not-busy: its response
  //     must reach the TCK side (RspValid). Only a deliberate clear
  //     (Test-Logic-Reset, dtmhardreset, TRST) may drop it. A debugger
  //     treats busy as "this scan was ignored, the one before it is
  //     still running", so an op lost after its Capture-DR said not-busy
  //     can't be reported by setting busy later; it has to be carried out.
  //     Catches an op dropped at Update-DR and one wiped in flight.
  // (b) The TCK-side reset FSM starts one isolate/clear sequence per
  //     trigger edge (entering Test-Logic-Reset, or dtmhardreset).
  //     TRST forces ISOLATE directly, so it is not counted.
  // (c) A replay never launches while a request toggle is still in flight
  //     (dmicdc doesn't gate Replay on it: the CLEAR phase is meant to
  //     guarantee it). Launching then would flip ReqToggle back, cancel
  //     the pending edge and lose the access.
  `define CDC_DTM testbench.dut.debug.dtm
  int unsigned CdcErrors = 0;
  logic        CdcOwed = 1'b0, CdcTrigPending = 1'b0, CdcDTMClearQ = 1'b0;

  always @(posedge tck or negedge trstn) begin
    if (~trstn) begin
      CdcOwed        <= 1'b0;
      CdcTrigPending <= 1'b0;
      CdcDTMClearQ   <= 1'b0;
    end else begin
      // (a)
      if (`CDC_DTM.CaptureDMI & CdcOwed & ~`CDC_DTM.Busy & ~`CDC_DTM.Sticky & ~`CDC_DTM.cdc.RspValid) begin
        $display("%sFAILED:%s dmicdc: an accepted DMI op never completed, but a capture reports op=%0d",
                 red, normal, `CDC_DTM.DMIStatus);
        CdcErrors++;
        CdcOwed <= 1'b0;                   // report each lost op once
      end else if (`CDC_DTM.DTMClear | `CDC_DTM.cdc.RspValid)
        CdcOwed <= 1'b0;
      else if (`CDC_DTM.ReqSend)
        CdcOwed <= 1'b1;

      // (c)
      if (`CDC_DTM.cdc.Replay & `CDC_DTM.cdc.InFlight) begin
        $display("%sFAILED:%s dmicdc: replay launched while a request was still in flight",
                 red, normal);
        CdcErrors++;
      end

      // (b)
      CdcDTMClearQ <= `CDC_DTM.DTMClear;
      if (`CDC_DTM.cdc.tckrst.fsm.state == 2'b00 && `CDC_DTM.cdc.tckrst.fsm.nextState == 2'b01) begin
        if (~CdcTrigPending) begin
          $display("%sFAILED:%s dmicdc: TCK-side reset sequence started again with no new trigger",
                   red, normal);
          CdcErrors++;
        end
        CdcTrigPending <= 1'b0;
      end else if (`CDC_DTM.DTMClear & ~CdcDTMClearQ)
        CdcTrigPending <= 1'b1;
    end
  end
  `undef CDC_DTM

  // ----------------------------------------------------------------
  //  Write instruction task.
  // ----------------------------------------------------------------

  // Changing the instructions happens so infrequently that we need
  // only make a single task for this. The only time we may need to
  // revisit this after initializing is if we need to set DMIReset if
  // we encounter the sticky error in the DMI.

  // Task for writing instructions to the DTM
  task write_instr(input logic [4:0] INST);
    logic [11:0] tms_seq;
    logic [11:0] tdi_seq;
    begin
      tms_seq = {4'b0110, 5'b0, 3'b110};
      // Reverse instruction so LSB is first
      tdi_seq = {5'b0, {<<{INST}}, 2'b0};

      // Clock should be idling high, TMS should be low keeping
      // us in the Run-test/Idle state and the input should not
      // be driven.
      tck = 1;
      tms = 0;
      tdi = 0;

      // SelectIR -> CaptureIR -> ShiftIR
      for (int i = 11; i >= 0; i--) begin
        #(tcktime) tck = ~tck; // low
        tms = tms_seq[i];
        tdi = tdi_seq[i];
        #(tcktime) tck = ~tck; // high
      end
    end
  endtask // instr

  // ----------------------------------------------------------------
  // Classes
  // ----------------------------------------------------------------

  // This task must be outside the classes for Verilator. Verilator
  // can't resolve the port scope from inside class tasks.
  task automatic jtag_cycle(input logic tms_i, input logic tdi_i, output logic tdo_o);
    #(tcktime) tck = ~tck;          // go low
    tms = tms_i;
    tdi = tdi_i;
    tdo_o = tdo;
    #(tcktime) tck = ~tck;          // go high
  endtask

  // ----------------------------------------------------------------
  //  Raw JTAG scans (testvector lines "ir", "dr", "tlr")
  // ----------------------------------------------------------------

  // One TCK cycle. TDO changes on the falling edge, so it is sampled
  // just before the rising edge that shifts tdi_i in.
  task automatic jtag_cycle_rise(input logic tms_i, input logic tdi_i, output logic tdo_o);
    #(tcktime) tck = 0;
    tms = tms_i;
    tdi = tdi_i;
    #(tcktime) tdo_o = tdo;
    tck = 1;
  endtask

  // IR or DR scan of width bits (<= 64), starting in Run-Test/Idle or
  // Update-xR and ending in Update-xR. out[k] is the k-th bit shifted
  // out (bit 0 = LSB of the captured value).
  task automatic raw_scan(input bit ir, input int width, input logic [63:0] val,
                          output logic [63:0] out);
    logic o;
    bit   pulsed = 0;
    out = '0;
    repeat (rti_cycles) jtag_cycle_rise(1'b0, 1'b0, o); // Run-Test/Idle
    jtag_cycle_rise(1'b1, 1'b0, o);                     // Select-DR-Scan
    if (ir) jtag_cycle_rise(1'b1, 1'b0, o);             // Select-IR-Scan
    jtag_cycle_rise(1'b0, 1'b0, o);                     // Capture-xR
    jtag_cycle_rise(1'b0, 1'b0, o);                     // capture, -> Shift-xR
    for (int k = 0; k < width; k++) begin
      // "sysresetscan": core reset pulse inside this scan's shift
      if (k == scan_reset_bit) begin
        pulsed = 1;
        mid_test_reset = 1'b1;
        sysresetReq = 1'b1;
      end
      if (k == scan_reset_bit + scan_reset_len) sysresetReq = 1'b0;
      jtag_cycle_rise(k == width - 1, val[k], o);       // last bit -> Exit1-xR
      out[k] = o;
    end
    if (scan_reset_bit >= 0) begin
      sysresetReq = 1'b0;                               // if it outlasted the shift
      scan_reset_bit = -1;
    end
    jtag_cycle_rise(1'b1, 1'b0, o);                     // Update-xR
    if (after_reset_clks >= 0) begin
      jtag_cycle_rise(1'b0, 1'b0, o);                   // Run-Test/Idle: launch
      repeat (after_reset_clks) @(posedge clk);
      pulsed = 1;
      mid_test_reset = 1'b1;
      sysresetReq = 1'b1;
      repeat (after_reset_len) @(posedge clk);
      sysresetReq = 1'b0;
      after_reset_clks = -1;
    end
    if (pulsed) begin
      // Let the initial block see the reset's falling edge first.
      if (reset) @(negedge reset);
      #1 mid_test_reset = 1'b0;
    end
  endtask

  // Test-Logic-Reset by holding TMS high for n TCK cycles (5 by
  // default, which is the least that reaches TLR from any state),
  // then Run-Test/Idle.
  task automatic jtag_tlr(input int n = 5);
    logic o;
    repeat (n) jtag_cycle_rise(1'b1, 1'b0, o);
    jtag_cycle_rise(1'b0, 1'b0, o);
  endtask

  // TRST: pulse trstn low with TMS high and TCK parked high (as probes
  // do), hold it for several clk cycles with no TCK edge (it is
  // asynchronous), then clock TCK with TMS low while it is still low
  // (the reset must win over TMS). Release it and keep clocking TMS low,
  // so the TAP leaves Test-Logic-Reset into Run-Test/Idle. The hold and
  // the clocking after the release are several TCK and clk cycles long
  // on purpose, so that a synchronizer on trstn in either domain (the
  // one that deasserts TapReset in dtm.sv) doesn't change what the test
  // sees. Only clk is read here, never driven.
  task automatic jtag_trst();
    logic o;
    tms = 1;
    #(tcktime) trstnReq = 0;
    repeat (4) @(posedge clk);
    repeat (4) jtag_cycle_rise(1'b0, 1'b0, o);
    trstnReq = 1;
    repeat (4) jtag_cycle_rise(1'b0, 1'b0, o);
    repeat (4) @(posedge clk);
    // TRST starts a ResetCtrl sequence; clock both domains long
    // enough for isolate/clear and the Sync2 filters to finish.
    cdc_wait();
  endtask

  // Clock TCK (TMS low, stay in Run-Test/Idle or TLR-exit idle) and
  // wait on clk long enough for a ResetCtrl sequence to complete.
  // Does not change the system clock period.
  task automatic cdc_wait();
    logic o;
    // A full isolate/clear/post-clear/idle handshake has to cross
    // Sync2 (2-flop + stable-for-2) four times on each side. 16 TCK
    // was just under that budget, and a clk-only wait after that
    // freezes TCK so Isolate can still be high at the next Capture-DR.
    // Keep TCK running (TMS=0: stay in Run-Test/Idle, or leave TLR
    // so DTMClear is not held). The system clock period is unchanged.
    repeat (64) jtag_cycle_rise(1'b0, 1'b0, o);
  endtask

  // Core-side (system) reset, testbench only. "sysreset" pulses
  // reset_ext, waits for the CDC sequence, and leaves the TAP where
  // it was (TRST is the TAP's reset). "sysreset 1" asserts and
  // returns so a later scan can observe dmistat=3; "sysreset 0"
  // deasserts and waits for the handshake to finish.
  task automatic jtag_sysreset(input int hold);
    logic o;
    mid_test_reset = 1'b1;
    if (hold == 1) begin
      sysresetReq = 1;
      repeat (4) @(posedge clk);
      repeat (4) jtag_cycle_rise(1'b0, 1'b0, o);
    end else if (hold == 0) begin
      sysresetReq = 0;
      cdc_wait();
    end else begin
      sysresetReq = 1;
      repeat (8) @(posedge clk);
      sysresetReq = 0;
      cdc_wait();
      mid_test_reset = 1'b0;
    end
    // hold==1 leaves mid_test_reset set until the matching release.
    if (hold == 0) mid_test_reset = 1'b0;
  endtask

  // JTAG_DR Class that generalizes the task of reading and writing
  // to the Test Data Regisers.
  class JTAG_DR #(parameter WIDTH = 32);
    logic [WIDTH-1:0] result;

    task read();
      logic [5 + WIDTH + 2 - 1:0] tms_seq = {5'b01000, {(WIDTH-1){1'b0}}, 1'b1, 2'b10};
      logic sampled_tdo;
      for (int i = 5 + WIDTH + 2 - 1; i >= 0; i--) begin
        jtag_cycle(tms_seq[i], 1'b0, sampled_tdo);
        if ((i < WIDTH + 2) && (i >= 2)) begin
          this.result[WIDTH - i + 2 - 1] = sampled_tdo;
        end
      end
    endtask

    task write(input logic [WIDTH-1:0] val);
      logic [5 + WIDTH + 2 - 1:0] tms_seq = {5'b01000, {(WIDTH-1){1'b0}}, 1'b1, 2'b10};
      logic sampled_tdo;
      for (int i = 5 + WIDTH + 2 - 1; i >= 0; i--) begin
        logic tdi_bit = ((i < WIDTH + 2) && (i >= 2)) ? val[WIDTH - i + 2 - 1] : 1'b0;
        jtag_cycle(tms_seq[i], tdi_bit, sampled_tdo);
        this.result[WIDTH - i + 2 - 1] = sampled_tdo;
      end
    endtask
  endclass

  // Debug Module Interface Abstraction.
  class DMI #(parameter WIDTH = 41);
    logic [WIDTH-1:0] result;

    task read();
      logic [5 + WIDTH + 2 - 1:0] tms_seq = {5'b01000, {(WIDTH-1){1'b0}}, 1'b1, 2'b10};
      logic sampled_tdo;
      for (int i = 5 + WIDTH + 2 - 1; i >= 0; i--) begin
        jtag_cycle(tms_seq[i], 1'b0, sampled_tdo);
        if ((i < WIDTH + 2) && (i >= 2)) begin
          this.result[WIDTH - i + 2 - 1] = sampled_tdo;
        end
      end
    endtask

    task write(input logic [WIDTH-1:0] val);
      logic [5 + WIDTH + 2 - 1:0] tms_seq = {5'b01000, {(WIDTH-1){1'b0}}, 1'b1, 2'b10};
      logic sampled_tdo;
      for (int i = 5 + WIDTH + 2 - 1; i >= 0; i--) begin
        logic tdi_bit = ((i < WIDTH + 2) && (i >= 2)) ? val[WIDTH - i + 2 - 1] : 1'b0;
        jtag_cycle(tms_seq[i], tdi_bit, sampled_tdo);
        this.result[WIDTH - i + 2 - 1] = sampled_tdo;
      end
    endtask

    task read_dmcontrol();
      this.write({7'h10, 32'h0000_0000, 2'b01});
      this.write({7'h10, 32'h0000_0000, 2'b00});
    endtask

    task write_dmcontrol(input logic [31:0] data);
      this.write({7'h10, data, 2'b10});
    endtask

    // DMStatus = 0x11
    task read_dmstatus();
      this.write({7'h11, 32'h0000_0000, 2'b01});
      this.write({7'h11, 32'h0000_0000, 2'b00});
    endtask

    // Command = 0x17
    task read_command();
      this.write({7'h17, 32'h0000_0000, 2'b01});
    endtask

    task write_command(input logic [31:0] data);
      this.write({7'h17, data, 2'b10});
    endtask

    // AbstractCS = 0x16
    task read_abstractcs();
      this.write({7'h16, 32'h0000_0000, 2'b01});
      this.write({7'h16, 32'h0000_0000, 2'b00});
    endtask

    task write_abstractcs(input logic [31:0] data);
      this.write({7'h16, data, 2'b10});
    endtask

    // DATA0 = 0x04
    task read_data0();
      this.write({7'h04, 32'h0000_0000, 2'b01});
      this.write({7'h04, 32'h0000_0000, 2'b00});
    endtask

    task write_data0(input logic [31:0] data);
      this.write({7'h04, data, 2'b10});
    endtask
  endclass

  // Debugger Class

  /* This class is special. It simulates what the debugger is
   * supposed to do as outlined in the RISC-V Debug Specification.
   *
   * - Debugger.initialize():
   *   This initializes the Debug Module by setting DMActive high
   *   then polling for the the setting to take effect.
   *
   * - Debugger.halt():
   *   This sets haltreq high and polls for the halting to have taken
   *   effect in DMStatus before deasserting haltreq.
   *
   * - Debugger.resume():
   *   Sets resumereq high and polls DMStatus for when the processor
   *   resumes.
   *
   * - Debugger.readreg(regno):
   *   Reads a GPR of the user's choice
   *
   * - Debugger.readcsr():
   *   Performs an Abstract Access Register read of a CSR.
   *
   * - Debugger.get_testvectors(filename);
   */

  class Debugger;
    // Primary JTAG Registers
    JTAG_DR #(32) idcode;
    JTAG_DR #(32) dtmcs;
    JTAG_DR #(32) bypass;
    DMI #(41) dmireg;

    // state enum
    typedef enum {IDLE, DMREG_READ, DMREG_WRITE, ABSTRACT_READ, ABSTRACT_WRITE, DATA0_READ, DATA1_READ} debugger_state;
    debugger_state state;

    // Need to store these to allow exceptions for certain values during assertions
    logic [6:0] last_addr;
    logic [15:0] last_abstract_reg;
    logic [2:0]  last_aarsize;

    // Raw JTAG lines, each run just before DMI testvector [vecidx]
    typedef struct {
      string       kind;     // "ir", "dr", "tlr", "trst", "sysreset", "sysresetscan", "sysresetafter", "cdcwait", "tck", "rti"
      int          width;    // scan width, or the tck/rti argument
      logic [63:0] tdi, expected, mask, alt, altmask;
      int          vecidx;
      string       text;
    } rawop_t;
    rawop_t rawops[$];

    // For running testvectors instead of the encapsulated tests.
    logic [40:0] testvectors[$];
    logic [40:0] expected_outputs[$];
    logic [40:0] cmpmask[$];   // response bits compared ("x " = none, mask= data bits)
    bit          sameflag[$];  // compare data to the previous Wally response at this addr
    bit          strict;       // "#pragma strict": no knownExceptions

    // Error tracking
    int          error_locations[$];
    logic [31:0] same_data [0:127];
    bit          same_seen [0:127];

    // Get the last resume for triggering error read out.
    int          endIndex;

    function new();
      state = IDLE;
      idcode = new();
      dtmcs = new();
      dmireg = new();
      bypass = new();
    endfunction

    // Confirm the DTM is working
    task initialize();
      jtag_trst();
      this.bypass.write(32'hffffffff);

      write_instr(5'b00001);
      this.idcode.read();
      assert(this.idcode.result == 32'h1002AC05)
      else $display("IDCODE was corrupted: 0x%0h", this.idcode.result);

      // Reading DTMCS value
      write_instr(5'b10000);
      this.dtmcs.read();
      assert(this.dtmcs.result == 32'h00100071)
      else $display("Something is wrong with DTMCS on reset and capture: dtmcs = 0x%0h", this.dtmcs.result);

      // Set instruction DMI
      write_instr(5'b10001);
      setCurIr(5'h11);
    endtask

    task init_dm();
      // Set DMActive
      this.dmireg.write_dmcontrol(32'h0000_0001);
      this.dmireg.read_dmcontrol();
      assert(this.dmireg.result[33:2] == 32'h0000_0001) $display("DMActive was set");
      else $display("Failed to write to DMActive");

      // Read DMControl
      this.dmireg.read_dmcontrol();
      assert(this.dmireg.result[33:2] == 32'h0000_0001) $display("DMControl: 0x%8h, CORRECT", this.dmireg.result[33:2]);
      else $display("DMControl = 0x%8h, FAILED", this.dmireg.result[33:2]);

      // Read AbstractCS
      this.dmireg.read_abstractcs();
      assert(this.dmireg.result[33:2] == 32'h0000_0001) $display("AbstractCS: 0x%8h, CORRECT", this.dmireg.result[33:2]);
      else $display("AbstractCS: 0x%8h, FAILED", this.dmireg.result[33:2]);
    endtask

    // Halt the processor, and confirm halted
    task halt();
      this.dmireg.read_dmcontrol();
      this.dmireg.write_dmcontrol(32'h8000_0000 | this.dmireg.result[33:2]);
      this.dmireg.read_dmstatus();

      assert(|(this.dmireg.result[33:2] & 32'h0000_0300)) $display("Hart Halted. DMStatus = 0x%8h, CORRECT", this.dmireg.result[33:2]);
      else $display("Hart not halted. DMStatus = 0x%8h, FAILED", this.dmireg.result[33:2]);

      this.dmireg.read_dmcontrol();
      this.dmireg.write_dmcontrol(32'h7fff_ffff & this.dmireg.result[33:2]);
      this.dmireg.read_dmcontrol();

      assert(|(this.dmireg.result[33:2] & 32'h8000_0000) == 0) $display("Haltreq de-asserted. DMControl = 0x%8h, CORRECT", this.dmireg.result[33:2]);
      else $display("Haltreq NOT de-asserted. DMControl = 0x%8h, FAILED", this.dmireg.result[33:2]);
    endtask

    // Resume the processor, and confirm resume
    task resume();
      this.dmireg.read_dmcontrol();
      this.dmireg.write_dmcontrol(32'h4000_0000 | this.dmireg.result[33:2]);

      this.dmireg.read_dmstatus();
      assert(|(this.dmireg.result[33:2] & 32'h0000_0c00)) $display("Hart resumed! DMStatus = 0x%8h, CORRECT", this.dmireg.result[33:2]);
      else $display("Hart not resumed. DMStatus = 0x%8h, FAILED", this.dmireg.result[33:2]);

      this.dmireg.read_dmcontrol();
      this.dmireg.write_dmcontrol(32'hbfff_ffff & this.dmireg.result[33:2]);
      this.dmireg.read_dmcontrol();

      assert(|(this.dmireg.result[33:2] & 32'h4000_0000) == 0) $display("Resumereq de-asserted. DMControl = 0x%8h, CORRECT", this.dmireg.result[33:2]);
      else $display("Resumereq NOT de-asserted. DMControl = 0x%8h, FAILED", this.dmireg.result[33:2]);
    endtask

    task command(input logic [31:0] cmd);
      this.dmireg.write_command(cmd);
      this.dmireg.read_data0();
      $display("COMMAND: Data0:\n  op: 0b%2b,\n  data: 0x%8h,\n  addr: 0x%2h", this.dmireg.result[1:0], this.dmireg.result[33:2], this.dmireg.result[40:34]);
    endtask

    task read_abstractcs();
      this.dmireg.read_abstractcs();
      $display("AbstractCS: op: 0b%2b, data: 0x%8h, addr: 0x%2h", this.dmireg.result[1:0], this.dmireg.result[33:2], this.dmireg.result[40:34]);
    endtask

    task readreg(input logic [4:0] regno);
      // 32'h0020_0301
      this.dmireg.write_command({16'h0022, 11'b0001_0000_000, regno});
      this.dmireg.read_data0();
      $display("GPR: Data0:\n  op: 0b%2b,\n  data: 0x%8h,\n  addr: 0x%2h", this.dmireg.result[1:0], this.dmireg.result[33:2], this.dmireg.result[40:34]);
    endtask

    task readcsr(input logic [11:0] regno);
      this.dmireg.write_command({16'h0022, 4'b0, regno});
      this.read_abstractcs();
      this.dmireg.read_data0();
      $display("CSR: Data0 =\n  op: 0b%2b,\n  data: 0x%8h,\n  addr: 0x%2h\n", this.dmireg.result[1:0], this.dmireg.result[33:2], this.dmireg.result[40:34]);
    endtask

    // TESTVECTOR READING. Reading testvectors grabbed from openocd.log
    // Returns 1 if vectors were loaded and the debugger should run.
    // Returns 0 (idle) when no testvector file was requested: ordinary
    // ELF / fpga runs on DEBUG_SUPPORTED configs must not be disturbed.
    // A requested file that is missing or empty is a hard failure.
    function bit get_testvectors(string filename);
      string line;
      string items[$];
      int    file;

      testvectors = {};
      expected_outputs = {};

      if (filename.len() == 0 || filename == "none") begin
        $display("Debugger: no testvector file; debugger idle.");
        return 0;
      end

      file = $fopen(filename, "r");
      if (file == 0) begin
        $display("FAIL: Debugger cannot open testvector file %s", filename);
        $fatal(1, "Debugger: missing testvector file %s", filename);
      end

      testvectors = {};
      expected_outputs = {};
      cmpmask = {};
      sameflag = {};
      rawops = {};
      strict = 0;
      setTckTime(TCKTIME);
      setRtiCycles(1);
      while (!$feof(file)) begin
        if ($fgets(line, file) != 0) begin
          bit dontcompare;
          if (line.substr(0, 13) == "#pragma strict") begin
            strict = 1;
            continue;
          end
          // Allow comments and whitespace
          if (line[0] == "#" | line[0] == " " | line[0] == "\n") begin
            continue;
          end
          // "x " marks a vector whose response is not compared
          dontcompare = (line[0] == "x" & line[1] == " ");
          if (dontcompare) line = line.substr(2, line.len() - 1);

          // Split needs to be a function with side effects apparently
          // because the old way of returning a Queue was not
          // compatible with Verilator.
          split(line, " ", items);

          // Raw JTAG lines: "ir|dr <width> <tdi>[ -> <tdo> mask=<m>[ alt=<v>/<m>]]",
          // "tlr [<n>]", "trst", "sysreset [<0|1>]", "sysresetscan <bit> <len>",
          // "sysresetafter <clks> <len>",
          // "cdcwait", "tck <n>", "rti <n>"
          if (items[0] == "ir" | items[0] == "dr" | items[0] == "tlr" |
              items[0] == "tck" | items[0] == "rti" | items[0] == "trst" |
              items[0] == "sysreset" | items[0] == "sysresetscan" |
              items[0] == "sysresetafter" |
              items[0] == "cdcwait") begin
            rawop_t r;
            r.kind = items[0];
            r.width = (items.size() > 1) ? items[1].atoi() : 0;
            r.tdi = '0; r.expected = '0; r.mask = '0; r.alt = '0; r.altmask = '0;
            if (items.size() > 2) begin
              if (items[0] == "sysresetscan" | items[0] == "sysresetafter")
                r.tdi = 64'(items[2].atoi()); // <len>, decimal
              else void'($sscanf(items[2], "%h", r.tdi));
            end
            if (!dontcompare & items.size() > 5) begin
              void'($sscanf(items[4], "%h", r.expected));
              void'($sscanf(items[5].substr(5, items[5].len() - 1), "%h", r.mask));
              if (items.size() > 6)
                void'($sscanf(items[6].substr(4, items[6].len() - 1), "%h/%h", r.alt, r.altmask));
            end
            r.vecidx = testvectors.size();
            r.text = (line[line.len() - 1] == "\n") ? line.substr(0, line.len() - 2) : line;
            rawops.push_back(r);
            continue;
          end

          cmpmask.push_back(dontcompare ? 41'b0 : {41{1'b1}});

          // These values must be converted to the right bit widths
          // for Verilator.
          this.testvectors.push_back(
            {7'(items[2].substr(1, 2).atohex()),
            32'(items[1].atohex()),
            op_decode(items[0], 0)}
          );

          this.expected_outputs.push_back(
            {7'(items[6].substr(1, 2).atohex()),
            32'(items[5].atohex()),
            op_decode(items[4], 1)}
          );

          // Optional "mask=<hex>": compare only these data bits
          if (items.size() > 7 && items[7].substr(0, 4) == "mask=")
            cmpmask[cmpmask.size()-1][33:2] = 32'(items[7].substr(5, 12).atohex());

          sameflag.push_back(1'b0);
          if ((items.size() > 7 && items[7] == "same") ||
              (items.size() > 8 && items[8] == "same"))
            sameflag[sameflag.size()-1] = 1'b1;
        end
      end

      $fclose(file);

      if (testvectors.size() == 0) begin
        $display("FAIL: Debugger testvector file %s has no vectors", filename);
        $fatal(1, "Debugger: empty testvector file %s", filename);
      end
      return 1;

      // foreach (this.testvectors[i]) begin
      //    $display("testvector[%0d]:\n  addr: %2h, data: %8h, op: %2b", i, this.testvectors[i][40:34], this.testvectors[i][33:2], this.testvectors[i][1:0]);
      // end
    endfunction

    function void changeState(logic [40:0] testvector);
      logic [6:0]  addr;
      logic [31:0] data;
      logic [1:0]  op;
      addr = testvector[40:34];
      data = testvector[33:2];
      op = testvector[1:0];
      case (state)
        IDLE: if (addr == 7'h17) begin
          // Currently only support Abstract Register Commands, so no
          // check for Abstract command type is present.
          if (data[16]) begin // Checking for WRITE signal
            state = IDLE;
          end else begin
            state = ABSTRACT_READ;
          end
        end else if (addr != 7'h00 & op == 2'b01) begin
          state = DMREG_READ;
        end else begin
          state = IDLE;
        end

        ABSTRACT_READ: begin
          if (addr == 7'h04 & op == 2'b01) begin
            state = DATA0_READ;
          end else if (addr == 7'h05 & op == 2'b01) begin
            state = DATA1_READ;
          end else begin
            state = ABSTRACT_READ;
          end
        end

        DATA0_READ: begin
          if (addr == 7'h00 & op == 2'b00) begin
            state = IDLE;
          end else if (addr == 7'h05 & op == 2'b01) begin
            state = DATA1_READ;
          end else begin
            state = DATA0_READ;
          end
        end

        DATA1_READ: begin
          if (addr == 7'h00 & op == 2'b00) begin
            state = IDLE;
          end else begin
            state = DATA1_READ;
          end
        end

        DMREG_READ: begin
          if (addr == 7'h00 & op == 2'b00) begin
            state = IDLE;
          end else begin
            // This should never happen. Immediately upon issuing a
            // read the data should be fed out of the JTAG interface
            // immediately before doing anything else. If this state
            // is reached, it means we'll be stuck here.
            state = DMREG_READ;
          end
        end

        default: state = IDLE;
      endcase
    endfunction

    /*
     knownExceptions

     Checks the results of Debug Module register and Abstract Register
     Reads. If any difference is a known and acceptable difference
     between Spike and Wally, it allows the assertion to pass.
     */
    function logic knownExceptions(logic [40:0] expected, logic [40:0] actual);
      logic result;
      // $display("last_addr = %2h", last_addr);
      if (state == DATA0_READ | state == DATA1_READ) begin
        case (last_abstract_reg)
          16'h7b0: begin
            // Do not check any unimplemented features for now
            if ((expected[33:2] & 32'hFFFF_F3EF) == (actual[33:2] & 32'hFFFF_F3EF)) begin
              result = 1;
            end else begin
              result = 0;
            end
          end

          // Ignoring trigger module read differences for now.

          //tdata
          16'h7a1: begin
            result = 1;
          end

          // tselect
          16'h7a0: begin
            result = 1;
          end

          16'h7a4: begin
            result = 1;
          end

          16'h0300: begin
            // Spike does not set mstatus.FS Dirty on abstract FPR
            // writes; Wally does.  Debug Spec v1.0 section 3.7.1.1
            // states "If write is set and transfer is set, then copy
            // data from the arg0 region of data into the register
            // specified by regno, and perform any side effects that
            // occur when this register is written from M-mode."
            if ((expected[33:2] & ~32'h0000_6000) == (actual[33:2] & ~32'h0000_6000))
              result = 1;
            else
              result = 0;
          end

          default:  begin
            result = 0;
          end
        endcase

      end else if (state == DMREG_READ | state == ABSTRACT_READ) begin
        case (last_addr)
          7'h10: begin
            if (expected[31:2] == actual[31:2]) begin
              // Spike is not spec compliant with halt request. Halt
              // request is WARZ, but Spike returns it as 1 after it
              // has been asserted.
              result = 1;
            end else begin
              result = 0;
            end
          end

          7'h11: begin
            if (expected[33:8] == actual[33:8] & expected[6] == actual[6]) begin
              // Ignore hasresethaltreq differences. Spike doesn't seem to implement it.
              result = 1;
            end else begin
              // case(last_abstract_reg)
              //   // Ignore fails in DMSTATUS when trying to read
              //   // Trigger Module registers, as this is a known
              //   // difference until Trigger Modules are implemented.
              //   16'h7a0: begin
              //     result = 1;
              //   end
              //   16'h7a1: result = 1;
              //   default: result = 0;
              result = 0;
              // endcase
            end
          end

          7'h12: begin
            result = 1; // This is not implemented yet, so forgive it for now.
          end

          // The case where the AbstractCS register is read during the
          // Abstract Register Read process. Spike actually asserts
          // the busy signal for a regular Abstract Access Register
          // GPR read because Spike uses a program buffer to perform
          // those accesses.
          7'h16: begin
            // $display("HERE");
            if (expected[14] != actual[14]) begin
              result = 1;
            end else if (last_aarsize == 3'd3 & P.XLEN == 32 & (expected[12:10] != 3'd2)) begin
              // Had to add this case because Spike wants to report a
              // cmderr of 3 (exception) on Abstract Accesss Register
              // reads that set aarsize to 64 bits on a 32 bit
              // configuration. This also needs to be investigated.
              result = 1;
            end else begin
              case(last_abstract_reg)
                // Ignore fails in DMSTATUS when trying to read
                // Trigger Module registers, as this is a known
                // difference until Trigger Modules are implemented.
                16'h7a0, 16'h7a1, 16'h7a4: result = 1;
                default: result = 0;
              endcase
            end
          end

          default: result = 0;
        endcase
      end

      return result;
    endfunction

    // Primary workhorse task
    /* This function is responsible for feeding testvectors from a
     file across the JTAG interface. It has several features.
     - Checks for known exceptions to the assert statements.
     - Updates the state of the debugger, telling us if we're doing an
       abstract register read or simply reading a DM register.
     - Asserts that the expected output, obtained from using OpenOCD
       and Spike, matches the output that Wally gives.
     */
    task run_testvectors();
      logic exception;
      int   rp;        // next raw JTAG line
      // Reset errors back to zero
      error_locations = {};
      setDebuggerErrors(0);
      foreach (same_seen[j]) same_seen[j] = 1'b0;
      this.getEndVector();
      rp = 0;
      foreach (testvectors[i]) begin
        // Raw JTAG lines that come before this DMI vector
        while (rp < rawops.size() && rawops[rp].vecidx == i) begin
          this.run_rawop(rawops[rp], rp);
          rp++;
        end
        if (getCurIr() != 5'h11) begin // a raw IR scan or TLR changed the IR
          write_instr(5'h11);
          setCurIr(5'h11);
        end

        if (i == endIndex - 1) begin
          this.reportErrors();
        end

        if (i > 0) begin
          last_addr = testvectors[i-1][40:34];
          if (last_addr == 7'h17) begin
            last_abstract_reg = testvectors[i-1][17:2];
            last_aarsize      = testvectors[i-1][24:22];
          end
        end

        this.dmireg.write(testvectors[i]);

        // Uncomment the following lines in order to see every
        // testvector in the log output.

        // $display("\n");
        // $display("\033[1mtestvector\033[0m[%0d]: \033[1m addr:\033[0m %2h, data: %8h, op: %2b", i, this.testvectors[i][40:34], this.testvectors[i][33:2], this.testvectors[i][1:0]);

        if (state == DATA0_READ | state == DATA1_READ | state == DMREG_READ | state == ABSTRACT_READ) begin
          exception = ~strict & this.knownExceptions(this.expected_outputs[i], this.dmireg.result);
        end

        // Update State after using the previous state to determine exception value
        this.changeState(testvectors[i]);

        // "same": compare this response's data to the previous Wally
        // response from the same DM register, not to Spike. The
        // capturing scan is a NOP (request addr 00); key off the
        // register in the expected response (and, when recording,
        // off the address of the preceding read).
        if (sameflag[i]) begin
          logic [6:0] saddr;
          string red    = "\033[1;31m";
          string normal = "\033[0m";
          saddr = expected_outputs[i][40:34];
          if (!same_seen[saddr]) begin
            $display("%sFAILED:%s same-check at vector %0d has no earlier Wally response from addr %2h",
                     red, normal, i, saddr);
            error_locations.push_back(i);
          end else if (this.dmireg.result[33:2] != same_data[saddr]) begin
            $display("%sFAILED:%s Wally response changed at addr %2h (duplicated side effect?)",
                     red, normal, saddr);
            $display("  Previous[%0d] data = %8h", i, same_data[saddr]);
            $display("  Actual[%0d]   data = %8h", i, this.dmireg.result[33:2]);
            error_locations.push_back(i);
          end
        end

        // Record NOP captures that complete a read. Do not use the
        // request address (00 on a capturing NOP) and do not record
        // write echoes, which would overwrite the value tv_same needs.
        if (i > 0 && testvectors[i][1:0] == 2'b00 && testvectors[i-1][1:0] == 2'b01) begin
          same_data[testvectors[i-1][40:34]] = this.dmireg.result[33:2];
          same_seen[testvectors[i-1][40:34]] = 1'b1;
        end

        // Assert that the output should equal what Spike outputs.
        assert(((this.dmireg.result ^ expected_outputs[i]) & cmpmask[i]) == '0 | exception | i == 0 | sameflag[i]) begin
          string green   = "\033[1;32m"; // Green text
          string normal  = "\033[0m";    // Reset to default
          exception = 0;

          // Uncomment the following lines to see all matching expected outputs.
          // $display("%sMATCHES%s", green, normal);
          // $display("  Expected[%0d] = \033[1m addr:\033[0m %2h, data: %8h, op: %2b", i, this.expected_outputs[i][40:34], this.expected_outputs[i][33:2], this.expected_outputs[i][1:0]);
          // $display("  Actual[%0d] =  addr: %2h, data: %8h, op: %2b", i, this.dmireg.result[40:34], this.dmireg.result[33:2], this.dmireg.result[1:0]);
        end else begin
          string red     = "\033[1;31m"; // Red text
          string normal  = "\033[0m";    // Reset to default
          $display("%sFAILED:%s Wally does not match Spike.", red, normal);
          // Report both the expected and actual results
          $display("  Expected[%0d] = \033[1m addr:\033[0m %2h, data: %8h, op: %2b", i, this.expected_outputs[i][40:34], this.expected_outputs[i][33:2], this.expected_outputs[i][1:0]);
          $display("  Actual[%0d] =  addr: %2h, data: %8h, op: %2b", i, this.dmireg.result[40:34], this.dmireg.result[33:2], this.dmireg.result[1:0]);
          error_locations.push_back(i);
        end
      end
      // Raw lines after the last DMI vector (vecidx == size)
      while (rp < rawops.size()) begin
        this.run_rawop(rawops[rp], rp);
        rp++;
      end
    endtask

    // Run one raw JTAG line and compare its TDO under the mask.
    task run_rawop(rawop_t r, int idx);
      logic [63:0] out;
      string red    = "\033[1;31m"; // Red text
      string normal = "\033[0m";    // Reset to default
      case (r.kind)
        "tck": setTckTime(r.width);
        "rti": setRtiCycles(r.width);
        "tlr": begin
          jtag_tlr(r.width > 0 ? r.width : 5);
          setCurIr(5'h01); // IDCODE
        end
        "trst": begin
          jtag_trst();
          setCurIr(5'h01); // IDCODE
        end
        "sysreset": jtag_sysreset(r.width == 0 && r.text == "sysreset" ? -1 : r.width);
        "sysresetscan": setScanReset(r.width, int'(r.tdi));
        "sysresetafter": setAfterReset(r.width, int'(r.tdi));
        "cdcwait": cdc_wait();
        default: begin
          raw_scan(r.kind == "ir", r.width, r.tdi, out);
          if (r.kind == "ir") setCurIr(5'(r.tdi >> (r.width - 5))); // last 5 bits in
          if (((out ^ r.expected) & r.mask) != '0 &&
              !(r.altmask != '0 && ((out ^ r.alt) & r.altmask) == '0)) begin
            $display("%sFAILED:%s raw JTAG scan %0d (before DMI vector %0d): %s",
                     red, normal, idx, r.vecidx, r.text);
            $display("  Expected = %h mask %h%s", r.expected, r.mask,
                     r.altmask != '0 ? $sformatf(" (or %h mask %h)", r.alt, r.altmask) : "");
            $display("  Actual   = %h", out);
            error_locations.push_back(r.vecidx);
          end
        end
      endcase
    endtask

    function void getEndVector();
      logic [6:0] addr;
      logic [31:0] data;
      int          endVector;
      int          i;
      for (i = testvectors.size() - 1; i >= 0; i--) begin
        addr = testvectors[i][40:34];
        data = testvectors[i][33:2];
        if (data[30] & addr == 7'h10) begin
          endIndex = i;
          return;
        end
      end
    endfunction

    function void reportErrors();
      //DebuggerErrors = error_locations.size();
      setDebuggerErrors(error_locations.size() + getCdcErrors());
      if (getCdcErrors() > 0)
        $display("dmicdc monitor errors: %0d", getCdcErrors());
      if (error_locations.size() > 0) begin
        $display("errors: %d", error_locations.size());
        $display("Number of errors: %d. The following testvector indices had errors.", error_locations.size());
        foreach (error_locations[i]) begin
          $display("%d", error_locations[i]);
        end
      end
    endfunction
  endclass

  // ----------------------------------------------------------------
  // THE TESTS
  // ----------------------------------------------------------------

  // Debug Commands
  initial begin
    static JTAG_DR #(32) idcode = new();
    static JTAG_DR #(32) dtmcs = new();
    static DMI dmireg = new();
    static Debugger debugger = new();

    // Park JTAG pins: TCK high, TMS high (TAP stays in Test-Logic-Reset).
    // TAP is also held in reset by system reset; these pins stay parked for
    // the whole sim when the debugger is idle.
    tck = 1'b1;
    tms = 1'b1;
    tdi = 1'b0;
    trstn = 1'b1;
    trstnReq = 1'b1;
    sysreset_req = 1'b0;
    sysresetReq = 1'b0;

    fork : debugger_main
      begin
        forever begin
          @(negedge reset);
          if (mid_test_reset) continue; // mid-test sysreset, keep going
          disable fork;

          fork
            begin : debug_sequence
              if (debugger.get_testvectors(filename)) begin
                debugger.initialize();
                debugger.run_testvectors();
              end
            end
          join_none
        end
      end
    join_none
  end


  /* verilator lint_on ZERODLY */
endmodule

// typedef string stringarr[];
// No native split function in System Verilog. This function splits the lines
function automatic void split(string str, string delimiter, ref string result[$]);
  string temp = "";
  int strlen = str.len();
  result = '{};

  for (int i = 0; i <= strlen; i++) begin
    if (str[i] == delimiter[0] || (i == strlen && temp.len() != 0) || str[i] == "\n") begin
      result.push_back(temp);
      temp = "";
    end else begin
      temp = {temp, str[i]};
    end
  end

  if (temp.len() != 0)
    result.push_back(temp);
endfunction

function automatic logic isAbstractCommand(input logic [40:0] testvector);
  if ((testvector[40:34] == 7'h17) & (testvector[33:33-8+1] == 8'h0)) begin
    return 1'b1;
  end
  return 1'b0;
endfunction

function automatic logic [1:0] op_decode(string op_str, logic response);
  if (response) begin
    if (op_str == "+") begin
      return 2'b00;
    end else if (op_str == "b") begin
      return 2'b11;
    end else begin
      return 2'b01; // reserved
    end
  end else begin
    if (op_str == "r") begin
      return 2'b01;
    end else if (op_str == "w") begin
      return 2'b10;
    end else if (op_str == "-") begin
      return 2'b00;
    end else begin
      return 2'b11;
    end
  end
  return 2'b00;
endfunction
