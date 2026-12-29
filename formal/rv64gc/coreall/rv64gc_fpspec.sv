///////////////////////////////////////////
// rv64gc_fpspec.sv
//
// Purpose: Which floating-point instructions exist, and what each one reads and writes, transcribed from the ISA manual
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////


// F, D, Zfh and Zfa on RV64.  Chapters "F", "D", "Zfh" and "Zfa" of the unprivileged manual; Sail: the encdec clauses of the F, D, Zfh and Zfa files.
// The machine that rv64gc_spec.sv, rv64gc_priv.sv and this file describe, for a legal instruction other than a load or store:
//   {FP result, integer result, flags} = F(Instr, rm, f[rs1], f[rs2], f[rs3], x[rs1]), each operand only where the instruction reads it
//   f[rd] or x[rd] gets the result, fflags accrues the flags, and mstatus.FS becomes Dirty if f[rd] is written or a flag is raised.
// F is not defined here.  ../fpu/CONTRACT.md names the theorem that says what F is, for each instruction.

package rv64gc_fp_pkg;
  typedef struct packed {
    logic Load, Store;
    logic X1;                       // reads x[rs1], as an operand or as the address
    logic F1, F2, F3;               // reads f[rs1], f[rs2], f[rs3]
    logic WritesX, WritesF;         // writes x[rd], f[rd]
  } fpdec_t;
endpackage

module rv64gc_fpdec import rv64gc_fp_pkg::*; (
  input  logic [31:0] Instr,        // after decompression
  input  logic        FpOn,         // mstatus.FS is not Off
  input  logic [2:0]  Frm,          // fcsr.frm
  output logic        Legal,
  output fpdec_t      D             // 0 if the instruction is not legal
);
  logic [4:0] F5, Rs2;
  logic [1:0] Fmt;
  logic [2:0] Rm;
  logic       FmtOK, RmOK, Found;
  fpdec_t     E;
  assign {F5, Fmt, Rs2} = Instr[31:20];
  assign Rm    = Instr[14:12];
  assign FmtOK = Fmt != 2'b11;                                          // 00 is S, 01 is D, 10 is H; Q does not exist
  assign RmOK  = Rm == 3'b111 ? Frm <= 3'd4 : Rm <= 3'd4;               // a reserved rounding mode is illegal, static or dynamic

  always_comb begin
    Found = 1'b0;
    E     = '0;
    case (Instr[6:0])
      7'b0000111: begin                                                 // FLH, FLW, FLD
        Found = Rm inside {3'b001, 3'b010, 3'b011};
        {E.Load, E.X1, E.WritesF} = 3'b111;
      end
      7'b0100111: begin                                                 // FSH, FSW, FSD
        Found = Rm inside {3'b001, 3'b010, 3'b011};
        {E.Store, E.X1, E.F2} = 3'b111;
      end
      7'b1000011, 7'b1000111, 7'b1001011, 7'b1001111: begin             // FMADD, FMSUB, FNMSUB, FNMADD
        Found = FmtOK & RmOK;
        {E.F1, E.F2, E.F3, E.WritesF} = 4'b1111;
      end
      7'b1010011: if (FmtOK)
        case (F5)
          5'b00000, 5'b00001, 5'b00010, 5'b00011: begin                 // FADD, FSUB, FMUL, FDIV
            Found = RmOK;
            {E.F1, E.F2, E.WritesF} = 3'b111;
          end
          5'b01011: begin                                               // FSQRT
            Found = Rs2 == 5'd0 & RmOK;
            {E.F1, E.WritesF} = 2'b11;
          end
          5'b00100: begin                                               // FSGNJ, FSGNJN, FSGNJX
            Found = Rm <= 3'd2;
            {E.F1, E.F2, E.WritesF} = 3'b111;
          end
          5'b00101: begin                                               // FMIN, FMAX, FMINM, FMAXM
            Found = Rm <= 3'd3;
            {E.F1, E.F2, E.WritesF} = 3'b111;
          end
          5'b01000: begin                                               // FCVT from the format in rs2, FROUND (4), FROUNDNX (5)
            Found = (Rs2 <= 5'd2 & Rs2[1:0] != Fmt | Rs2 == 5'd4 | Rs2 == 5'd5) & RmOK;
            {E.F1, E.WritesF} = 2'b11;
          end
          5'b10100: begin                                               // FLE, FLT, FEQ, FLEQ, FLTQ
            Found = Rm <= 3'd2 | Rm == 3'd4 | Rm == 3'd5;
            {E.F1, E.F2, E.WritesX} = 3'b111;
          end
          5'b11000: begin                                               // FCVT.W, WU, L, LU, and FCVTMOD.W.D with rm = RTZ
            Found = Rs2 <= 5'd3 & RmOK | Rs2 == 5'd8 & Fmt == 2'b01 & Rm == 3'b001;
            {E.F1, E.WritesX} = 2'b11;
          end
          5'b11010: begin                                               // FCVT from W, WU, L, LU
            Found = Rs2 <= 5'd3 & RmOK;
            {E.X1, E.WritesF} = 2'b11;
          end
          5'b11100: begin                                               // FMV.X (0), FCLASS (1)
            Found = Rs2 == 5'd0 & Rm <= 3'd1;
            {E.F1, E.WritesX} = 2'b11;
          end
          5'b11110: begin                                               // FMV.H.X, FMV.W.X, FMV.D.X (rs2 = 0), FLI (rs2 = 1, and rs1 is the constant)
            Found = Rs2 <= 5'd1 & Rm == 3'd0;
            {E.X1, E.WritesF} = {Rs2 == 5'd0, 1'b1};
          end
          default: ;
        endcase
      default: ;
    endcase
  end
  assign Legal = Found & FpOn;
  assign D     = Legal ? E : '0;
endmodule
