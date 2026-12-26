///////////////////////////////////////////
// enabled_equiv.sv
//
// Purpose: Prove that table.sail gives the same enabled extensions as the official currentlyEnabled
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// Combinational: every extension, in every state

module enabled_equiv (
  input t_extension Ext
);
  logic Same;
  sail_toplevel sail_globals(.arg0(Ext), .sail_return(Same));

  always_comb begin
    known:     assume (Ext <= Ext.last());        // the encoding has unused values
    same:      assert (Same);
    cov_m:     cover (Ext == Ext_M);
    cov_h:     cover (Ext == Ext_H);
  end
endmodule
