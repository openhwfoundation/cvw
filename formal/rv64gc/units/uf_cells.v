// uf_cells.v: the cells that uf.v uses.  Each is one uninterpreted function, declared in uf.tpl.
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
(* smtlib2_module *)
module uf_mul128 (input [127:0] A, B, (* smtlib2_comb_expr = "(f_mul128 A B)" *) output [127:0] Y);
endmodule
(* smtlib2_module *)
module uf_div64 (input [63:0] A, B, (* smtlib2_comb_expr = "(f_div64 A B)" *) output [63:0] Y);
endmodule
(* smtlib2_module *)
module uf_mod64 (input [63:0] A, B, (* smtlib2_comb_expr = "(f_mod64 A B)" *) output [63:0] Y);
endmodule
(* smtlib2_module *)
module uf_div128 (input [127:0] A, B, (* smtlib2_comb_expr = "(f_div128 A B)" *) output [127:0] Y);
endmodule
(* smtlib2_module *)
module uf_mod128 (input [127:0] A, B, (* smtlib2_comb_expr = "(f_mod128 A B)" *) output [127:0] Y);
endmodule
(* smtlib2_module *)
module uf_sdiv128 (input [127:0] A, B, (* smtlib2_comb_expr = "(f_sdiv128 A B)" *) output [127:0] Y);
endmodule
(* smtlib2_module *)
module uf_smod128 (input [127:0] A, B, (* smtlib2_comb_expr = "(f_smod128 A B)" *) output [127:0] Y);
endmodule
(* smtlib2_module *)
module uf_mul304 (input [303:0] A, B, (* smtlib2_comb_expr = "(f_mul304 A B)" *) output [303:0] Y);
endmodule
