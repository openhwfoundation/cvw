///////////////////////////////////////////
// mem_equiv.sv
//
// Purpose: Proves that rom1p1r and ram1p1rwbe behave as rom_model.sv and ram_model.sv allow
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// The models leave free: which row is tracked, its first contents, and what every other row returns.
// What they promise, and what is proved here of the RTL at full depth, is
//   reading the tracked row gives its contents, which only a write to that row changes (byte by byte), and
//   the ROM output changes only when ce is high.

module mem_equiv #(parameter ROWBITS = 20, RAMBITS = 21) (
  input logic               clk,
  input logic               ce, we,
  input logic [3:0]         bwe,
  input logic [31:0]        din,
  input logic [ROWBITS-1:0] RomAdr, AnyRomRow,
  input logic [RAMBITS-1:0] RamAdr, AnyRamRow
);

  logic               Started = 1'b0, CeQ;
  logic [31:0]        RomOut, RamOut, RomWord, RomOutQ;
  logic [ROWBITS-1:0] RomRow, RomAdrQ;
  logic [RAMBITS-1:0] RamRow, RamAdrQ;

  rom1p1r #(ROWBITS, 32, 0) rom(.clk, .ce, .addr(RomAdr), .dout(RomOut));
  ram1p1rwbe #(.USE_SRAM(0), .DEPTH(2**RAMBITS), .WIDTH(32)) ram(.clk, .ce, .addr(RamAdr), .din, .we, .bwe, .dout(RamOut));

  always_ff @(posedge clk) begin
    Started <= 1'b1;
    CeQ     <= ce;
    RomOutQ <= RomOut;
    if (ce) {RomAdrQ, RamAdrQ} <= {RomAdr, RamAdr};
    if (~Started) {RomRow, RamRow} <= {AnyRomRow, AnyRamRow};
    RomWord <= Started ? RomWord : rom.ROM[AnyRomRow];
  end

  // the RAM word is picked up in the second cycle, so that no write is missed
  logic Ready = 1'b0;
  logic [31:0] RamNow;
  always_ff @(posedge clk) Ready <= Started;
  assign RamNow = ram.ram.RAM[RamRow];

  logic RomRead = 1'b0, RamRead = 1'b0;        // the address registers hold a real address
  always_ff @(posedge clk) {RomRead, RamRead} <= {RomRead | ce, RamRead | ce};

  always_comb begin
    if (Started)                               inv_rom:  assert (RomWord == rom.ROM[RomRow]);
    if (RomRead)                               inv_out:  assert (RomOut == rom.ROM[RomAdrQ]);
    if (Started & RomRead & RomAdrQ == RomRow) thm_rom:  assert (RomOut == RomWord);
    if (Started & ~CeQ)                        thm_hold: assert (RomOut == RomOutQ);
    if (RamRead)                               inv_adr:  assert (ram.ram.addrd == RamAdrQ);
    if (RamRead & RamAdrQ == RamRow)           thm_ram:  assert (RamOut == RamNow);
  end
  // the tracked RAM word changes only as RamWordNext says
  logic [31:0] RamExpect;
  for (genvar b = 0; b < 4; b++) begin : expect_bytes
    always_ff @(posedge clk) RamExpect[8*b+:8] <= (ce & we & bwe[b] & RamAdr == RamRow) ? din[8*b+:8] : RamNow[8*b+:8];
  end
  always_comb if (Ready) thm_write: assert (RamNow == RamExpect);

  always_comb begin
    cov_rom: cover (Started & RomRead & RomAdrQ == RomRow & RomRow == 5 & RomOut == 32'hdeadbeef);
    cov_ram: cover (Ready & RamRead & RamAdrQ == RamRow & RamOut == 32'h12345678 & ~CeQ);
  end
endmodule
