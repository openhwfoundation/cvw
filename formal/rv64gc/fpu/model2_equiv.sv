///////////////////////////////////////////
// model2_equiv.sv
//
// Purpose: The FPU in the pipeline does what fpu_model2.sv allows, cycle by cycle
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// Both get the same inputs.  The arbitrary values of the model are chosen to be those of the RTL (choose_*).  A choice is not an assumption
// about the RTL: the model allows every value there, and the assertions show that with this choice all outputs are equal.

`include "config.vh"
import cvw::*;
import fp_class::*;
`include "parameter-defs.vh"

module model2_equiv (
  input logic              clk, reset,
  input logic [31:0]       InstrD,
  input logic [1:0]        STATUS_FS,
  input logic [2:0]        FRM_REGW,
  input logic [3:0]        ENVCFG_CBE,
  input logic              IllegalIEUFPUInstrD, StructuralStallD,
  input logic              BPWrongE, CSRWriteFenceM, RetM, TrapM, BPRedirectD, LSUStallM, IFUStallF, ExternalStall, WaitM,
  input logic [P.XLEN-1:0] ForwardedSrcAE, ForwardedSrcBE,
  input logic [P.FLEN-1:0] ReadDataW
);
  localparam logic [1:0] IDLE = 2'd0, BUSY = 2'd1, DONE = 2'd2;
  typedef struct packed {
    logic              FPUStallD, FDivBusyE, FWriteIntE, FCvtIntE, FRegWriteM, FpLoadStoreM, IllegalFPUInstrD, FCvtIntW;
    logic [4:0]        SetFflagsM;
    logic [P.FLEN-1:0] FWriteDataM;
    logic [P.XLEN-1:0] FIntResM, FCvtIntResW, FIntDivResultW;
  } out_t;
  out_t R, M;                                  // outputs of the RTL and of the model
  logic              StallE, StallM, StallW, FlushE, FlushM, FlushW, IntDivE, W64E, IntDivW;
  logic [2:0]        Funct3E, Funct3M;
  logic [4:0]        RdE, RdM, RdW;

  fpu_env #(P) env(.*, .FPUStallD(R.FPUStallD), .FDivBusyE(R.FDivBusyE), .FWriteIntE(R.FWriteIntE), .FCvtIntE(R.FCvtIntE));
  fpu #(P) dut(.*, .FPUStallD(R.FPUStallD), .FDivBusyE(R.FDivBusyE), .FWriteIntE(R.FWriteIntE), .FCvtIntE(R.FCvtIntE), .FRegWriteM(R.FRegWriteM),
    .FpLoadStoreM(R.FpLoadStoreM), .FWriteDataM(R.FWriteDataM), .FIntResM(R.FIntResM), .IllegalFPUInstrD(R.IllegalFPUInstrD), .SetFflagsM(R.SetFflagsM),
    .FCvtIntResW(R.FCvtIntResW), .FCvtIntW(R.FCvtIntW), .FIntDivResultW(R.FIntDivResultW));
  fpu_model #(P) m(.*, .FPUStallD(M.FPUStallD), .FDivBusyE(M.FDivBusyE), .FWriteIntE(M.FWriteIntE), .FCvtIntE(M.FCvtIntE), .FRegWriteM(M.FRegWriteM),
    .FpLoadStoreM(M.FpLoadStoreM), .FWriteDataM(M.FWriteDataM), .FIntResM(M.FIntResM), .IllegalFPUInstrD(M.IllegalFPUInstrD), .SetFflagsM(M.SetFflagsM),
    .FCvtIntResW(M.FCvtIntResW), .FCvtIntW(M.FCvtIntW), .FIntDivResultW(M.FIntDivResultW));

  // The run starts in reset
  logic Started = 1'b0;
  always_ff @(posedge clk) Started <= 1'b1;
  always_comb if (~Started) start_in_reset: assume (reset);

  logic Reset1 = 1'b0;                         // reset has been sampled
  always_ff @(posedge clk) Reset1 <= 1'b1;

  // The model's choices
  logic [1:0] State;
  assign State = dut.fdivsqrt.fdivsqrtfsm.state;
  always_comb begin
    choose_res:    assume (m.AnyRes == {dut.FpResM, dut.FIntResM, dut.FCvtIntResM, dut.SetFflagsM, dut.FWriteDataM});
    choose_end:    assume (m.AnyEnd == (State == BUSY ? dut.fdivsqrt.fdivsqrtfsm.step == 1 | dut.fdivsqrt.WZeroE : dut.fdivsqrt.fdivsqrtfsm.SpecialCaseE));
    choose_result: assume (m.AnyResult == dut.FIntDivResultM);
  end

  // The theorem: all outputs are equal in every cycle
  always_comb if (Started) begin
    thm_ctl:    assert ({R.FPUStallD, R.FDivBusyE, R.FWriteIntE, R.FCvtIntE, R.FRegWriteM, R.FpLoadStoreM, R.IllegalFPUInstrD, R.FCvtIntW} ==
                        {M.FPUStallD, M.FDivBusyE, M.FWriteIntE, M.FCvtIntE, M.FRegWriteM, M.FpLoadStoreM, M.IllegalFPUInstrD, M.FCvtIntW});
  end
  // The values and the FP registers: from the first cycle after a reset
  always_comb if (Reset1 & ~reset) begin
    thm_flags:  assert (R.SetFflagsM == M.SetFflagsM);
    thm_data:   assert (R.FWriteDataM == M.FWriteDataM);
    thm_int:    assert ({R.FIntResM, R.FCvtIntResW} == {M.FIntResM, M.FCvtIntResW});
    thm_div:    assert (R.FIntDivResultW == M.FIntDivResultW);
    thm_wd:     assert (dut.FRegWriteW == m.FRegWriteW & dut.FResultW == m.FResultW);
    thm_regs:   assert (dut.fregfile.model.rf == m.fregfile.model.rf);
    // the tag is what pipe_equiv.sv calls the operands of the instruction: the RTL's, in the first cycle of a division, and in the last in Execute of others
    if (m.OnE & (divide(m.InstrE) ? dut.IFDivStartE : ~StallE)) thm_tag: assert ({m.TagE.X, m.TagE.Y, m.TagE.Z, m.TagE.A} == {dut.XE, dut.PreYE, dut.PreZE, ForwardedSrcAE});
  end

  // Invariants
  always_comb if (Reset1) begin
    inv_ctlE:  assert ({dut.FRegWriteE, dut.FWriteIntE, dut.FCvtIntE, dut.FResSelE, dut.FDivStartE} == {m.FRegWriteE, m.fctrl.FWriteIntE, m.fctrl.FCvtIntE, m.FResSelE, m.FDivStartE});
    inv_ctlM:  assert ({dut.FRegWriteM, dut.FWriteIntM, dut.fctrl.FCvtIntM, dut.FResSelM} == {m.fctrl.FRegWriteM, m.FWriteIntM, m.fctrl.FCvtIntM, m.FResSelM});
    inv_ctlW:  assert ({dut.FRegWriteW, dut.FCvtIntW, dut.FResSelW} == {m.FRegWriteW, m.fctrl.FCvtIntW, m.FResSelW});
    inv_adr:   assert ({dut.Adr1E, dut.Adr2E, dut.Adr3E} == {m.Adr1E, m.Adr2E, m.Adr3E});
    inv_rd:    assert ({dut.FRD1E, dut.FRD2E, dut.FRD3E} == {m.FRD1E, m.FRD2E, m.FRD3E});
    inv_resW:  assert ({dut.FpResW, dut.FCvtIntResW, dut.FIntDivResultW} == {m.FpResW, m.FCvtIntResW, m.FIntDivResultW});
    if (m.Held & m.TagM.On) begin
      inv_heldF: assert (~(m.FRegWriteM & ~m.Access) | m.HeldM.Fp == dut.FpResM);
      inv_heldI: assert (~m.FWriteIntM | m.HeldM.Int == dut.FIntResM);
      inv_heldC: assert (~m.FCvtIntM | m.HeldM.Cvt == dut.FCvtIntResM);
      if (~m.Access) inv_heldG: assert (m.HeldM.Flags == dut.SetFflagsM);
    end
    inv_cvtM:  assert (m.FCvtIntM == dut.fctrl.FCvtIntM);
    inv_res:   assert (~(dut.FRegWriteE & dut.FResSelE == 2'b11) & ~(dut.FRegWriteM & dut.FResSelM == 2'b11));   // 11 is fmv.x.*
    inv_cvtE:  assert (~dut.FCvtIntE | dut.FWriteIntE & dut.FResSelE == 2'b01 & dut.PostProcSelE == 2'b00);
    inv_cvtM2: assert (~m.FCvtIntM | dut.FWriteIntM & dut.FResSelM == 2'b01 & dut.PostProcSelM == 2'b00);
    // what comes from the rounder has a legal rounding mode and a legal format (the one of the result, in OpCtrl, for a conversion between formats)
    if (m.OnE & dut.FResSelE == 2'b01) inv_rmE: assert (dut.FrmE <= 3'd4 & dut.FmtE != 2'b11 &
      (dut.FWriteIntE | dut.PostProcSelE != 2'b00 | dut.OpCtrlE[2] | dut.OpCtrlE[1:0] != 2'b11));
    if (m.TagM.On & dut.FResSelM == 2'b01) inv_rmM: assert (dut.FrmM <= 3'd4 & dut.FmtM != 2'b11 &
      (dut.FWriteIntM | dut.PostProcSelM != 2'b00 | dut.OpCtrlM[2] | dut.OpCtrlM[1:0] != 2'b11));
    // no flags without an FP instruction, or for loads and stores: their OpCtrl[2] is 0
    inv_int:   assert (~(IntDivE & m.OnE));
    inv_offE:  assert (m.OnE ? isfp(m.InstrE) : {dut.FRegWriteE, dut.FWriteIntE, dut.FCvtIntE, dut.FResSelE, dut.PostProcSelE, dut.OpCtrlE, dut.ZfaE, dut.ZfaFRoundNXE} == 0);
    if (m.OnE & (load(m.InstrE) | store(m.InstrE))) inv_mem: assert (~dut.OpCtrlE[2] & ~dut.FWriteIntE & dut.FResSelE == 2'b10);
    if (m.OnE & store(m.InstrE)) inv_store: assert (dut.PostProcSelE == 2'b00);
    inv_offM:  assert (m.TagM.On | {dut.FRegWriteM, dut.FWriteIntM, m.FCvtIntM, dut.FResSelM, dut.PostProcSelM, dut.PreNVM, dut.PreNXM} == 0);
    // only a division looks at the divider, and it is not running while a division is in Memory
    inv_selE:  assert (dut.PostProcSelE != 2'b11 & (dut.PostProcSelE != 2'b01 | m.OnE & divide(m.InstrE)));
    inv_selM:  assert (dut.PostProcSelM != 2'b11 & (dut.PostProcSelM != 2'b01 | m.TagM.On & divide(m.TagM.Instr) & State != BUSY));
    if (m.TagM.On & m.Access) inv_memM: assert (dut.FResSelM == 2'b10 & {dut.PreNVM, dut.PreNXM} == 0);
    if (m.TagM.On & store(m.TagM.Instr)) inv_y: assert (dut.FWriteDataM == m.TagM.Y);
    // the divider
    inv_state: assert (State <= DONE & State == m.state);
    inv_step:  assert (State != BUSY | dut.fdivsqrt.fdivsqrtfsm.step != 0 & m.step != 0 & 6'(dut.fdivsqrt.fdivsqrtfsm.step) + 6'(m.step) <= 6'(P.FPDUR) + 6'd1);
    inv_div:   assert (State == IDLE | IntDivE | (m.OnE & divide(m.InstrE)));
    inv_start: assert (State != IDLE | dut.FDivStartE == (m.OnE & divide(m.InstrE)));
    inv_op:    assert (~(State != IDLE & IntDivE) | m.Op == Funct3E);
    inv_fin:   assert (~m.Finished | State != BUSY);
    if (m.Finished & m.Picked & m.Given) inv_result: assert (m.Result == dut.FIntDivResultM);
  end

  // An integer divide in Memory: its result stays, whatever is in Execute
  logic IntM;
  always_ff @(posedge clk)
    if (reset)        IntM <= 1'b0;
    else if (~StallM) IntM <= IntDivE & ~FlushM;
  always_comb if (Reset1) thm_keep: assert (~IntM | m.Finished);

  // Reached from reset
  always_comb begin
    cov_div:   cover (Reset1 & m.TagM.On & divide(m.TagM.Instr) & m.Held & m.TagM.X == 64'h5a & R.FRegWriteM);
    cov_fma:   cover (Reset1 & m.TagW.On & fma(m.TagW.Instr) & R.FCvtIntW == 0 & dut.FRegWriteW & dut.FResultW == 64'h5a);
    cov_fwd:   cover (Reset1 & m.OnE & store(m.InstrE) & m.ForwardYE == 2'b01 & m.TagW.On & divide(m.TagW.Instr) & ~StallE);     // a store takes a quotient
    cov_wait:  cover (Reset1 & IntM & StallM & m.Given & m.Picked & m.Result == 64'd3 & m.OnE & m.FDivStartE & ~R.FDivBusyE);
    cov_last:  cover (Reset1 & m.state == BUSY & m.step == 5'(P.FPDUR) & StallM);
  end
endmodule
