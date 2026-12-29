// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// tick.v: techmap for the flip-flops of the FPU that runs one instruction alone in pipe_equiv.sv.
// Its clock input carries Tick instead of a clock: the flip-flop takes D at the end of each cycle with Tick = 1, and holds otherwise.
(* techmap_celltype = "$dff" *)
module tick_dff (CLK, D, Q);
  parameter WIDTH = 1;
  parameter CLK_POLARITY = 1'b1;
  input CLK;
  input [WIDTH-1:0] D;
  output [WIDTH-1:0] Q;
  wire _TECHMAP_FAIL_ = !CLK_POLARITY;
  \$ff #(.WIDTH(WIDTH)) _TECHMAP_REPLACE_ (.D(CLK ? D : Q), .Q(Q));
endmodule
