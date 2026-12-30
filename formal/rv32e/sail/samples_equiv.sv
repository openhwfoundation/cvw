///////////////////////////////////////////
// samples_equiv.sv
//
// Purpose: Prove that the extract of the Sail model does what the whole model did for the instructions that samples.py ran
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

module samples_equiv (
  input logic [31:0] Instr
);

  typedef struct packed {
    logic [31:0]       Instr, PC;
    logic [15:1][31:0] XIn;
    logic [31:0]       LoadWord;        // aligned word that a load reads
    logic              Ok;              // retires instead of trapping
    logic [31:0]       NextPC;
    logic [15:1][31:0] XOut;
    logic              Load, Store;
    logic [31:0]       Adr;
    logic [2:0]        Bytes;
    logic [31:0]       WData;
  } sample_t;
  `include "samples.svh"

  logic        Ok, Load, Store;
  logic [31:0] PC, NextPC, LoadWord, Adr, WData;
  logic [2:0]  Bytes;
  logic [31:0] XIn[16], XOut[16];
  logic [15:1][31:0] XInAll, XOutAll;

  sail_state sail(.*);
  for (genvar i = 1; i < 16; i++) begin : regs
    assign XInAll[i]  = XIn[i];
    assign XOutAll[i] = XOut[i];
  end

  // as in sail_equiv.sv; every sample has such a PC, or its cover would fail
  always_comb pc_aligned: assume (PC[1:0] == 2'b00);

  // the state before the instruction is arbitrary, so it can be that of each sample
  for (genvar s = 0; s < N; s++) begin : sample
    localparam sample_t T = TABLE[s];
    logic Same;
    assign Same = Instr == T.Instr & PC == T.PC & XInAll == T.XIn & (~T.Load | LoadWord == T.LoadWord);
    always_comb if (Same) begin
      same_ok: assert (Ok == T.Ok);
      if (T.Ok) begin
        same_pc:  assert (NextPC == T.NextPC);
        same_x:   assert (XOutAll == T.XOut);
        same_mem: assert (Load == T.Load & Store == T.Store);
        if (T.Load | T.Store) same_adr:   assert (Adr == T.Adr & Bytes == T.Bytes);
        if (T.Store)          same_wdata: assert (WData == T.WData);
      end
    end
    always_comb cov_same: cover (Same);
  end
endmodule
