// uf.v: Yosys techmap that replaces *, / and % by functions of which the solver knows nothing except that equal operands
// give equal results.  A theorem proved this way holds for the real operators too.  lib.sh uses it for the solvers whose
// names start with uf_.
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(* techmap_celltype = "$mul" *)
module uf_mul_map (A, B, Y);
  parameter A_SIGNED = 0;
  parameter B_SIGNED = 0;
  parameter A_WIDTH = 1;
  parameter B_WIDTH = 1;
  parameter Y_WIDTH = 1;
  input  [A_WIDTH-1:0] A;
  input  [B_WIDTH-1:0] B;
  output [Y_WIDTH-1:0] Y;
  // the low bits of a product depend only on the low bits of the extended operands
  wire _TECHMAP_FAIL_ = Y_WIDTH > 64;
  wire [63:0] AX, BX, YX;
  generate
    if (A_SIGNED && B_SIGNED) begin : s
      assign AX = $signed(A);
      assign BX = $signed(B);
    end else begin : u
      assign AX = A;
      assign BX = B;
    end
  endgenerate
  uf_mul64 f (.A(AX), .B(BX), .Y(YX));
  assign Y = YX;
endmodule

// Unsigned operands are extended to 32 or 128 bits, which does not change the result.  Signed ones must have 128 bits.
// Division by zero is undefined in Yosys; every division in these proofs is used only when the divisor is not 0.
(* techmap_celltype = "$div $mod" *)
module uf_div_map (A, B, Y);
  parameter A_SIGNED = 0;
  parameter B_SIGNED = 0;
  parameter A_WIDTH = 1;
  parameter B_WIDTH = 1;
  parameter Y_WIDTH = 1;
  parameter _TECHMAP_CELLTYPE_ = "";
  input  [A_WIDTH-1:0] A;
  input  [B_WIDTH-1:0] B;
  output [Y_WIDTH-1:0] Y;
  localparam SIGNED = A_SIGNED && B_SIGNED;
  localparam DIV    = _TECHMAP_CELLTYPE_ == "$div";
  localparam W      = (A_WIDTH <= 32 && B_WIDTH <= 32 && Y_WIDTH <= 32) ? 32 : 128;
  wire _TECHMAP_FAIL_ = A_WIDTH > W || B_WIDTH > W || Y_WIDTH > W || (SIGNED && (A_WIDTH != 128 || B_WIDTH != 128));
  wire [W-1:0] AX, BX, YX;
  assign AX = A;
  assign BX = B;
  assign Y  = YX;
  generate
    if (SIGNED && DIV)    uf_sdiv128 f (.A(AX), .B(BX), .Y(YX));
    else if (SIGNED)      uf_smod128 f (.A(AX), .B(BX), .Y(YX));
    else if (W == 32 && DIV) uf_div32 f (.A(AX), .B(BX), .Y(YX));
    else if (W == 32)     uf_mod32   f (.A(AX), .B(BX), .Y(YX));
    else if (DIV)         uf_div128  f (.A(AX), .B(BX), .Y(YX));
    else                  uf_mod128  f (.A(AX), .B(BX), .Y(YX));
  endgenerate
endmodule
