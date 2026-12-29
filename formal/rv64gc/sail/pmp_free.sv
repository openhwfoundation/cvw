///////////////////////////////////////////
// pmp_free.sv
//
// Purpose: PMP check with arbitrary answers, for proofs that hold whatever the PMP allows
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// The outputs have no driver.  build() in lib.sh makes them arbitrary, separately for each instance.

module pmp_perm import cvw::*; #(parameter cvw_t P) (
  input  logic [55:6]       Adr,
  input  logic [1:0]        Priv,
  input  logic [15:0][7:0]  Cfg,
  input  logic [15:0][53:0] Addr,
  output logic              X, W, R
);
endmodule
