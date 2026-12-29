///////////////////////////////////////////
// pmp_model.sv
//
// Purpose: Takes the place of src/mmu/pmpchecker.sv: no fault in machine mode without locked entries, otherwise arbitrary
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// CONTRACT.md, version 1.  off_equiv.sv proves that the RTL is a case of this model.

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
  logic [2:0]               AnyFault;
  logic [P.PMP_ENTRIES-1:0] L;
`ifdef MODEL_TOP
  assign AnyFault = `MODEL_TOP.ChoiceFault;
`else
  any #(3) anyfault(AnyFault);
`endif
  for (genvar i = 0; i < P.PMP_ENTRIES; i++) begin : lock
    assign L[i] = PMPCFG_ARRAY_REGW[i][7];
  end
  assign {PMPInstrAccessFaultF, PMPLoadAccessFaultM, PMPStoreAmoAccessFaultM} =
    {3{EffectivePrivilegeModeW != P.M_MODE | (|L)}} & AnyFault;
endmodule
