// sdiv.svh: signed division of wide integers that hold 32-bit operands, by a 32-bit unsigned division
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Sail's SystemVerilog has 128-bit signed / and %, which round towards zero.  wrap.py calls these functions instead,
// and asserts that the operands are in range.  sdiv_lemma.sv proves that they give the same values.
`ifndef SDIV_SVH
`define SDIV_SVH
function automatic logic [127:0] sdiv_abs(logic [127:0] a);
   return a[127] ? -a : a;
endfunction
function automatic logic sdiv_in_range(logic [127:0] a, logic [127:0] b);
   logic [127:0] absa, absb;
   absa = sdiv_abs(a);
   absb = sdiv_abs(b);
   return absa[127:32] == 0 && absb[127:32] == 0;
endfunction
function automatic logic [127:0] sdiv_quot(logic [127:0] a, logic [127:0] b);
   logic [31:0] absa, absb, q;
   absa = sdiv_abs(a);
   absb = sdiv_abs(b);
   q = absa / absb;
   return (a[127] ^ b[127]) ? -{96'b0, q} : {96'b0, q};
endfunction
function automatic logic [127:0] sdiv_rem(logic [127:0] a, logic [127:0] b);
   logic [31:0] absa, absb, r;
   absa = sdiv_abs(a);
   absb = sdiv_abs(b);
   r = absa % absb;
   return a[127] ? -{96'b0, r} : {96'b0, r};
endfunction
`endif
