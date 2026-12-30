///////////////////////////////////////////
// irom.sv
//
// Written:  Rose Thompson rose@rosethompson.net 30 January 2022
// Modified: David Harris
//
// Purpose: Instruction ROM.
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwfoundation/cvw
//
// Copyright (C) 2022-26 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

module irom import cvw::*; #(parameter cvw_t P) (
  input  logic              clk,
  input  logic              ce,        // Chip Enable.  0: Holds IROMInstrF constant
  input  logic [P.XLEN-1:0] Adr,       // PCSpillNextF
  output logic [(P.SUPERSCALAR_SUPPORTED ? 64 : 32)-1:0] IROMInstrF // Instruction read data: one slot, or a 64-bit window for two slots
);

  // The IROM is 32 bits wide for any XLEN, because instructions are 32 bits.  ADDR_WIDTH is the number of
  // address bits of a 32-bit word.
  localparam ADDR_WIDTH = $clog2((P.IROM_RANGE[P.PA_BITS-1:0]+1) >> 2); // IROM_RANGE is a mask (size-1)

  // preload the IROM with a dummy instruction (rom1p1r PRELOAD_ENABLED) so that it synthesizes to something, avoiding having the IEU optimized away because instructions are all 0
  // the testbench replaces these dummy contents with the actual program of interest during simulation
  if (P.ZCA_SUPPORTED | P.SUPERSCALAR_SUPPORTED) begin : banks
    // With compressed instructions, a 32-bit instruction may start in the upper halfword of a word and end in the
    // next word.  The IROM is two banks interleaved by word: bank 0 holds the even words and bank 1 the odd words.
    // Both read the same row, except that bank 0 reads the next row when the instruction starts in bank 1, so the
    // IROM returns the whole instruction in one fetch.  At the top of the IROM the next row wraps to row 0; the
    // spill logic fetches the second half of an instruction starting in the last halfword of the IROM.
    // With dual issue, each bank is 64 bits wide so one fetch returns both slots.
    localparam BANKW = P.SUPERSCALAR_SUPPORTED ? 64 : 32;   // bank width
    localparam BANKB = $clog2(BANKW/8);                     // byte offset bits within a bank word
    localparam ROW_WIDTH = ADDR_WIDTH + 1 - BANKB;
    logic [ROW_WIDTH-1:0] Row, RowP1, WrapRow;
    logic [BANKB:1]       AdrD;        // bank and halfword where the instruction starts
    logic [BANKW-1:0]     Bank0F, Bank1F;

    assign Row = Adr[ADDR_WIDTH+1:BANKB+1];
    assign RowP1 = Row + 1'b1;
    mux2 #(ROW_WIDTH) wraprowmux(Row, RowP1, Adr[BANKB], WrapRow);
    rom1p1r #(ROW_WIDTH, BANKW, 1) bank0(.clk, .ce, .addr(WrapRow), .dout(Bank0F));
    rom1p1r #(ROW_WIDTH, BANKW, 1) bank1(.clk, .ce, .addr(Row), .dout(Bank1F));

    // Pick the instruction starting at the PC's halfword.  Bank 0 follows bank 1 because it read the next row.
    // Adr is the next PCF, not PCF, so the bank and halfword are delayed 1 cycle.
    flopen #(BANKB) AdrReg(clk, ce, Adr[BANKB:1], AdrD);
    if (BANKW == 32)
      mux4 #(32) instrmux(Bank0F, {Bank1F[15:0], Bank0F[31:16]}, Bank1F, {Bank0F[15:0], Bank1F[31:16]}, AdrD, IROMInstrF);
    else begin : window
      // Low half = the word holding the PC (AdrD[BANKB]: 0 = Bank0, 1 = Bank1)
      logic [2*BANKW-1:0] PairF;
      mux2 #(2*BANKW) pairmux({Bank1F, Bank0F}, {Bank0F, Bank1F}, AdrD[BANKB], PairF);
      assign IROMInstrF = PairF[16*AdrD[BANKB-1:1] +: BANKW];
    end
  end else begin : bank
    // Without compressed instructions, every instruction is one word
    rom1p1r #(ADDR_WIDTH, 32, 1) rom(.clk, .ce, .addr(Adr[ADDR_WIDTH+1:2]), .dout(IROMInstrF));
  end
endmodule
