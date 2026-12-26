///////////////////////////////////////////
// mul_ring.sv
//
// Purpose: Expand a product of two sums
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// mdu.sh proves this for all 64-bit values.  mul_case.sv and div_ghost.sv then assume it for the
// values they connect here.

module mul_ring #(parameter W = 64) (
  input  logic [W-1:0] X, Y, C, D
);
  always_comb ring_expand: assert ((X + C) * (Y + D) == X*Y + D*X + C*Y + C*D);
endmodule
