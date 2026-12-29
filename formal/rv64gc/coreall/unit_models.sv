///////////////////////////////////////////
// unit_models.sv
//
// Purpose: Take the place of the large combinational units of the ALU: arbitrary results
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////


// The core proof shows that the operands and the selection are those of the instruction that uses the result.

module zbc import cvw::*; #(parameter cvw_t P) (
  input  logic [P.XLEN-1:0] A, RevA, B,
  input  logic [1:0]        Funct3,
  output logic [P.XLEN-1:0] ZBCResult);
  any #(P.XLEN) result(ZBCResult);
endmodule

module zbkx #(parameter WIDTH = 32) (
  input  logic [WIDTH-1:0] A, B,
  input  logic             ZBKXSelect,
  output logic [WIDTH-1:0] ZBKXResult);
  any #(WIDTH) result(ZBKXResult);
endmodule

module zknde64 import cvw::*; #(parameter cvw_t P) (
  input  logic [63:0] A, B,
  input  logic [3:0]  round, ZKNSelect,
  output logic [63:0] ZKNDEResult);
  any #(64) result(ZKNDEResult);
endmodule

module zknh64 (
  input  logic [63:0] A,
  input  logic [3:0]  ZKNHSelect,
  output logic [63:0] ZKNHResult);
  any #(64) result(ZKNHResult);
endmodule
