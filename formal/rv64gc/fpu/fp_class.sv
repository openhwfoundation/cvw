///////////////////////////////////////////
// fp_class.sv
//
// Purpose: What each FP instruction reads and writes, from the RISC-V specification.  Only for legal instructions
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

package fp_class;
  function automatic logic op_fp(input logic [31:0] I);    return I[6:0] == 7'b1010011; endfunction
  function automatic logic load(input logic [31:0] I);     return I[6:0] == 7'b0000111; endfunction
  function automatic logic store(input logic [31:0] I);    return I[6:0] == 7'b0100111; endfunction
  function automatic logic fma(input logic [31:0] I);      return I[6:4] == 3'b100; endfunction          // fmadd fmsub fnmsub fnmadd
  function automatic logic divide(input logic [31:0] I);   return op_fp(I) & (I[31:27] == 5'b00011 | I[31:27] == 5'b01011); endfunction
  function automatic logic to_int(input logic [31:0] I);                                                 // fcvt.w.s, fcvtmod.w.d, ...
    return op_fp(I) & I[31:27] == 5'b11000;
  endfunction

  function automatic logic isfp(input logic [31:0] I);                                                   // one of the seven FP opcodes
    return op_fp(I) | load(I) | store(I) | (fma(I) & I[1:0] == 2'b11);
  endfunction

  // the integer register rs1: fcvt.s.w, fmv.w.x, ...  (loads and stores read it in the IEU, not here)
  function automatic logic uses_a(input logic [31:0] I);
    return op_fp(I) & (I[31:27] == 5'b11010 | (I[31:27] == 5'b11110 & I[24:20] == 0));
  endfunction
  // the FP registers rs1, rs2 and rs3
  function automatic logic uses_x(input logic [31:0] I);
    return ~load(I) & ~store(I) & ~uses_a(I) & ~(op_fp(I) & I[31:27] == 5'b11110);                     // the last is fli
  endfunction
  function automatic logic uses_y(input logic [31:0] I);
    return fma(I) | store(I) | (op_fp(I) & (I[31:27] <= 5'b00101 | I[31:27] == 5'b10100));
  endfunction
  function automatic logic uses_z(input logic [31:0] I);   return fma(I); endfunction

  // the integer register rd: comparisons, fclass, fmv.x.w, fcvt.w.s, ...
  function automatic logic writes_x(input logic [31:0] I);
    return op_fp(I) & (I[31:27] == 5'b10100 | I[31:27] == 5'b11000 | I[31:27] == 5'b11100);
  endfunction
  // the FP register rd
  function automatic logic writes_f(input logic [31:0] I); return ~store(I) & ~writes_x(I); endfunction
endpackage
