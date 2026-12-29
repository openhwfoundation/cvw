///////////////////////////////////////////
// off_equiv.sv
//
// Purpose: Prove that the TLBs do nothing while translation is off, and that PMP never faults in machine mode without locked entries
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// The TLB contents, all inputs and the PMP registers are arbitrary: nothing is assumed.

`include "config.vh"
import cvw::*;
`include "parameter-defs.vh"

module off_equiv (
  input logic                     clk, reset,
  input logic [P.SVMODE_BITS-1:0] SATP_MODE,
  input logic [P.ASID_BITS-1:0]   SATP_ASID,
  input logic                     STATUS_MXR, STATUS_SUM, STATUS_MPRV, ENVCFG_PBMTE, ENVCFG_ADUE,
  input logic [1:0]               STATUS_MPP, EffectivePrivilegeModeW,
  input logic                     ReadAccess, WriteAccess, ExecuteAccessF, DisableTranslation,
  input logic [3:0]               CMOpM,
  input logic [P.XLEN-1:0]        VAdr, PTE,
  input logic [2:0]               PageTypeWriteVal,
  input logic                     TLBWrite, TLBFlush, TLBFlushAll,
  input logic [P.PA_BITS-1:0]     PhysicalAddress, OtherAddress,
  input logic [1:0]               Size, OtherSize,
  input logic [16*8-1:0]          CfgBits,
  input logic [16*54-1:0]         AdrBits
);
  logic [P.PA_BITS-1:0] ChoicePAdr[2], ModelPAdr[2];
  logic [4:0]           ChoiceControl[2], ModelControl[2];
  logic                 Translate[2], ModelTranslate[2];

  // the instruction TLB (1) and the data TLB (0), with the sizes that ifu.sv and lsu.sv give them
  for (genvar i = 0; i < 2; i++) begin : side
    tlb #(.P(P), .TLB_ENTRIES(i ? P.ITLB_ENTRIES : P.DTLB_ENTRIES), .ITLB(i)) rtl(.*, .Translate(Translate[i]), .TLBPAdr(ChoicePAdr[i]),
      .TLBMiss(ChoiceControl[i][4]), .TLBPageFault(ChoiceControl[i][3]), .UpdateDA(ChoiceControl[i][2]), .PBMemoryType(ChoiceControl[i][1:0]));
    tlb_model #(.P(P), .TLB_ENTRIES(i ? P.ITLB_ENTRIES : P.DTLB_ENTRIES), .ITLB(i)) model(.*, .Translate(ModelTranslate[i]), .TLBPAdr(ModelPAdr[i]),
      .TLBMiss(ModelControl[i][4]), .TLBPageFault(ModelControl[i][3]), .UpdateDA(ModelControl[i][2]), .PBMemoryType(ModelControl[i][1:0]));
    always_comb begin
      thm_translate: assert (Translate[i] == ModelTranslate[i]);
      thm_control:   assert (ChoiceControl[i] == ModelControl[i]);
      thm_padr:      assert (ChoicePAdr[i] == ModelPAdr[i]);
    end
    always_ff @(posedge clk) begin
      cov_miss: cover (~reset & ChoiceControl[i][4]);
      cov_hit:  cover (~reset & Translate[i] & ReadAccess & ChoiceControl[i] == 0 & ChoicePAdr[i][55]);    // translated without a fault
      cov_off:  cover (~reset & ~Translate[i] & ReadAccess & SATP_MODE == P.SV57);                      // off because of the privilege mode
    end
  end

  // PMP
  logic [7:0]           Cfg[15:0];
  logic [P.PA_BITS-3:0] Adr[15:0];
  logic [2:0]           ChoiceFault, ModelFault, OtherFault;
  for (genvar i = 0; i < 16; i++) begin : entry
    assign Cfg[i] = CfgBits[8*i+7:8*i];
    assign Adr[i] = AdrBits[54*i+53:54*i];
  end
  pmpchecker #(P) rtlpmp(.PhysicalAddress, .EffectivePrivilegeModeW, .PMPCFG_ARRAY_REGW(Cfg), .PMPADDR_ARRAY_REGW(Adr),
    .ExecuteAccessF, .WriteAccessM(WriteAccess), .ReadAccessM(ReadAccess), .Size, .CMOpM,
    .PMPInstrAccessFaultF(ChoiceFault[2]), .PMPLoadAccessFaultM(ChoiceFault[1]), .PMPStoreAmoAccessFaultM(ChoiceFault[0]));
  pmp_model #(P) modelpmp(.PhysicalAddress, .EffectivePrivilegeModeW, .PMPCFG_ARRAY_REGW(Cfg), .PMPADDR_ARRAY_REGW(Adr),
    .ExecuteAccessF, .WriteAccessM(WriteAccess), .ReadAccessM(ReadAccess), .Size, .CMOpM,
    .PMPInstrAccessFaultF(ModelFault[2]), .PMPLoadAccessFaultM(ModelFault[1]), .PMPStoreAmoAccessFaultM(ModelFault[0]));
  // another access of the same kind in the same 64-byte block, with any size
  pmpchecker #(P) otherpmp(.PhysicalAddress({PhysicalAddress[P.PA_BITS-1:6], OtherAddress[5:0]}), .EffectivePrivilegeModeW, .PMPCFG_ARRAY_REGW(Cfg), .PMPADDR_ARRAY_REGW(Adr),
    .ExecuteAccessF, .WriteAccessM(WriteAccess), .ReadAccessM(ReadAccess), .Size(OtherSize), .CMOpM,
    .PMPInstrAccessFaultF(OtherFault[2]), .PMPLoadAccessFaultM(OtherFault[1]), .PMPStoreAmoAccessFaultM(OtherFault[0]));
  // The registers as csrm.sv presents them with PMP_G = 4: bits 3:0 of an address read 0 when A is OFF or TOR, and bits 2:0 read 1 when it is NAPOT
  logic [15:0] Presented;
  for (genvar i = 0; i < 16; i++) begin : present
    assign Presented[i] = Cfg[i][4] ? (Cfg[i][3] & (&Adr[i][2:0])) : (Adr[i][3:0] == 0);
  end
  always_comb begin
    thm_pmp: assert (ChoiceFault == ModelFault);
    if (&Presented) thm_pmpblock: assert (ChoiceFault == OtherFault);
    cov_pmpfault: cover (EffectivePrivilegeModeW == P.M_MODE & ChoiceFault == 3'b010 & (&Presented));
    cov_pmplast:  cover (EffectivePrivilegeModeW != P.M_MODE & ReadAccess & ChoiceFault == 0 & (&Presented) & (rtlpmp.FirstMatch[15]) & Cfg[15][4:3] == 2'b01);
  end
endmodule
