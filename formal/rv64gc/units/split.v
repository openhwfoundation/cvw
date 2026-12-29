// split.v: Yosys techmap for the induction called split in lib.sh.  Every assertion becomes an assumption about the first cycle, whose
// state is arbitrary, and with GOAL also an assertion about the cycle after it.
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(* techmap_celltype = "$assert" *)
module split_map (A, EN);
  input A, EN;
  (* init = 1'b1 *) wire First;
  \$ff #(.WIDTH(1)) state (.D(1'b0), .Q(First));
  \$assume hypothesis (.A(A), .EN(EN & First));
`ifdef GOAL
  // Second is 1 in the second cycle only.  The run of two cycles from First = 1 is the whole proof; certify.sh also runs a step from any
  // state, and that is trivially true because Second is 0 in its last cycle.
  (* init = 1'b0 *) wire Second;
  \$ff #(.WIDTH(1)) next (.D(First), .Q(Second));
  \$assert _TECHMAP_REPLACE_ (.A(A), .EN(EN & Second));
`endif
endmodule
