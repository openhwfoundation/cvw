///////////////////////////////////////////
// pmp_any.sv
//
// Purpose: Takes the place of src/mmu/pmpchecker.sv: any fault of the kind of the access, and the same one while nothing changes
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////


// pmp_equiv.sv says which fault it is.  The proof that uses this model gives PMPCFG_ARRAY_REGW[0] a new value whenever a PMP register changes.

module pmpchecker import cvw::*; #(parameter cvw_t P) (
  input  logic [P.PA_BITS-1:0]     PhysicalAddress,
  input  logic [1:0]               EffectivePrivilegeModeW,
  input  var logic [7:0]           PMPCFG_ARRAY_REGW[P.PMP_ENTRIES-1:0],
  input  var logic [P.PA_BITS-3:0] PMPADDR_ARRAY_REGW[P.PMP_ENTRIES-1:0],
  input  logic                     ExecuteAccessF, WriteAccessM, ReadAccessM,
  input  logic [1:0]               Size,
  input  logic [3:0]               CMOpM,
  output logic                     PMPInstrAccessFaultF, PMPLoadAccessFaultM, PMPStoreAmoAccessFaultM
);
  logic                            clk, AnyFault, Fault, LastFault, KeptFault;
  assign clk = `WALKTOP.clk;
  logic [66:0]                     Inputs, LastInputs, KeptInputs;                    // of the last cycle, and of the pipeline's last access
  any #(1) anyfault(AnyFault);
  assign Inputs = {PhysicalAddress[55:6], EffectivePrivilegeModeW, PMPCFG_ARRAY_REGW[0], ExecuteAccessF, WriteAccessM, ReadAccessM, CMOpM};
  assign Fault  = Inputs == LastInputs ? LastFault : Inputs == KeptInputs ? KeptFault : AnyFault;
  always_ff @(posedge clk) begin
    {LastInputs, LastFault} <= {Inputs, Fault};
    if (~`WALKTOP.SelHPTW) {KeptInputs, KeptFault} <= {Inputs, Fault};
  end
  assign PMPInstrAccessFaultF    = ExecuteAccessF & Fault;
  assign PMPLoadAccessFaultM     = ReadAccessM & ~WriteAccessM & Fault;
  assign PMPStoreAmoAccessFaultM = (WriteAccessM | (|CMOpM)) & Fault;
endmodule
