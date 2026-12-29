///////////////////////////////////////////
// pma_stubs.sv
//
// Purpose: For pma_equiv.sv: a TLB that gives any page, memory type, miss, page fault and update, and a PMP checker that gives any fault of the kind of the access
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////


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
  assign Translate    = SATP_MODE != 0;
  assign TLBPAdr      = PTE[P.PA_BITS-1:0];
  assign PBMemoryType = PTE[63:62];
  assign {TLBMiss, TLBPageFault, UpdateDA} = PTE[58:56];
endmodule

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
  assign PMPInstrAccessFaultF    = PMPCFG_ARRAY_REGW[0][0] & ExecuteAccessF;
  assign PMPLoadAccessFaultM     = PMPCFG_ARRAY_REGW[0][0] & ReadAccessM & ~WriteAccessM;
  assign PMPStoreAmoAccessFaultM = PMPCFG_ARRAY_REGW[0][0] & (WriteAccessM | (|CMOpM));
endmodule
