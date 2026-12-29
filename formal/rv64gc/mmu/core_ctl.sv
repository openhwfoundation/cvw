///////////////////////////////////////////
// core_ctl.sv
//
// Purpose: Prove that the core keeps the rules that lsu_walk.sv and ifu_walk.sv expect (core_rules.sv), and find what each fence raises
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////


// Real: controller.sv and the rest of ieu.sv, privileged.sv with all CSRs, hazard.sv, fctrl.sv, fhazard.sv, fdivsqrtfsm.sv, decompress.sv.
// Copied from ifu.sv, bpred.sv, trap.sv: the lines marked "copy", which build_core.sh compares with the RTL.
// The LSU, the IFU, the FPU's data, interrupts, ExternalStall and the fetched instructions are arbitrary, so nothing here rests on the MMU.

`include "config.vh"
import cvw::*;
`include "parameter-defs.vh"

module core_ctl (
  input logic              clk, reset,
  input logic [31:0]       PostSpillInstrRawF,
  input logic              CompressedF,
  input logic [P.XLEN-1:0] PCF,
  input logic              IFUStallF, LSUStallM, ExternalStall, BPRedirectD, CommittedM, CommittedF, SelHPTW,
  input logic              InstrPageFaultF, InstrAccessFaultF, HPTWInstrAccessFaultF, HPTWInstrPageFaultF, InstrMisalignedFaultE,
  input logic              LoadPageFaultM, StoreAmoPageFaultM, LoadAccessFaultM, StoreAmoAccessFaultM, LoadMisalignedFaultM, StoreAmoMisalignedFaultM,
  input logic              MTimerInt, MExtInt, SExtInt, MSwInt,
  input logic [63:0]       MTIME_CLINT,
  input logic [P.XLEN-1:0] IEUAdrxTvalM, PCSpillM,
  input logic [31:0]       InstrOrigM,
  input logic [4:0]        SetFflagsM,
  input logic              SquashSCM, XInfE, YInfE, XZeroE, YZeroE, XNaNE, YNaNE, XsE, WZeroE, SqrtE, ISpecialCaseE,
  input logic [P.DURLEN-1:0] CyclesE,
  // results of the M and W stages of other units; each comes from a register that stays while its stage stalls
  input logic [P.XLEN-1:0] FIntResE, FIntDivResultM, MDUResultM, FCvtIntResM, ReadDataM,
  input logic [11:0]       Events                              // for the performance counters
);
  logic                    Started = 1'b0, ResetQ = 1'b0;
  always_ff @(posedge clk) {Started, ResetQ} <= {1'b1, reset};
  always_comb first_reset: assume (reset | Started);

  logic                    StallF, StallD, StallE, StallM, StallW, FlushD, FlushE, FlushM, FlushW;
  logic                    BPWrongE, CSRWriteFenceM, RetM, TrapM, StructuralStallD, FPUStallD, DivBusyE, FDivBusyE, WaitM;
  logic [31:0]             InstrRawD, InstrD, NextInstrD, InstrE, NextInstrE, InstrM;
  logic [P.XLEN-1:0]       PCD, PCE, PCM, PCLinkE, PCCorrectE, IEUAdrE;
  logic                    CompressedD, CompressedE, IllegalCompInstrD, IllegalIEUInstrD, IllegalBaseInstrD, IllegalFPUInstrD, IllegalIEUFPUInstrD;
  logic                    InstrMisalignedFaultM, PCSrcE, InstrValidD, InstrValidE, InstrValidM, BranchD, BranchE, JumpD, JumpE;
  logic [31:0]             nop;
  assign nop = 32'h00000013;

  ///////////////////////////////////////////
  // The pipeline registers of ifu.sv
  ///////////////////////////////////////////
  flopenl #(32) AlignedInstrRawDFlop(clk, reset | FlushD, ~StallD, PostSpillInstrRawF, nop, InstrRawD);      // copy ifu/ifu.sv
  flopenrc #(P.XLEN) PCDReg(clk, reset, FlushD, ~StallD, PCF, PCD);                                          // copy ifu/ifu.sv
  decompress #(P) decomp(.InstrRawD, .InstrD, .IllegalCompInstrD);                                           // copy ifu/ifu.sv
  assign IllegalIEUInstrD = IllegalBaseInstrD | IllegalCompInstrD;                                           // copy ifu/ifu.sv
  assign IllegalIEUFPUInstrD = IllegalIEUInstrD & (IllegalFPUInstrD | !P.F_SUPPORTED);                       // copy ifu/ifu.sv
  mux2    #(32)     FlushInstrEMux(InstrD, nop, FlushE, NextInstrD);                                         // copy ifu/ifu.sv
  flopenr #(32)     InstrEReg(clk, reset, ~StallE, NextInstrD, InstrE);                                      // copy ifu/ifu.sv
  flopenr #(P.XLEN) PCEReg(clk, reset, ~StallE, PCD, PCE);                                                   // copy ifu/ifu.sv
  mux2    #(32)     FlushInstrMMux(InstrE, nop, FlushM, NextInstrE);                                         // copy ifu/ifu.sv
  flopenr #(32)     InstrMReg(clk, reset, ~StallM, NextInstrE, InstrM);                                      // copy ifu/ifu.sv
  flopenr #(P.XLEN) PCMReg(clk, reset, ~StallM, PCE, PCM);                                                   // copy ifu/ifu.sv
  flopenrc #(1) InstrMisalignedReg(clk, reset, FlushM, ~StallM, InstrMisalignedFaultE, InstrMisalignedFaultM); // copy ifu/ifu.sv
  flopenrc #(1) CompressedDReg(clk, reset, FlushD, ~StallD, CompressedF, CompressedD);                       // copy ifu/ifu.sv
  flopenrc #(1) CompressedEReg(clk, reset, FlushE, ~StallE, CompressedD, CompressedE);                       // copy ifu/ifu.sv
  assign PCLinkE = PCE + (CompressedE ? 'd2 : 'd4);                                                          // copy ifu/ifu.sv
  mux2 #(P.XLEN) pccorrectemux(PCLinkE, IEUAdrE, PCSrcE, PCCorrectE);                                        // copy ifu/bpred/bpred.sv
  assign BPWrongE = (PCCorrectE != PCD) & InstrValidE & InstrValidD;                                         // copy ifu/bpred/bpred.sv

  ///////////////////////////////////////////
  // The core
  ///////////////////////////////////////////
  logic [1:0]              STATUS_FS, STATUS_MPP, PrivilegeModeW, MemRWE, MemRWM, AtomicM;
  logic [3:0]              ENVCFG_CBE, CMOpM;
  logic [2:0]              FRM_REGW, Funct3E, Funct3M;
  logic                    FWriteIntE, FCvtIntE, FCvtIntW, IntDivE, W64E, MDUActiveE, IFUPrefetchE, LSUPrefetchM, InvalidateICacheM, FlushDCacheM;
  logic [P.XLEN-1:0]       ForwardedSrcAE, ForwardedSrcBE, WriteDataM, SrcAM, FIntResM, FIntDivResultW, CSRReadValW, MDUResultW, FCvtIntResW, ReadDataW;
  logic [P.XLEN-1:0]       SATP_REGW, EPCM, TrapVectorM;
  logic [4:0]              RdE, RdM, RdW;
  logic                    SquashSCW, LoadStallD, StoreStallD, CSRReadM, CSRWriteM, PrivilegedM, sfencevmaM, sfencevmaAllM, BigEndianM;
  logic                    STATUS_MXR, STATUS_SUM, STATUS_MPRV, ENVCFG_PBMTE, ENVCFG_ADUE;
  logic [7:0]              PMPCFG_ARRAY_REGW[P.PMP_ENTRIES-1:0];
  logic [P.PA_BITS-3:0]    PMPADDR_ARRAY_REGW[P.PMP_ENTRIES-1:0];
  flopen #(P.XLEN)   fintreg(clk, ~StallM, FIntResE, FIntResM);
  flopen #(1)        squashreg(clk, ~StallW, SquashSCM, SquashSCW);
  flopen #(4*P.XLEN) resultreg(clk, ~StallW, {FIntDivResultM, MDUResultM, FCvtIntResM, ReadDataM}, {FIntDivResultW, MDUResultW, FCvtIntResW, ReadDataW});
  assign DivBusyE = 1'b0;                                      // mdu/mdu.sv with IDIV_ON_FPU
  ieu #(P) ieu(.*);
  hazard hazard(.*);

  logic                    FRegWriteE, FRegWriteM, FRegWriteW, FpLoadStoreM, FDivStartE, IDivStartE, XEnD, YEnD, ZEnD;
  logic [4:0]              Adr1D, Adr2D, Adr3D, Adr1E, Adr2E, Adr3E;
  logic [1:0]              FResSelE, FResSelM;
  fctrl #(P) fctrl(.Funct7D(InstrD[31:25]), .OpD(InstrD[6:0]), .Rs2D(InstrD[24:20]), .Funct3D(InstrD[14:12]), .IntDivE, .InstrD, .StallE, .StallM, .StallW, .FlushE, .FlushM, .FlushW,
    .FRM_REGW, .STATUS_FS, .FDivBusyE, .reset, .clk, .FRegWriteE, .FRegWriteM, .FRegWriteW, .ZfaE(), .ZfaM(), .ZfaFRoundNXE(), .FrmE(), .FrmM(), .FmtE(), .FmtM(),
    .FDivStartE, .IDivStartE, .FWriteIntE, .FCvtIntE, .FWriteIntM(), .OpCtrlE(), .OpCtrlM(), .FpLoadStoreM, .IllegalFPUInstrD, .XEnD, .YEnD, .ZEnD, .XEnE(), .YEnE(), .ZEnE(),
    .FResSelE, .FResSelM, .FResSelW(), .FPUActiveE(), .PostProcSelE(), .PostProcSelM(), .FCvtIntW, .Adr1D, .Adr2D, .Adr3D, .Adr1E, .Adr2E, .Adr3E);
  fhazard fhazard(.*, .ForwardXE(), .ForwardYE(), .ForwardZE());
  fdivsqrtfsm #(P) fdivsqrtfsm(.clk, .reset, .XInfE, .YInfE, .XZeroE, .YZeroE, .XNaNE, .YNaNE, .FDivStartE, .XsE, .SqrtE, .WZeroE, .FlushE, .StallM,
    .FDivBusyE, .IFDivStartE(), .FDivDoneE(), .SpecialCaseM(), .CyclesE, .IDivStartE, .ISpecialCaseE, .IntDivE);
  privileged #(P) priv(.*, .ICacheStallF(Events[0]), .DCacheStallM(Events[1]), .BPDirWrongM(Events[2]), .BTAWrongM(Events[3]), .RASPredPCWrongM(Events[4]), .IClassWrongM(Events[5]),
    .BPWrongM(Events[6]), .IClassM(Events[10:7]), .DCacheMiss(Events[11]), .DCacheAccess(Events[1]), .ICacheMiss(Events[2]), .ICacheAccess(Events[3]));

  ///////////////////////////////////////////
  // Theorem: the rules of core_rules.sv
  ///////////////////////////////////////////
  logic                    MemOpM, OtherExceptionM, LSUFaultM, WfiLimitM, AnyInterruptM;
  logic [16*(8+P.PA_BITS-2)-1:0] Pmp;
  logic [15:0]             Locked;
  for (genvar i = 0; i < 16; i++) begin : pmp
    assign Pmp[(8+P.PA_BITS-2)*i +: 8+P.PA_BITS-2] = {PMPCFG_ARRAY_REGW[i], PMPADDR_ARRAY_REGW[i]};
    assign Locked[i] = PMPCFG_ARRAY_REGW[i][7];
  end
  assign MemOpM    = (|MemRWM) | (|CMOpM);
  assign WfiLimitM = priv.pmd.TWTimeoutM;
  assign LSUFaultM = LoadMisalignedFaultM | StoreAmoMisalignedFaultM | LoadPageFaultM | StoreAmoPageFaultM | LoadAccessFaultM | StoreAmoAccessFaultM;
  assign OtherExceptionM = InstrMisalignedFaultM | priv.InstrAccessFaultM | priv.HPTWInstrAccessFaultM | priv.InstrPageFaultM | priv.HPTWInstrPageFaultM |
    priv.IllegalInstrFaultM | priv.BreakpointFaultM | priv.EcallFaultM;
  assign AnyInterruptM = (|priv.trap.EnabledIntsM) & ~priv.WaitedM & InstrValidM;
  core_rules #(0, 16*(8+P.PA_BITS-2)) core(.*);
  core_op #(0) op(.*, .AtomicE(ieu.c.AtomicE), .CMOpE(ieu.c.CMOpE), .FlushDCacheE(ieu.c.FlushDCacheE), .FpLoadStoreE(FResSelE[1]));

  // what the two proofs take from trap.sv and controller.sv
  logic                    FenceOnly;                          // SINVAL.VMA or SFENCE.W.INVAL
  assign FenceOnly = InstrM[31:25] == 7'b0001011 | InstrM[31:20] == 12'h180;
  always_comb if (~reset) begin
    thm_trap:       assert (TrapM == ((OtherExceptionM | LSUFaultM) & ~CommittedF | AnyInterruptM & ~CommittedM & ~CommittedF));
    thm_fencei:     assert (InvalidateICacheM == FlushDCacheM);
    thm_unlocked:   assert (~ResetQ | Locked == 0);
    thm_divbusy:    assert (~FDivBusyE | ~(BranchE | JumpE));
    // what walk_equiv.sv and the walk proofs take from the CSRs
    thm_csrbits:    assert (priv.csr.MSTATUS_REGW[35:32] == 4'b1010 & priv.csr.MSTATUS_REGW[19:17] == {STATUS_MXR, STATUS_SUM, STATUS_MPRV} & priv.csr.MSTATUS_REGW[12:11] == STATUS_MPP &
                            ~priv.csr.MENVCFG_REGW[3] & priv.csr.MENVCFG_REGW[62:61] == {ENVCFG_PBMTE, ENVCFG_ADUE} & ~priv.csr.SENVCFG_REGW[8]);
    // CSRWriteFenceM comes with SFENCE.VMA, SFENCE.INVAL.IR and FENCE.I, and not with SINVAL.VMA and SFENCE.W.INVAL
    if (sfencevmaM) thm_which: assert (CSRWriteFenceM == ~FenceOnly & sfencevmaAllM == (InstrM[24:20] == 0));
  end

  ///////////////////////////////////////////
  // Covers
  ///////////////////////////////////////////
  always_comb if (~reset) begin
    cov_sinval:    cover (sfencevmaM & ~CSRWriteFenceM & ~sfencevmaAllM & ~StallM);            // SINVAL.VMA with rs2
    cov_sinvalall: cover (sfencevmaM & ~CSRWriteFenceM & sfencevmaAllM & InstrM[25]);          // SINVAL.VMA with rs2 = x0
    cov_winval:    cover (sfencevmaM & ~CSRWriteFenceM & sfencevmaAllM & InstrM[31:20] == 12'h180);
    cov_invalir:   cover (sfencevmaM & CSRWriteFenceM & ~sfencevmaAllM & InstrM[31:20] == 12'h181);
    cov_sfence:    cover (sfencevmaM & CSRWriteFenceM & InstrM[31:25] == 7'b0001001);
    cov_fencei:    cover (FlushDCacheM & CSRWriteFenceM & ~StallM);
    cov_lookslike: cover (OtherExceptionM & MemOpM & StallM);                                  // a fetch that faulted looks like a memory operation
    cov_wrong:     cover (BPWrongE & StallE);
    cov_ret:       cover (RetM & ~StallM);
    cov_satp:      cover (SATP_REGW[63:60] == 8 & MemOpM);
    cov_div:       cover (FDivBusyE & ~StallM);
    cov_waits:     cover (OtherExceptionM & TrapM & core.StallMQ);
  end

  ///////////////////////////////////////////
  // Helper invariants
  ///////////////////////////////////////////
  always_comb if (~reset) begin
    if (FDivStartE & fdivsqrtfsm.state == 0) inv_divstart: assert (~BranchE & ~JumpE);
    if (IntDivE) inv_intdiv: assert (~BranchE & ~JumpE);
    // the control signals are those of the instruction beside them
    if (ieu.c.PrivilegedE) inv_privonly: assert (~(FRegWriteE | FCvtIntE | ieu.c.MDUE | ieu.c.SCE));
    inv_onee:  assert ($onehot0({|MemRWE, |ieu.c.CMOpE, ieu.c.FlushDCacheE, ieu.c.PrivilegedE, ieu.c.CSRReadE}) & (~ieu.c.CSRWriteE | ieu.c.CSRReadE));
    inv_onem:  assert ($onehot0({|MemRWM, |CMOpM, FlushDCacheM, PrivilegedM, CSRReadM}) & (~CSRWriteM | CSRReadM));
    inv_fence: assert ({ieu.c.InvalidateICacheE, InvalidateICacheM} == {ieu.c.FlushDCacheE, FlushDCacheM} & (ieu.c.FenceE | ~ieu.c.FlushDCacheE) & (ieu.c.FenceM | ~FlushDCacheM));
    inv_prive: assert (~ieu.c.PrivilegedE | InstrE[14:7] == 0 & ieu.c.FenceE == (InstrE[31:25] == 7'b0001001 | InstrE[31:20] == 12'h181));
    inv_privm: assert (~PrivilegedM | InstrM[14:7] == 0 & ieu.c.FenceM == (InstrM[31:25] == 7'b0001001 | InstrM[31:20] == 12'h181));
    inv_memfence: assert (~(ieu.c.FenceE & ((|MemRWE) | (|ieu.c.CMOpE) | ieu.c.CSRReadE)) & ~(ieu.c.FenceM & (MemOpM | CSRReadM)));
  end
endmodule
