///////////////////////////////////////////
// core_rules.sv
//
// Purpose: The rules that lsu_walk.sv and ifu_walk.sv expect of the core.  They assume them (req_*); core_ctl.sv proves the same text for the RTL (thm_*)
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////


// The instruction in M, the CSRs, and the branch in E
module core_rules #(parameter ASSUME = 1, PMP = 8) (
  input logic           clk, reset, StallD, StallE, StallM, FlushM, TrapM,
  input logic           MemOpM, FlushDCacheM, sfencevmaM, sfencevmaAllM, CSRWriteFenceM, RetM, WaitM,
  input logic           OtherExceptionM, WfiLimitM,        // an exception that the LSU does not report; that of the time limit of wfi
  input logic           BPWrongE,
  input logic [63:0]    SATP_REGW,
  input logic [1:0]     PrivilegeModeW, STATUS_MPP,
  input logic           STATUS_MXR, STATUS_SUM, STATUS_MPRV, ENVCFG_PBMTE, ENVCFG_ADUE,
  input logic [PMP-1:0] Pmp                                // the PMP registers
);
  logic                 ResetQ = 1'b0;
  logic                 StallDQ, StallEQ, StallMQ, BubbleM, Kept, OtherQ, WrongQ;
  logic [4:0]           MStage, LastMStage;
  logic [72+PMP:0]      Csrs, LastCsrs;
  assign MStage = {RetM, CSRWriteFenceM, FlushDCacheM, sfencevmaM, sfencevmaAllM};
  assign Csrs   = {SATP_REGW, PrivilegeModeW, STATUS_MPP, STATUS_MXR, STATUS_SUM, STATUS_MPRV, ENVCFG_PBMTE, ENVCFG_ADUE, Pmp};
  always_ff @(posedge clk) begin
    ResetQ     <= reset;
    {StallDQ, StallEQ, StallMQ} <= {3{~reset}} & {StallD, StallE, StallM};
    BubbleM    <= ~reset & FlushM & ~StallM;
    Kept       <= ~reset & ~((TrapM | RetM | CSRWriteFenceM) & ~StallM);
    OtherQ     <= ~reset & StallM & OtherExceptionM;
    {WrongQ, LastMStage, LastCsrs} <= {BPWrongE, MStage, Csrs};
  end

  logic ok_reset, ok_held, ok_bubble, ok_kind, ok_fence, ok_fetch, ok_csrs, ok_mode, ok_mprv, ok_exception, ok_wrong, ok_bubblee;
  assign ok_reset     = ~ResetQ | {MStage, MemOpM, WaitM, OtherExceptionM, WfiLimitM, BPWrongE, STATUS_MPRV} == 0 & PrivilegeModeW == 3 & SATP_REGW == 0;
  assign ok_held      = ~StallMQ | MStage == LastMStage;                     // an instruction stays while M stalls
  assign ok_bubble    = ~BubbleM | {MStage, MemOpM, WaitM, OtherExceptionM} == 0;
  assign ok_kind      = $onehot0({MemOpM, FlushDCacheM, sfencevmaM, RetM, WaitM | WfiLimitM}) & (OtherExceptionM | ~WfiLimitM);
  // FENCE.I raises CSRWriteFenceM.  SINVAL.VMA and SFENCE.W.INVAL do not, but they raise sfencevmaM, so nothing is said of these two signals
  assign ok_fence     = (CSRWriteFenceM ? ~MemOpM & ~RetM & ~WaitM : ~FlushDCacheM) & (sfencevmaM | ~sfencevmaAllM);
  assign ok_fetch     = ~sfencevmaM | StallMQ | ~StallDQ;                    // only a load, CSR read, multiply or FPU operation in E stalls D: a new fetch comes with the fence
  assign ok_csrs      = ~Kept | Csrs == LastCsrs;                            // only a trap, return, CSR write or fence that leaves M changes them
  assign ok_mode      = SATP_REGW[63:60] inside {0, 8, 9, 10} & PrivilegeModeW != 2 & STATUS_MPP != 2;
  assign ok_mprv      = ~STATUS_MPRV | PrivilegeModeW == 3;                  // a return to a lower mode clears MPRV
  assign ok_exception = ~StallMQ | (OtherQ ? OtherExceptionM : ~OtherExceptionM | WfiLimitM);   // it is there from the first cycle in M, and stays
  assign ok_wrong     = ~StallEQ | BPWrongE == WrongQ;
  assign ok_bubblee   = ~StallDQ | StallEQ | ~BPWrongE;                      // FlushE emptied E

  if (ASSUME) begin : rules
    always_comb if (~reset) begin
      req_corereset: assume (ok_reset);     req_held:  assume (ok_held);   req_bubble:  assume (ok_bubble);
      req_kind:      assume (ok_kind);      req_fence: assume (ok_fence);  req_csrs:    assume (ok_csrs);
      req_mode:      assume (ok_mode);      req_mprv:  assume (ok_mprv);   req_exception: assume (ok_exception);
      req_wrong:     assume (ok_wrong);     req_bubblee: assume (ok_bubblee);  req_fetch: assume (ok_fetch);
    end
  end else begin : rules
    always_comb if (~reset) begin
      thm_corereset: assert (ok_reset);     thm_held:  assert (ok_held);   thm_bubble:  assert (ok_bubble);
      thm_kind:      assert (ok_kind);      thm_fence: assert (ok_fence);  thm_csrs:    assert (ok_csrs);
      thm_mode:      assert (ok_mode);      thm_mprv:  assert (ok_mprv);   thm_exception: assert (ok_exception);
      thm_wrong:     assert (ok_wrong);     thm_bubblee: assert (ok_bubblee);  thm_fetch: assert (ok_fetch);
    end
  end
endmodule

// The operation in E, for lsu_walk.sv
module core_op #(parameter ASSUME = 1) (
  input logic           clk, reset,
  input logic [1:0]     MemRWE, AtomicE, MemRWM,
  input logic [2:0]     Funct3E,
  input logic [3:0]     CMOpE,
  input logic           FlushDCacheE, FpLoadStoreE
);
  logic                 ResetQ = 1'b0;
  logic ok_empty, ok_one, ok_atomic, ok_size, ok_funct3, ok_storestall;
  always_ff @(posedge clk) ResetQ <= reset;
  assign ok_empty      = ~ResetQ | {MemRWE, CMOpE, FlushDCacheE} == 0;       // reset also clears D and E
  assign ok_one        = $onehot0({|MemRWE, CMOpE, FlushDCacheE});
  assign ok_atomic     = AtomicE == 2'b00 ? MemRWE != 2'b11 : AtomicE == 2'b10 ? MemRWE == 2'b11 : AtomicE == 2'b01 & MemRWE inside {2'b01, 2'b10};
  assign ok_size       = AtomicE == 0 & CMOpE == 0 | ~FpLoadStoreE & (CMOpE != 0 | Funct3E inside {2, 3});
  assign ok_funct3     = ~(FpLoadStoreE & (|MemRWE)) | Funct3E inside {1, 2, 3};
  assign ok_storestall = ~(MemRWE[1] & MemRWM[0]);                           // StoreStallD
  if (ASSUME) begin : rules
    always_comb if (~reset) begin
      req_empty:  assume (ok_empty);  req_one:    assume (ok_one);     req_atomic:     assume (ok_atomic);
      req_size:   assume (ok_size);   req_funct3: assume (ok_funct3);  req_storestall: assume (ok_storestall);
    end
  end else begin : rules
    always_comb if (~reset) begin
      thm_empty:  assert (ok_empty);  thm_one:    assert (ok_one);     thm_atomic:     assert (ok_atomic);
      thm_size:   assert (ok_size);   thm_funct3: assert (ok_funct3);  thm_storestall: assert (ok_storestall);
    end
  end
endmodule
