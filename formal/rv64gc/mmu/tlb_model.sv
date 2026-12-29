///////////////////////////////////////////
// tlb_model.sv
//
// Purpose: Takes the place of src/mmu/tlb/tlb.sv: no effect while translation is off, arbitrary while it is on
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// CONTRACT.md, version 1.  off_equiv.sv proves that the RTL is a case of this model.

module tlb import cvw::*; #(parameter cvw_t P, parameter TLB_ENTRIES = 8, ITLB = 0) (
  input  logic                     clk, reset,
  input  logic [P.SVMODE_BITS-1:0] SATP_MODE,
  input  logic [P.ASID_BITS-1:0]   SATP_ASID,
  input  logic                     STATUS_MXR, STATUS_SUM, STATUS_MPRV,
  input  logic [1:0]               STATUS_MPP,
  input  logic                     ENVCFG_PBMTE, ENVCFG_ADUE,
  input  logic [1:0]               EffectivePrivilegeModeW,
  input  logic                     ReadAccess, WriteAccess,
  input  logic [3:0]               CMOpM,
  input  logic                     DisableTranslation,
  input  logic [P.XLEN-1:0]        VAdr, PTE,
  input  logic [2:0]               PageTypeWriteVal,
  input  logic                     TLBWrite, TLBFlush, TLBFlushAll,
  output logic [P.PA_BITS-1:0]     TLBPAdr,
  output logic                     TLBMiss, Translate, TLBPageFault, UpdateDA,
  output logic [1:0]               PBMemoryType
);
  // The free choices.  Beside the RTL they are the RTL's own outputs, and the proof shows that the model then gives the same.
  logic [P.PA_BITS-1:0] AnyPAdr;
  logic [4:0]           AnyControl;
`ifdef MODEL_TOP
  assign AnyPAdr    = `MODEL_TOP.ChoicePAdr[ITLB];
  assign AnyControl = `MODEL_TOP.ChoiceControl[ITLB];
`else
  any #(P.PA_BITS) anypadr(AnyPAdr);
  any #(5)         anycontrol(AnyControl);
`endif
  assign Translate = SATP_MODE != 0 & EffectivePrivilegeModeW != P.M_MODE & ~DisableTranslation;
  assign TLBPAdr   = AnyPAdr;
  assign {TLBMiss, TLBPageFault, UpdateDA, PBMemoryType} = {5{Translate}} & AnyControl;
endmodule
