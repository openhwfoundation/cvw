///////////////////////////////////////////
// regfile_any.sv
//
// Purpose: Stands in for src/ieu/regfile.sv in int_equiv.sv: a read gives any value in every cycle
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

module regfile #(parameter XLEN, E_SUPPORTED, LATCH_BASED) (
  input  logic            clk, reset, we3,
  input  logic [4:0]      a1, a2, a3,
  input  logic [XLEN-1:0] wd3,
  output logic [XLEN-1:0] rd1, rd2
);
  logic [XLEN-1:0] Any1, Any2;      // no driver: lib.sh makes them arbitrary
  assign rd1 = Any1;
  assign rd2 = Any2;
endmodule
