///////////////////////////////////////////
// warmresetinjector.sv
//
// Written: Rose Thompson and GitHub Copilot 30 December 2026
//
// Purpose: Inject and check directed SoC resets requested by warmreset.S.
//
// A component of the Wally configurable RISC-V project.
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

module warmresetinjector (
  input  logic        clk, reset, Clear, Running, EndTest,
  input  string       ElfFilename,
  input  logic [31:0] InstrM,
  input  logic        InstrRetired,
  input  logic        IAccess, IFetch, DFetch, DWriteback,
  input  logic        IHit, IMiss, IStall, IStallConditions, IInvalidate, IResetDelay,
  input  logic        HRESETn, DBeatCntReset,
  output logic        WarmReset, WarmResetStall, WarmResetPass
);
  localparam string TestSuffix = "/warmreset.elf";
  typedef enum logic [2:0] {WARM_HIT, IFILL, DFILL, WRITEBACK, DONE} phase_t;
  phase_t Phase;
  logic Active, Armed;
  logic [2:0] ResetCycles;
  logic [6:0] Hits;

  assign Active = ElfFilename.len() >= TestSuffix.len() &&
                  ElfFilename.substr(ElfFilename.len()-TestSuffix.len(), ElfFilename.len()-1) == TestSuffix;
  assign WarmReset = Active && ResetCycles != 0;
  assign WarmResetStall = WarmReset && Phase == IFILL;
  assign WarmResetPass = !Active || (Phase == DONE && (&Hits));

  always_ff @(posedge clk) begin
    if (Clear) begin
      Phase <= WARM_HIT;
      Armed <= 0;
      ResetCycles <= 0;
      Hits <= '0;
    end else if (Active && Running) begin
      if (ResetCycles != 0) ResetCycles <= ResetCycles - 1'b1;
      else if (!reset && Phase != DONE) begin
        // sltiu x0, x0, 0x52a requests another reset after each reboot.
        if (InstrRetired && InstrM == 32'h52a03013) Armed <= 1;
        if (Armed && ((Phase == WARM_HIT && IAccess && IHit && !IStallConditions) ||
                      (Phase == IFILL && IFetch) || (Phase == DFILL && DFetch) ||
                      (Phase == WRITEBACK && DWriteback))) begin
          case (Phase)
            WARM_HIT:  Phase <= IFILL;
            IFILL:     Phase <= DFILL;
            DFILL:     Phase <= WRITEBACK;
            WRITEBACK: Phase <= DONE;
            default:   Phase <= DONE;
          endcase
          Armed <= 0;
          ResetCycles <= 6;
        end
      end

      // The I$ write bit and CMOpM are tied low, so both address selectors have the
      // same non-masking condition for resetDelay. The remaining bits sample the reset edge.
      if (Phase != WARM_HIT) begin
        if (IAccess && IResetDelay && !IMiss) Hits[1:0] <= 2'b11;
        if (reset && IAccess && IStall && !IStallConditions && !IInvalidate) Hits[2] <= 1;
        if (!HRESETn && !DBeatCntReset) Hits[3] <= 1;
        if (reset && IFetch) Hits[4] <= 1;
        if (reset && DFetch) Hits[5] <= 1;
        if (reset && DWriteback) Hits[6] <= 1;
      end
    end
    if (Active && EndTest)
      $display("Directed warm reset coverage: %07b (expected 1111111), phase %0d (expected %0d)", Hits, Phase, DONE);
  end
endmodule
