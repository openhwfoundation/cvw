// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// uses.sv: the units assume an operand in E only where the core proves it.  small.sh takes the classes and the conditions from int_equiv.sv

module uses_on (
  input logic [31:0] Raw,
  input logic [63:0] PC
);
  logic        FetchFault, Illegal, UsesRs1, UsesRs2, Claimed;
  logic [31:0] InstrE;                                      // after decompression, as in the Execute stage
  rv64gc_spec #(P) spec(.Raw, .PC, .Instr(InstrE), .FetchFault, .Illegal, .UsesRs1, .UsesRs2);   // every other input is arbitrary
`include "classes.svh"
  // int_equiv.sv claims a result for the words of a class.  A compressed word can be illegal though its expansion is not
  assign Claimed = Class != NONE & ~FetchFault & ~(Raw[1:0] != 2'b11 & Illegal);
  always_comb if (Claimed) begin
    thm_legal: assert (~Illegal);
    if (`ASSUMED_A) thm_uses_rs1: assert (UsesRs1);
    if (`ASSUMED_B) thm_uses_rs2: assert (UsesRs2);
    cov_both:  cover (UsesRs1 & UsesRs2 & Raw[1:0] == 2'b11);
    cov_one:   cover (UsesRs1 & ~UsesRs2 & Raw[1:0] == 2'b01);
    cov_none:  cover (~UsesRs1 & ~UsesRs2);
  end
endmodule
