///////////////////////////////////////////
// csrm_probe.sv
//
// Purpose: csrm.sv with the PMP address registers as they are stored, before the grain is applied, as an output
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////


`include "config.vh"
import cvw::*;
`include "parameter-defs.vh"

module csrm_probe (
  input  logic              clk, reset, Write,
  input  logic [11:0]       CSRAdr,
  input  logic [63:0]       Value,
  output logic [63:0]       Read,
  output logic [16*8-1:0]   CfgBits,
  output logic [16*54-1:0]  AdrBits, StoredBits
);
  logic [P.PA_BITS-3:0]     Adr[P.PMP_ENTRIES-1:0];
  logic [7:0]               Cfg[P.PMP_ENTRIES-1:0];
  csrm #(P) csrm(.clk, .reset, .UngatedCSRMWriteM(Write), .CSRMWriteM(Write), .MTrapM(1'b0), .CSRAdrM(CSRAdr),
    .NextEPCM('0), .NextXtvalM('0), .MSTATUS_REGW('0), .MSTATUSH_REGW('0), .NextCauseM('0), .CSRWriteValM(Value), .MIP_REGW('0), .MIE_REGW('0),
    .CSRMReadValM(Read), .MTVEC_REGW(), .MEPC_REGW(), .MCOUNTEREN_REGW(), .MCOUNTINHIBIT_REGW(), .MEDELEG_REGW(), .MIDELEG_REGW(),
    .PMPADDR_ARRAY_REGW(Adr), .PMPCFG_ARRAY_REGW(Cfg), .WriteMSTATUSM(), .WriteMSTATUSHM(), .IllegalCSRMAccessM(), .IllegalCSRMWriteReadonlyM(), .MENVCFG_REGW());
  for (genvar i = 0; i < 16; i++) begin : entry
    assign CfgBits[8*i+7:8*i]       = Cfg[i];
    assign AdrBits[54*i+53:54*i]    = Adr[i];
    assign StoredBits[54*i+53:54*i] = csrm.PMPADDR_ARRAY_PREGRAIN_REGW[i];
  end
endmodule
