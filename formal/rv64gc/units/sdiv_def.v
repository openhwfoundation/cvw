// sdiv_def.v: Yosys techmap that writes signed / and % with the unsigned ones, as SMT-LIB defines bvsdiv and bvsrem.
// lib.sh uses it for the solvers whose names start with ufs_, before uf.v makes the unsigned ones uninterpreted functions.
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(* techmap_celltype = "$div $mod" *)
module sdiv_def_map (A, B, Y);
  parameter A_SIGNED = 0;
  parameter B_SIGNED = 0;
  parameter A_WIDTH = 1;
  parameter B_WIDTH = 1;
  parameter Y_WIDTH = 1;
  parameter _TECHMAP_CELLTYPE_ = "";
  input  [A_WIDTH-1:0] A;
  input  [B_WIDTH-1:0] B;
  output [Y_WIDTH-1:0] Y;
  wire _TECHMAP_FAIL_ = !(A_SIGNED && B_SIGNED) || A_WIDTH != B_WIDTH || A_WIDTH != Y_WIDTH;
  wire               SA = A[A_WIDTH-1];
  wire               SB = B[B_WIDTH-1];
  wire [A_WIDTH-1:0] NA = -A;
  wire [B_WIDTH-1:0] NB = -B;
  generate
    if (_TECHMAP_CELLTYPE_ == "$div")
      assign Y = !SA && !SB ? A / B : SA && !SB ? -(NA / B) : !SA && SB ? -(A / NB) : NA / NB;
    else
      assign Y = !SA && !SB ? A % B : SA && !SB ? -(NA % B) : !SA && SB ? A % NB : -(NA % NB);
  endgenerate
endmodule
