///////////////////////////////////////////
// regs_equiv.sv
//
// Purpose: Every FP instruction reads the values that the instructions before it have written, and each one that retires writes its register once
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// The FPU in the pipeline of fpu_env.sv.  R is any register.  Old is its value after all the instructions that have left Writeback,
// in program order; New is its value after the one in Writeback too.  Nothing in Writeback can be flushed any more.

`include "config.vh"
import cvw::*;
import fp_class::*;
`include "parameter-defs.vh"

module regs_equiv (
  input logic               clk,
  // arbitrary in every cycle
  input logic               reset,
  input logic [31:0]        InstrD,
  input logic [2:0]         FRM_REGW,
  input logic [1:0]         STATUS_FS,
  input logic [3:0]         ENVCFG_CBE,
  input logic               IllegalIEUFPUInstrD, StructuralStallD,
  input logic               BPWrongE, CSRWriteFenceM, RetM, TrapM, BPRedirectD, LSUStallM, IFUStallF, ExternalStall, WaitM,
  input logic [P.XLEN-1:0]  ForwardedSrcAE, ForwardedSrcBE,
  input logic [P.FLEN-1:0]  ReadDataM,
  input logic [4:0]         AnyR
);
  logic              StallE, StallM, StallW, FlushE, FlushM, FlushW, FPUStallD, FDivBusyE, FWriteIntE, FCvtIntE, IntDivE, W64E, IntDivW;
  logic [2:0]        Funct3E, Funct3M;
  logic [4:0]        RdE, RdM, RdW, SetFflagsM;
  logic              FRegWriteM, FpLoadStoreM, IllegalFPUInstrD, FCvtIntW;
  logic [P.FLEN-1:0] FWriteDataM, ReadDataW;
  logic [P.XLEN-1:0] FIntResM, FCvtIntResW, FIntDivResultW;
  fpu_env #(P) env(.*);
  fpu #(P) a(.*);
  flopen #(P.FLEN) ReadDataMWReg(clk, ~StallW, ReadDataM, ReadDataW);           // as in lsu.sv

  logic Started = 1'b0;
  always_ff @(posedge clk) Started <= 1'b1;
  always_comb if (~Started) start_in_reset: assume (reset);

  // ---- the legal FP instructions in the pipeline ----
  logic [31:0] InstrE, InstrM, InstrW;
  logic        VE, VM, VW;
  always_ff @(posedge clk) begin
    if (~StallE) {VE, InstrE} <= {~FlushE & ~IllegalFPUInstrD, InstrD};
    if (~StallM) {VM, InstrM} <= {~FlushM & VE, InstrE};
    if (~StallW) {VW, InstrW} <= {~FlushW & VM, InstrM};
    if (reset) {VE, VM, VW} <= '0;
  end

  // ---- the register R ----
  logic [4:0]  R;                                                                // chosen in the first cycle, and then constant
  logic [63:0] Old, New;
  logic        MWrites, WWrites;
  always_ff @(posedge clk) if (~Started) R <= AnyR;
  assign MWrites = VM & writes_f(InstrM) & InstrM[11:7] == R;
  assign WWrites = VW & writes_f(InstrW) & InstrW[11:7] == R;
  assign New     = WWrites ? a.FResultW : Old;
  always_ff @(posedge clk)
    if (reset)        Old <= '0;
    else if (~StallW) Old <= New;

  // ---- theorems ----
  // the cycle whose operands count, as in pipe_equiv.sv: the first of a divide or square root, the last in Execute of all others
  logic Use, Early, ReadsX, ReadsY, ReadsZ;
  assign Use    = VE & (divide(InstrE) ? a.IFDivStartE : ~StallE);
  assign Early  = VE & a.fdivsqrt.fdivsqrtfsm.state == 0;                        // Use is still to come, or is now
  assign ReadsX = uses_x(InstrE) & InstrE[19:15] == R;
  assign ReadsY = uses_y(InstrE) & InstrE[24:20] == R;
  assign ReadsZ = uses_z(InstrE) & InstrE[31:27] == R;
  always_comb if (Started) begin
    if (Use) begin
      thm_x:   assert (~ReadsX | a.XE == New);
      thm_y:   assert (~ReadsY | a.PreYE == New);
      thm_z:   assert (~ReadsZ | a.PreZE == New);
      thm_mem: assert (~(ReadsX | ReadsY | ReadsZ) | ~MWrites);                  // so New is complete: nobody in Memory writes R
    end
    // the enables belong to the instruction, and its register is the one of its word
    thm_weW:   assert (a.FRegWriteW == (VW & writes_f(InstrW)) & (~VW | RdW == InstrW[11:7]));
    thm_weM:   assert (FRegWriteM == (VM & writes_f(InstrM)) & FpLoadStoreM == (VM & (load(InstrM) | store(InstrM) | (writes_x(InstrM) & InstrM[31:27] == 5'b11100))));
    thm_xE:    assert (FWriteIntE == (VE & writes_x(InstrE)) & FCvtIntE == (VE & to_int(InstrE)));
    thm_xW:    assert (FCvtIntW == (VW & to_int(InstrW)));
    // the register file holds New after the write in this cycle
    if (~reset) thm_rf: assert (a.fregfile.model.rfNow[R] == New);
  end

  // ---- invariants ----
  // FResSel of a legal instruction: 10 access or fclass, 11 fmv.x, 01 the postprocessor, 00 the others
  function automatic logic [1:0] selof(input logic [31:0] I);
    if (load(I) | store(I))                              return 2'b10;
    else if (fma(I) | divide(I) | I[31:27] <= 5'b00010 | I[31:27] == 5'b11010 | I[31:27] == 5'b11000 | (I[31:27] == 5'b01000 & I[24:22] == 0)) return 2'b01;
    else if (I[31:27] == 5'b11100)                       return {1'b1, ~I[12]};
    else                                                 return 2'b00;
  endfunction
  always_comb if (Started) begin
    inv_opE:   assert (~VE | isfp(InstrE));
    inv_opM:   assert (~VM | isfp(InstrM));
    inv_opW:   assert (~VW | isfp(InstrW));
    inv_rdE:   assert (~VE | (RdE == InstrE[11:7] & {a.Adr3E, a.Adr2E, a.Adr1E} == {InstrE[31:27], InstrE[24:15]}));
    inv_rdM:   assert (~VM | RdM == InstrM[11:7]);
    inv_weE:   assert (a.FRegWriteE == (VE & writes_f(InstrE)));
    inv_selE:  assert (a.FResSelE == (VE ? selof(InstrE) : 2'b00));
    inv_selM:  assert (a.FResSelM == (VM ? selof(InstrM) : 2'b00));
    inv_cvtE:  assert (a.FCvtIntE == (VE & to_int(InstrE)) & a.FWriteIntE == (VE & writes_x(InstrE)));
    inv_cvtM:  assert (a.fctrl.FCvtIntM == (VM & to_int(InstrM)) & a.FWriteIntM == (VM & writes_x(InstrM)));
    inv_rf:    assert (a.fregfile.model.rf[R] == Old | (WWrites & a.fregfile.model.rf[R] == New));
    if (Early) begin
      inv_mem: assert (~(ReadsX | ReadsY | ReadsZ) | ~MWrites);
      inv_x:   assert (~ReadsX | WWrites | a.FRD1E == Old);
      inv_y:   assert (~ReadsY | WWrites | a.FRD2E == Old);
      inv_z:   assert (~ReadsZ | WWrites | a.FRD3E == Old);
    end
    inv_state: assert (a.fdivsqrt.fdivsqrtfsm.state != 3);
    inv_div:   assert (a.fdivsqrt.fdivsqrtfsm.state == 0 | (VE & divide(InstrE)) | IntDivE);
    inv_start: assert (a.fdivsqrt.fdivsqrtfsm.state != 0 | a.FDivStartE == (VE & divide(InstrE)));
    inv_int:   assert (~(VE & IntDivE));
  end

  // ---- covers ----
  always_comb begin
    cov_fwd:   cover (Started & Use & fma(InstrE) & ReadsX & ReadsY & ReadsZ & WWrites & New == 64'h5a);     // all three operands forwarded
    cov_load:  cover (Started & Use & divide(InstrE) & ReadsX & WWrites & load(InstrW) & New == 64'h5a);
    cov_old:   cover (Started & Use & store(InstrE) & ReadsY & ~WWrites & Old == 64'h5a);
    cov_stall: cover (Started & Early & ReadsX & WWrites & StallW);
  end

  // The path from Memory to Execute (select 10) is never used for an operand that counts: fhazard.sv stalls every reader for a cycle,
  // so the writer is in Writeback when the reader is in Execute.  Mutants of that path cannot be caught.
  always_comb if (Started & ~reset & a.FPUActiveE)
    obs_dead: assert (~(a.XEnE & a.ForwardXE == 2'b10) & ~(a.YEnE & a.ForwardYE == 2'b10) & ~(a.ZEnE & ~a.OpCtrlE[2] & a.ForwardZE == 2'b10));
endmodule
