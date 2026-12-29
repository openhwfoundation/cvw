///////////////////////////////////////////
// any.sv
//
// Purpose: A value that the proof treats as arbitrary in every cycle; build.sh turns the undriven net into $anyseq
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

module any #(parameter WIDTH = 1) (output logic [WIDTH-1:0] y);
  logic [WIDTH-1:0] Undriven;
  assign y = Undriven;
endmodule
