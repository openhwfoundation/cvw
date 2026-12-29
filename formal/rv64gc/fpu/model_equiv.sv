///////////////////////////////////////////
// model_equiv.sv
//
// Purpose: Every run of src/fpu/fpu.sv in the pipeline is a run of fpu_model.sv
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
`include "parameter-defs.vh"

module model_equiv (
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
  fpu_model #(P) model(.*, .FPUStallD(M.FPUStallD), .FDivBusyE(M.FDivBusyE), .FWriteIntE(M.FWriteIntE), .FCvtIntE(M.FCvtIntE), .FRegWriteM(M.FRegWriteM),
    .FpLoadStoreM(M.FpLoadStoreM), .FWriteDataM(M.FWriteDataM), .FIntResM(M.FIntResM), .IllegalFPUInstrD(M.IllegalFPUInstrD), .SetFflagsM(M.SetFflagsM),
    .FCvtIntResW(M.FCvtIntResW), .FCvtIntW(M.FCvtIntW), .FIntDivResultW(M.FIntDivResultW));

  // The run starts in reset
  logic Started = 1'b0;
  always_ff @(posedge clk) Started <= 1'b1;
  always_comb if (~Started) start_in_reset: assume (reset);

  // The model's choices
  logic [1:0] State;
  assign State = dut.fdivsqrt.fdivsqrtfsm.state;
  always_comb begin
    choose_ctl:    assume (model.AnyCtl == {dut.FDivStartE, R.FCvtIntW, R.FRegWriteM, R.FpLoadStoreM, R.FWriteIntE, R.FCvtIntE, R.FPUStallD, R.IllegalFPUInstrD});
    choose_flags:  assume (model.AnyFlags == R.SetFflagsM);
    choose_data:   assume (model.AnyData == {R.FWriteDataM, R.FIntResM, R.FCvtIntResW});
    choose_end:    assume (model.AnyEnd == (State == BUSY ? dut.fdivsqrt.fdivsqrtfsm.step == 1 | dut.fdivsqrt.WZeroE : dut.fdivsqrt.fdivsqrtfsm.SpecialCaseE));
    choose_result: assume (model.AnyResult == dut.FIntDivResultM);
  end

  // The theorem: all outputs are equal in every cycle
  always_comb if (Started) begin
    thm_ctl:    assert ({R.FPUStallD, R.FDivBusyE, R.FWriteIntE, R.FCvtIntE, R.FRegWriteM, R.FpLoadStoreM, R.IllegalFPUInstrD, R.FCvtIntW, R.SetFflagsM} ==
                        {M.FPUStallD, M.FDivBusyE, M.FWriteIntE, M.FCvtIntE, M.FRegWriteM, M.FpLoadStoreM, M.IllegalFPUInstrD, M.FCvtIntW, M.SetFflagsM});
    thm_data:   assert ({R.FWriteDataM, R.FIntResM, R.FCvtIntResW} == {M.FWriteDataM, M.FIntResM, M.FCvtIntResW});
  end
  always_comb if (Started & ~reset) thm_div: assert (R.FIntDivResultW == M.FIntDivResultW);

  // Invariants
  logic Reset1 = 1'b0;                         // reset has been sampled
  always_ff @(posedge clk) Reset1 <= 1'b1;
  always_comb if (Reset1) begin
    inv_offE: assert (model.OnE | {dut.FRegWriteE, dut.FWriteIntE, dut.FCvtIntE, dut.FPUActiveE, dut.FResSelE, dut.PostProcSelE, dut.OpCtrlE, dut.ZfaE, dut.ZfaFRoundNXE} == 0);
    inv_offM: assert (model.OnM | {dut.FRegWriteM, dut.FWriteIntM, dut.fctrl.FCvtIntM, dut.FResSelM, dut.PostProcSelM, dut.PreNVM, dut.PreNXM} == 0);
    inv_offW: assert (model.OnW | {dut.FRegWriteW, dut.FCvtIntW, dut.FResSelW} == 0);
    inv_int:  assert (~(IntDivE & model.OnE));
    inv_state: assert (State <= DONE & model.state <= DONE);
    inv_same: assert (State == model.state);
    inv_div:  assert (State == IDLE | IntDivE | model.OnE);
    inv_start: assert (~(dut.FDivStartE & State == IDLE) | model.OnE);
    inv_step: assert (model.state != BUSY | dut.fdivsqrt.fdivsqrtfsm.step != 0 & model.step != 0 & 6'(dut.fdivsqrt.fdivsqrtfsm.step) + 6'(model.step) <= 6'(P.FPDUR) + 6'd1);
    inv_fin:  assert (~model.Finished | State != BUSY);
    inv_op:   assert (~(model.state != IDLE & IntDivE) | model.Op == Funct3E);
    if (model.Finished & model.Picked & model.Given) inv_result: assert (model.Result == dut.FIntDivResultM);
  end

  // An integer divide in Memory: its result stays, whatever is in Execute
  logic IntM;
  always_ff @(posedge clk)
    if (reset)        IntM <= 1'b0;
    else if (~StallM) IntM <= IntDivE & ~FlushM;
  always_comb if (Reset1) thm_keep: assert (~IntM | model.Finished);

  // Reached from reset
  always_comb begin
    cov_last:   cover (Reset1 & model.state == BUSY & model.step == 5'(P.FPDUR) & StallM);
    cov_behind: cover (Reset1 & model.Given & model.Picked & model.Result == 64'd3 & model.OnE & R.FDivBusyE);     // fdiv or fsqrt behind a divide
    // the result waits in Memory, and a division of floating-point numbers in Execute cannot start yet
    cov_wait:   cover (Reset1 & IntM & StallM & model.Given & model.Picked & model.Result == 64'd3 & model.OnE & dut.FDivStartE & ~R.FDivBusyE);
    cov_off:    cover (Reset1 & ~model.OnE & RdE == 5'd1 & InstrD[19:15] == 5'd1 & model.OnM & R.FRegWriteM);
    cov_flags:  cover (Reset1 & R.SetFflagsM == 5'b00101);
    cov_drop:   cover (Reset1 & model.state == BUSY & FlushE & ~StallM);
  end
endmodule
