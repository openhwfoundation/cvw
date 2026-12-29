///////////////////////////////////////////
// coverage.sv
//
// Purpose: Every instruction word that the FPU accepts belongs to exactly one of the classes below, and each class has a finished proof
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// The conditions are the hypotheses of the proofs, not those of src/fpu/fctrl.sv.  CONTRACT.md says which theorem covers which class.

`include "config.vh"
import cvw::*;
`include "parameter-defs.vh"

module coverage (
  input logic               clk, reset, StallE, StallM, StallW, FlushE, FlushM, FlushW, IntDivE, W64E,
  input logic [31:0]        InstrD,
  input logic [2:0]         FRM_REGW, Funct3E, Funct3M,
  input logic [1:0]         STATUS_FS,
  input logic [P.XLEN-1:0]  ForwardedSrcAE, ForwardedSrcBE,
  input logic [P.FLEN-1:0]  ReadDataW,
  input logic [4:0]         RdE, RdM, RdW
);
  logic              FPUStallD, FDivBusyE, FWriteIntE, FCvtIntE, FRegWriteM, FpLoadStoreM, IllegalFPUInstrD, FCvtIntW;
  logic [P.FLEN-1:0] FWriteDataM;
  logic [P.XLEN-1:0] FIntResM, FCvtIntResW, FIntDivResultW;
  logic [4:0]        SetFflagsM;
  fpu #(P) dut(.*);

  logic [6:0]  op;
  logic [4:0]  f5, rs2;
  logic [2:0]  f3, rm;
  logic [1:0]  fmt;
  logic        Fp, RmOk;
  assign {f5, fmt, rs2} = InstrD[31:20];
  assign f3   = InstrD[14:12];
  assign op   = InstrD[6:0];
  assign rm   = f3 == 3'b111 ? FRM_REGW : f3;
  assign RmOk = rm <= 3'd4;
  assign Fp   = op == 7'b1010011 & fmt != 2'b11;               // OP-FP in single (00), double (01) or half (10)

  localparam N = 22;
  logic [N-1:0] Class;
  assign Class[0]  = (op == 7'b1000011 | op == 7'b1000111 | op == 7'b1001011 | op == 7'b1001111) & fmt != 2'b11 & RmOk; // fmadd fmsub fnmsub fnmadd
  assign Class[1]  = Fp & f5 == 5'b00000 & RmOk;                                                           // fadd
  assign Class[2]  = Fp & f5 == 5'b00001 & RmOk;                                                           // fsub
  assign Class[3]  = Fp & f5 == 5'b00010 & RmOk;                                                           // fmul
  assign Class[4]  = Fp & f5 == 5'b00011 & RmOk;                                                           // fdiv
  assign Class[5]  = Fp & f5 == 5'b01011 & rs2 == 0 & RmOk;                                                // fsqrt
  assign Class[6]  = Fp & f5 == 5'b10100 & f3 <= 3'd2;                                                     // fle flt feq
  assign Class[7]  = Fp & f5 == 5'b10100 & (f3 == 3'd4 | f3 == 3'd5);                                      // fleq fltq
  assign Class[8]  = Fp & f5 == 5'b00101 & f3 <= 3'd1;                                                     // fmin fmax
  assign Class[9]  = Fp & f5 == 5'b00101 & (f3 == 3'd2 | f3 == 3'd3);                                      // fminm fmaxm
  assign Class[10] = Fp & f5 == 5'b11100 & rs2 == 0 & f3 == 3'd1;                                          // fclass
  assign Class[11] = Fp & f5 == 5'b00100 & f3 <= 3'd2;                                                     // fsgnj fsgnjn fsgnjx
  assign Class[12] = Fp & f5 == 5'b01000 & rs2 <= 5'd2 & rs2[1:0] != fmt & RmOk;                           // fcvt between formats
  assign Class[13] = Fp & f5 == 5'b11010 & rs2 <= 5'd3 & RmOk;                                             // fcvt from integer
  assign Class[14] = Fp & f5 == 5'b11000 & rs2 <= 5'd3 & RmOk;                                             // fcvt to integer
  assign Class[15] = Fp & f5 == 5'b01000 & (rs2 == 5'd4 | rs2 == 5'd5) & RmOk;                             // fround froundnx
  assign Class[16] = Fp & f5 == 5'b11110 & rs2 == 5'd1 & f3 == 0;                                          // fli
  assign Class[17] = InstrD[31:20] == 12'hc28 & f3 == 3'd1 & op == 7'b1010011;                             // fcvtmod.w.d
  assign Class[18] = Fp & f5 == 5'b11100 & rs2 == 0 & f3 == 0;                                             // fmv.x.h fmv.x.w fmv.x.d
  assign Class[19] = Fp & f5 == 5'b11110 & rs2 == 0 & f3 == 0;                                             // fmv.h.x fmv.w.x fmv.d.x
  assign Class[20] = op == 7'b0000111 & (f3 == 3'd1 | f3 == 3'd2 | f3 == 3'd3);                            // flh flw fld
  assign Class[21] = op == 7'b0100111 & (f3 == 3'd1 | f3 == 3'd2 | f3 == 3'd3);                            // fsh fsw fsd
  // fcvtmod.w.d has rs2 = 8, so it is not in class 14

  always_comb begin
    thm_all:  assert (IllegalFPUInstrD == ~(STATUS_FS != 0 & |Class));
    thm_one:  assert ($onehot0(Class));
  end
  for (genvar i = 0; i < N; i++) begin : c
    always_comb cov_class: cover (Class[i] & ~IllegalFPUInstrD);
  end
endmodule
