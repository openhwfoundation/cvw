///////////////////////////////////////////
// pmp_lines.sv
//
// Purpose: PMP check that looks the answers for two 64-byte blocks up in its inputs, for the proofs about memory
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// An access asks about two blocks at most.  The property file gives {X, W, R} for them through Cfg and the block numbers through Addr,
// and gives the same to Sail (memory.sail).  Another block, or another privilege than the expected one, gets an arbitrary answer.

module pmp_perm import cvw::*; #(parameter cvw_t P) (
  input  logic [55:6]       Adr,
  input  logic [1:0]        Priv,
  input  logic [15:0][7:0]  Cfg,
  input  logic [15:0][53:0] Addr,
  output logic              X, W, R
);
  logic [2:0] Any;                    // no driver, so arbitrary
  assign {X, W, R} = Priv != Cfg[2][1:0]     ? Any :
                     Adr == Addr[0][49:0]    ? Cfg[0][2:0] :
                     Adr == Addr[1][49:0]    ? Cfg[1][2:0] : Any;
endmodule
