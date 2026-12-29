///////////////////////////////////////////
// fdecode_equiv.sv
//
// Purpose: Prove that Wally's decompressor and floating-point decoder accept the words that the official Sail decoder accepts
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// Combinational: every word with a floating-point opcode after decompression, every FS and every frm.  This compares the RTL itself, because
// rv64gc_spec only classifies these words.  The pipeline registers in fctrl.sv are cut: only its outputs for the Decode stage are used.

`include "config.vh"
import cvw::*;
`include "parameter-defs.vh"

module fdecode_equiv (
  input logic        clk,
  input logic [31:0] Raw,
  input logic [2:0]  Frm                     // Sail's decoder does not read frm
);
  `include "sail_state.svh"
  sail_toplevel sail_globals(.arg0(Raw), .*);
  `include "clauses.svh"

  logic [NCLAUSE-1:0] Match, Mine, First;
  assign Match = AllMatch[NCLAUSE-1:0];
  assign Mine  = Match & (Raw[1:0] == 2'b11 ? WORD : ~WORD);
  assign First = Mine & -Mine;

  logic [31:0] Instr;
  logic        IllegalComp, IllegalFPU, FpOp, BadDynamic, UsesRm;
  decompress #(P) decompress(.InstrRawD(Raw), .InstrD(Instr), .IllegalCompInstrD(IllegalComp));
  fctrl #(P) fctrl(.clk, .reset(1'b0), .StallE(1'b0), .StallM(1'b0), .StallW(1'b0), .FlushE(1'b0), .FlushM(1'b0), .FlushW(1'b0), .IntDivE(1'b0),
    .FRM_REGW(Frm), .STATUS_FS(in_mstatus.bits[14:13]), .FDivBusyE(1'b0), .InstrD(Instr), .Funct7D(Instr[31:25]), .OpD(Instr[6:0]),
    .Rs2D(Instr[24:20]), .Funct3D(Instr[14:12]), .IllegalFPUInstrD(IllegalFPU));
  assign FpOp = Instr[6:0] inside {7'b0000111, 7'b0100111, 7'b1010011, 7'b1000011, 7'b1000111, 7'b1001011, 7'b1001111};

  // Sail decodes an instruction with a dynamic rounding mode and a reserved frm, and its execute then calls it illegal
  localparam logic [NCLAUSE-1:0] ROUNDS = OP_F_MADD_TYPE_S | OP_F_MADD_TYPE_D | OP_F_MADD_TYPE_H | OP_F_BIN_RM_TYPE_S | OP_F_BIN_RM_TYPE_D | OP_F_BIN_RM_TYPE_H |
    OP_F_UN_RM_FF_TYPE_S | OP_F_UN_RM_FF_TYPE_D | OP_F_UN_RM_FF_TYPE_H | OP_F_UN_RM_FX_TYPE_S | OP_F_UN_RM_FX_TYPE_D | OP_F_UN_RM_FX_TYPE_H |
    OP_F_UN_RM_XF_TYPE_S | OP_F_UN_RM_XF_TYPE_D | OP_F_UN_RM_XF_TYPE_H | OP_FROUND_S | OP_FROUND_D | OP_FROUND_H | OP_FROUNDNX_S | OP_FROUNDNX_D | OP_FROUNDNX_H;
  assign UsesRm     = |(First & ROUNDS);
  assign BadDynamic = UsesRm & Instr[14:12] == 3'b111 & Frm inside {3'b101, 3'b110, 3'b111};

  // The assumptions are those of decode_equiv.sv
  always_comb misa: assume (in_misa.bits == {2'b10, 36'b0, P.MISA[25:0]});
  always_comb vtype: assume (~in_vtype.bits[5]);
  // SXL and UXL are always 2, which step_equiv.sv proves
  always_comb xl: assume (in_mstatus.bits[35:32] == 4'b1010);
  always_comb mode: assume (in_cur_privilege == Machine | in_cur_privilege == Supervisor | in_cur_privilege == User);

  always_comb begin
    no_exception: assert (~sail_have_exception);                       // Sail's functions run to their end
    if (FpOp & ~IllegalComp)
      legal: assert (IllegalFPU == (Mine == '0 | BadDynamic));
    other:   assert ((First & FLOAT) == '0 | (FpOp & ~IllegalComp));                    // no other word is a floating-point instruction
    cov_comp: cover (Raw[1:0] != 2'b11 & |(First & FLOAT) & ~IllegalFPU);
    cov_dyn:  cover (BadDynamic);
    cov_off:  cover (IllegalFPU & FpOp & in_mstatus.bits[14:13] == 2'b00 & Raw[14:0] == 15'h2007);
    cov_zfa:  cover (|(First & OP_FCVTMOD_W_D) & ~IllegalFPU);
    cov_ill:  cover (IllegalFPU & FpOp & in_mstatus.bits[14:13] != 2'b00);
  end
endmodule
