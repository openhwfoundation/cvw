///////////////////////////////////////////
// pmpcsr_equiv.sv
//
// Purpose: Prove what software can write to pmpcfg and pmpaddr, and what it reads back, against Sail
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// One CSR write to a PMP register from any contents that the invariant allows, compared after the clock edge.
// Both choices below are legal (the fields are WARL).  They are the only differences:
//   W = 1 with R = 0   Wally stores R = W = 0 and keeps the X that was written; Sail clears all three
//   A = NA4            Wally keeps the old A; Sail stores OFF.  NA4 does not exist with a 64-byte grain

`include "config.vh"
import cvw::*;
`include "parameter-defs.vh"

(* blackbox *)
module csrm_probe__box (
  input  logic              clk, reset, Write,
  input  logic [11:0]       CSRAdr,
  input  logic [63:0]       Value,
  output logic [63:0]       Read,
  output logic [16*8-1:0]   CfgBits,
  output logic [16*54-1:0]  AdrBits, StoredBits
);
endmodule

module pmpcsr_equiv (
  input logic        clk, reset, Write,
  input logic [11:0] CSRAdr,
  input logic [63:0] Value
);
  logic [63:0]          in_pmpaddr_n[64], out_pmpaddr_n[64];
  t_Pmpcfg_ent          in_pmpcfg_n[64], out_pmpcfg_n[64];
  bit                   sail_have_exception;
  logic [63:0]          SailRead, WallyRead;
  logic [4:0]           Sel;
  logic                 IsPMP, IsCfg;
  logic [53:0]          Adr[15:0], Stored[15:0];
  logic [7:0]           Cfg[15:0];
  logic                 Started = 1'b0;

  assign IsCfg = CSRAdr == 12'h3A0 | CSRAdr == 12'h3A2;
  assign IsPMP = IsCfg | CSRAdr[11:4] == 8'h3B;
  assign Sel   = {IsCfg, CSRAdr[3:0]};

  logic [16*8-1:0]      CfgBits;
  logic [16*54-1:0]     AdrBits, StoredBits;
  csrm_probe__box csrm(.clk, .reset, .Write, .CSRAdr, .Value, .Read(WallyRead), .CfgBits, .AdrBits, .StoredBits);

  // Sail starts from the contents of the RTL registers, and does the same write
  sail_toplevel sail_globals(.arg0(IsPMP ? Sel : 5'd0), .arg1(Value), .arg2(Write & IsPMP), .sail_return(SailRead), .*);
  for (genvar i = 0; i < 16; i++) begin : entry
    logic [7:0]  Old, New, Allowed;
    logic        NoRead, NA4, Written;
    assign Cfg[i]    = CfgBits[8*i+7:8*i];
    assign Adr[i]    = AdrBits[54*i+53:54*i];
    assign Stored[i] = StoredBits[54*i+53:54*i];
    always_comb begin
      same_cfg: assume (in_pmpcfg_n[i].bits == Cfg[i]);
      same_adr: assume (in_pmpaddr_n[i] == {10'b0, Stored[i]});
      // What pmp_equiv.sv assumes about the registers
      inv_cfg: assert (reset | (Cfg[i][6:5] == 0 & Cfg[i][4:3] != 2'b10 & (Cfg[i][0] | ~Cfg[i][1])));
      thm_present: assert (Adr[i] == (Cfg[i][4] ? {Stored[i][53:3], 3'b111} : {Stored[i][53:4], 4'b0000}));
    end
    // The two differences
    assign Old     = Cfg[i];
    assign New     = Value[8*(i%8)+7:8*(i%8)];
    assign Written = Write & CSRAdr == (i < 8 ? 12'h3A0 : 12'h3A2) & ~Old[7];
    assign NoRead  = New[1] & ~New[0];
    assign NA4     = New[4:3] == 2'b10;
    always_comb begin
      Allowed = out_pmpcfg_n[i].bits;
      if (Written & NoRead) Allowed[2] = New[2];
      if (Written & NA4)    Allowed[4:3] = Old[4:3];
      if (Written & (NoRead | NA4)) sail_choice: assert (reset | out_pmpcfg_n[i].bits == {New[7], 2'b00, NA4 ? 2'b00 : New[4:3], NoRead ? 3'b000 : New[2:0]});
    end
    logic [7:0]  AllowedLast;
    logic [53:0] AdrLast;
    logic        Compare;
    always_ff @(posedge clk) begin
      AllowedLast <= Allowed;
      AdrLast     <= out_pmpaddr_n[i][53:0];
      Compare     <= ~reset;
    end
    always_comb if (Compare & ~reset) begin
      thm_cfg: assert (Cfg[i] == AllowedLast);
      thm_adr: assert (Stored[i] == AdrLast);
    end
  end
  // Sail also has entries 16 to 63.  Its reset turns them off and unlocks them, and no write here changes them.
  for (genvar i = 16; i < 64; i++) begin : absent
    always_comb begin
      req_absent: assume (~in_pmpcfg_n[i].bits[7] & in_pmpcfg_n[i].bits[4:3] == 2'b00);
      thm_absent: assert (out_pmpcfg_n[i] == in_pmpcfg_n[i] & out_pmpaddr_n[i] == in_pmpaddr_n[i]);
    end
  end
  always_comb begin
    if (IsPMP & ~Write) thm_read: assert (reset | WallyRead == SailRead);
    first_reset: assume (reset | Started);
  end
  always_ff @(posedge clk) Started <= 1'b1;
  always_ff @(posedge clk) begin
    cov_locked: cover (Started & ~reset & Write & CSRAdr == 12'h3B3 & Cfg[4][7] & Cfg[4][4:3] == 2'b01 & ~Cfg[3][7]);   // locked by the TOR entry above
    cov_x_kept: cover (Started & ~reset & Cfg[9] == 8'h1C);
    cov_na4:    cover (Started & ~reset & Write & CSRAdr == 12'h3A2 & Value[36:35] == 2'b10 & Cfg[12][4:3] == 2'b11);
    cov_read:   cover (Started & ~reset & ~Write & IsCfg & Sel[1] & Cfg[15] == 8'h9F & Cfg[8] == 8'h0B);
  end
endmodule
