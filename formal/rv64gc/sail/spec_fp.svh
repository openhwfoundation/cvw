// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// The floating-point ports of the specification.  A text without rv64gc_fpspec.sv does not have them, and stops at floating-point instructions
// with FS on; lib.sh then leaves FP_SPEC undefined.
`ifdef FP_SPEC
  // For the proofs about other instructions: these inputs are arbitrary, as nothing drives the signals
  logic        AnyFpOn;
  logic [2:0]  AnyFrm;
  logic [63:0] AnyFpStore, AnyFpInt;
  `define FP_ANY  .FpOn(AnyFpOn), .Frm(AnyFrm), .FpStoreVal(AnyFpStore), .FpIntVal(AnyFpInt), .FpD(), .FpLoadVal(),
  `define FP_DATA .FpOn, .Frm, .FpStoreVal, .FpIntVal('0), .FpD, .FpLoadVal,
  `define FP_ZERO .FpOn, .Frm, .FpStoreVal('0), .FpIntVal('0), .FpD, .FpLoadVal(),
  `define FP_NONE .FpWritesF(1'b0), .FpFlags('0),
  `define FP_PRIV .FpWritesF(FpD.WritesF), .FpFlags,
`else
  `define FP_ANY
  `define FP_DATA
  `define FP_ZERO
  `define FP_NONE
  `define FP_PRIV
`endif
