///////////////////////////////////////////
// decompress_equiv.sv
//
// Purpose: Prove that src/ifu/decompress.sv gives, for each 16-bit word, a 32-bit instruction with the meaning that Sail gives the word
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

module decompress_equiv #(parameter logic [63:0] CLASS = "addi") (   // the names of the compressed classes in sail/extract.py
  input logic [31:0] InstrRaw
);
  logic [31:0] Instr;
  logic        Illegal, SailIllegal, Good, RegChange, MisaC, FpOn, InClass;
  logic [15:0] h;
  logic [63:0] Class;

  decompress #(P) dut(.InstrRawD(InstrRaw), .InstrD(Instr), .IllegalCompInstrD(Illegal));
  sail_pair sail(.Half(InstrRaw[15:0]), .Instr, .Illegal(SailIllegal), .Good, .RegChange, .MisaC, .FpOn);
  assign h = InstrRaw[15:0];
  localparam logic [63:0] NONE = '0;

  // which class holds the word, written independently of the RTL and of Sail
  always_comb
    casez ({h[1:0], h[15:13]})
      5'b00_000: Class = "addi4spn";
      5'b00_?01, 5'b10_?01: Class = "fp";
      5'b00_010, 5'b10_010: Class = "loadw";
      5'b00_011, 5'b10_011: Class = "loadd";
      5'b00_110, 5'b10_110: Class = "storew";
      5'b00_111, 5'b10_111: Class = "stored";
      5'b00_100: Class = h[12] ? NONE : h[11] ? "storez" : "loadz";  // Zcb
      5'b01_000: Class = "addi";                            // and c.nop
      5'b01_001: Class = "caddiw";
      5'b01_010: Class = "li";
      5'b01_011: Class = h[11:7] == 5'd2 ? "li" : "lui";    // c.addi16sp is with c.li
      5'b01_100: casez ({h[11:10], h[12], h[6:5]})
                   5'b0?_?_??:  Class = "shiftr";
                   5'b10_?_??:  Class = "addi4spn";         // c.andi
                   5'b11_0_0?:  Class = "subxor";
                   5'b11_0_1?:  Class = "orand";
                   5'b11_1_0?:  Class = "rtypew";
                   5'b11_1_10:  Class = "cmul";
                   default: case (h[4:2])
                     3'd0, 3'd5:       Class = "not";       // and c.zext.b
                     3'd1, 3'd2, 3'd3: Class = "ext";
                     3'd4:             Class = "zextw";
                     default:          Class = NONE;
                   endcase
                 endcase
      5'b01_101: Class = "jump";
      5'b01_11?: Class = "branch";
      5'b10_000: Class = "shiftl";
      5'b10_100: if      (h[6:2] != 0)      Class = "move"; // c.mv, c.add
                 else if (h[11:7] != 0)     Class = "jumpr"; // c.jr, c.jalr
                 else                       Class = h[12] ? "ebreak" : NONE;
      default:   Class = NONE;
    endcase
  // Sail has two clauses for a C.NTL hint, which is a c.add to x0; both are compared
  assign InClass = h[1:0] != 2'b11 & (CLASS == "ntl" ? h[1:0] == 2'b10 & h[15:7] == 9'b100100000 & h[6:2] inside {[2:5]} : Class == CLASS);

  // The only assumptions.  misa.C is hardwired to 1 in the RTL.  With FP off, Sail has no c.fld and c.fsd; the RTL
  // passes them on, and the FPU decoder must reject the load or store.
  always_comb begin
    misa_c: assume (MisaC);
    if (CLASS == "fp") fp_on: assume (FpOn);
  end

  always_comb begin
    if (h[1:0] == 2'b11) eq_pass: assert (~Illegal & Instr == InstrRaw);       // 32-bit instructions pass through
    else begin
      eq_only:    assert (SailIllegal | InClass);                              // Sail decodes a word only in its own class
      eq_none:    assert (Class != NONE | Illegal);                            // the RTL accepts only words that have a class
      eq_xtval:   assert (~Illegal | Instr == {16'b0, h});                     // an illegal word is kept for mtval
      if (InClass) begin
        eq_legal: assert (Illegal == SailIllegal);                             // illegal exactly when Sail's decoder says so
        if (~Illegal) eq_same: assert (Good);                                  // the same instruction, or the same effect
      end
    end
    // the statement is not empty
    cov_legal: cover (InClass & ~Illegal & Good);
    if (CLASS inside {"addi4spn", "caddiw", "li", "lui", "loadw", "loadd", "storez"}) cov_illegal: cover (InClass & Illegal);
    if (CLASS inside {"addi4spn", "addi", "caddiw", "li", "lui", "shiftr", "shiftl", "subxor", "orand", "rtypew", "move", "not", "ext", "zextw"})
      cov_reg:  cover (InClass & Good & RegChange);
    if (CLASS inside {"addi", "li", "lui", "shiftl", "move"})
      cov_hint: cover (InClass & Good & Instr == 32'h13 & h[12:2] != 0);       // a hint that becomes a nop
  end
endmodule
