///////////////////////////////////////////
// commit_equiv.sv
//
// Purpose: What FP instructions do outside the FPU: integer registers, fflags, frm, mstatus.FS and memory accesses
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// The RTL of the FPU, the IEU, the hazard unit, csru.sv and csrsr.sv, connected as in wallypipelinedcore.sv, ifu.sv and csr.sv.

`include "config.vh"
import cvw::*;
import fp_class::*;
`include "parameter-defs.vh"

module commit_equiv (
  input logic               clk,
  // arbitrary in every cycle
  input logic               reset,
  input logic [31:0]        InstrF,                        // the next instruction, expanded to 32 bits
  input logic               IllegalCompD,                  // the word comes from an illegal compressed instruction
  input logic [3:0]         ENVCFG_CBE,
  input logic               BPWrongE, TrapM, BPRedirectD, LSUStallM, IFUStallF, ExternalStall, WaitM, SquashSCW, SelHPTW,
  input logic [P.XLEN-1:0]  PCE, PCLinkE, CSRReadValW, MDUResultW, CSRWriteValM,
  input logic [P.LLEN-1:0]  ReadDataM,
  input logic [11:0]        CSRAdrM,
  input logic [1:0]         PrivilegeModeW, NextPrivilegeModeM,
  input logic               AnyMret, AnySret
);
  logic              StallF, StallD, StallE, StallM, StallW, FlushD, FlushE, FlushM, FlushW;
  logic [31:0]       InstrD;
  // FPU
  logic              FPUStallD, FDivBusyE, FWriteIntE, FCvtIntE, FRegWriteM, FpLoadStoreM, IllegalFPUInstrD, FCvtIntW;
  logic [P.FLEN-1:0] FWriteDataM, ReadDataW;
  logic [P.XLEN-1:0] FIntResM, FCvtIntResW, FIntDivResultW, ForwardedSrcAE, ForwardedSrcBE;
  logic [4:0]        SetFflagsM, RdE, RdM, RdW;
  logic [2:0]        Funct3E, Funct3M, FRM_REGW;
  logic              IntDivE, W64E;
  // IEU
  logic              IllegalBaseInstrD, IllegalIEUFPUInstrD, StructuralStallD, CSRReadM, CSRWriteM, PrivilegedM, CSRWriteFenceM, InstrValidM;
  logic [1:0]        MemRWM, STATUS_FS;
  // CSRs
  logic              InstrValidNotFlushedM, WriteFRMM, SetOrWriteFFLAGSM, WriteMSTATUSM, WriteSSTATUSM, CSRUWriteM, mretM, sretM;

  hazard hzu(.DivBusyE(1'b0), .RetM(mretM | sretM), .*);
  flopenl #(32) InstrDReg(clk, reset | FlushD, ~StallD, InstrF, 32'h00000013, InstrD);        // ifu.sv: a flush leaves a nop
  assign IllegalIEUFPUInstrD = (IllegalBaseInstrD | IllegalCompD) & IllegalFPUInstrD;         // ifu.sv
  ieu #(P) ieu(.clk, .reset, .InstrD, .STATUS_FS, .ENVCFG_CBE, .IllegalIEUFPUInstrD, .IllegalBaseInstrD, .PCE, .PCLinkE, .PCSrcE(),
    .FWriteIntE, .FCvtIntE, .IEUAdrE(), .IntDivE, .W64E, .Funct3E, .ForwardedSrcAE, .ForwardedSrcBE, .RdE, .MDUActiveE(), .CMOpM(), .IFUPrefetchE(),
    .LSUPrefetchM(), .SquashSCW, .MemRWE(), .MemRWM, .AtomicM(), .WriteDataM(), .Funct3M, .SrcAM(), .RdM, .FIntResM, .InvalidateICacheM(), .FlushDCacheM(),
    .InstrValidD(), .InstrValidE(), .InstrValidM, .BranchD(), .BranchE(), .JumpD(), .JumpE(), .FIntDivResultW, .CSRReadValW, .MDUResultW, .FCvtIntResW,
    .FCvtIntW, .RdW, .ReadDataW(ReadDataW[P.XLEN-1:0]), .StallD, .StallE, .StallM, .StallW, .FlushD, .FlushE, .FlushM, .FlushW, .StructuralStallD, .LoadStallD(),
    .StoreStallD(), .CSRReadM, .CSRWriteM, .PrivilegedM, .CSRWriteFenceM);
  fpu #(P) a(.*);
  flopen #(P.FLEN) ReadDataMWReg(clk, ~StallW, ReadDataM, ReadDataW);                        // lsu.sv

  // csr.sv, csrm.sv, csrs.sv, privdec.sv
  assign InstrValidNotFlushedM = InstrValidM & ~StallW & ~FlushW;
  assign CSRUWriteM    = CSRWriteM & InstrValidNotFlushedM;
  assign WriteMSTATUSM = CSRWriteM & InstrValidNotFlushedM & PrivilegeModeW == P.M_MODE & CSRAdrM == 12'h300;
  assign WriteSSTATUSM = CSRWriteM & InstrValidNotFlushedM & |PrivilegeModeW & CSRAdrM == 12'h100;
  assign mretM = PrivilegedM & AnyMret;
  assign sretM = PrivilegedM & AnySret;
  csru #(P) csru(.clk, .reset, .InstrValidNotFlushedM, .CSRUWriteM, .CSRAdrM, .CSRWriteValM, .STATUS_FS, .CSRUReadValM(), .SetFflagsM, .FRM_REGW,
    .WriteFRMM, .SetOrWriteFFLAGSM, .IllegalCSRUAccessM());
  csrsr #(P) csrsr(.clk, .reset, .StallW, .WriteMSTATUSM, .WriteMSTATUSHM(1'b0), .WriteSSTATUSM, .TrapM, .FRegWriteM, .NextPrivilegeModeM, .PrivilegeModeW,
    .mretM, .sretM, .WriteFRMM, .SetOrWriteFFLAGSM, .CSRWriteValM, .SelHPTW, .MSTATUS_REGW(), .SSTATUS_REGW(), .MSTATUSH_REGW(), .STATUS_MPP(), .STATUS_SPP(),
    .STATUS_TSR(), .STATUS_TW(), .STATUS_MIE(), .STATUS_SIE(), .STATUS_MXR(), .STATUS_SUM(), .STATUS_MPRV(), .STATUS_TVM(), .STATUS_FS, .BigEndianM());

  logic Started = 1'b0;
  always_ff @(posedge clk) Started <= 1'b1;
  always_comb if (~Started) start_in_reset: assume (reset);

  // ---- the legal FP instructions in the pipeline, with the rounding mode they saw in Decode ----
  logic [31:0] InstrE, InstrM, InstrW;
  logic [2:0]  FrmE, FrmM;
  logic        VE, VM, VW;
  logic [63:0] IntW;                                                             // FIntResM of the instruction that is in Writeback
  always_ff @(posedge clk) begin
    if (~StallE) {VE, InstrE, FrmE} <= {~FlushE & ~IllegalFPUInstrD, InstrD, FRM_REGW};
    if (~StallM) {VM, InstrM, FrmM} <= {~FlushM & VE, InstrE, FrmE};
    if (~StallW) {VW, InstrW, IntW} <= {~FlushW & VM, InstrM, FIntResM};
    if (reset) {VE, VM, VW} <= '0;
  end

  // ---- specification of the CSRs: they change when the instruction in Memory retires, that is, enters Writeback ----
  logic        Retire;
  logic [4:0]  Fflags;
  logic [2:0]  Frm;
  logic [1:0]  FS;
  assign Retire = InstrValidM & ~StallW & ~FlushW;
  always_ff @(posedge clk)
    if (reset) {Fflags, Frm, FS} <= '0;
    else if (Retire) begin
      if (VM) begin
        // an FP instruction accrues its flags; Sail's fflags_dirty_policy is Fflags_Dirty_Flag
        Fflags <= Fflags | SetFflagsM;
        if (writes_f(InstrM) | SetFflagsM != 0) FS <= 2'b11;
      end else if (CSRWriteM) begin
        if (FS != 0 & CSRAdrM inside {12'h001, 12'h003}) begin Fflags <= CSRWriteValM[4:0]; FS <= 2'b11; end
        if (FS != 0 & CSRAdrM == 12'h002) begin Frm <= CSRWriteValM[2:0]; FS <= 2'b11; end
        if (FS != 0 & CSRAdrM == 12'h003) Frm <= CSRWriteValM[7:5];
        if ((CSRAdrM == 12'h300 & PrivilegeModeW == 2'b11) | (CSRAdrM == 12'h100 & PrivilegeModeW != 0)) FS <= CSRWriteValM[14:13];
      end
    end

  // ---- theorems ----
  always_comb if (Started) begin
    thm_flags: assert (csru.FFLAGS_REGW == Fflags);
    thm_frm:   assert (FRM_REGW == Frm);
    thm_fs:    assert (STATUS_FS == FS);
    // the FP instruction in Memory decoded with the frm and an FS that are still those of its place in the program
    if (VM) begin
      thm_rm:    assert (FrmM == Frm);
      thm_on:    assert (FS != 0);
      thm_valid: assert (InstrValidM & ~CSRWriteM & ~PrivilegedM);
      thm_mem:   assert (MemRWM == {load(InstrM), store(InstrM)} & Funct3M == InstrM[14:12]);
    end
    // integer registers: comparisons, fclass and fmv.x write FIntResM, conversions FCvtIntResW, the others nothing
    if (VW) begin
      thm_xwe:   assert (ieu.RegWriteW == writes_x(InstrW) & RdW == InstrW[11:7]);
      if (writes_x(InstrW)) thm_xval: assert (ieu.dp.ResultW == (to_int(InstrW) ? FCvtIntResW : IntW));
    end
    // a value is forwarded from Memory only where it is ready there
    thm_fwd: assert (~(VM & to_int(InstrM)) | (ieu.c.ForwardAE != 2'b10 & ieu.c.ForwardBE != 2'b10));
    if (VM & writes_x(InstrM) & ~to_int(InstrM)) thm_fwdm: assert (ieu.dp.IFResultM == FIntResM);
  end

  // ---- invariants ----
  always_comb if (Started) begin
    inv_nop:  assert (ieu.c.InstrValidD | InstrD == 32'h00000013);
    inv_csr:  assert (~(ieu.c.CSRWriteE & ieu.c.PrivilegedE) & ~(CSRWriteM & PrivilegedM));
    inv_opE:  assert (~VE | (isfp(InstrE) & ieu.c.InstrValidE));
    inv_opM:  assert (~VM | isfp(InstrM));
    inv_opW:  assert (~VW | isfp(InstrW));
    inv_ctlE: assert (~VE | (~ieu.c.CSRWriteE & ~ieu.c.PrivilegedE & ~ieu.c.IEURegWriteE & (ieu.c.ResultSrcE == 0 | load(InstrE)) & ieu.c.MemRWE == {load(InstrE), store(InstrE)} &
                             Funct3E == InstrE[14:12] & RdE == InstrE[11:7]));
    inv_ctlM: assert (~VM | (ieu.c.RegWriteM == writes_x(InstrM) & (ieu.c.ResultSrcM == 0 | load(InstrM)) & RdM == InstrM[11:7]));
    inv_ctlW: assert (~VW | ieu.c.ResultSrcW == 0 | load(InstrW));
    inv_wE:   assert (FWriteIntE == (VE & writes_x(InstrE)) & FCvtIntE == (VE & to_int(InstrE)) & a.FRegWriteE == (VE & writes_f(InstrE)));
    inv_wM:   assert (ieu.c.FWriteIntM == (VM & writes_x(InstrM)) & a.fctrl.FCvtIntM == (VM & to_int(InstrM)) & FRegWriteM == (VM & writes_f(InstrM)));
    inv_wW:   assert (FCvtIntW == (VW & to_int(InstrW)));
    inv_rmE:  assert (~VE | (FrmE == Frm & FS != 0));
    inv_int:  assert (~VW | ieu.dp.IFResultW == IntW | to_int(InstrW) | ~writes_x(InstrW));
    inv_flg:  assert (VM | SetFflagsM == 0);
    inv_zero: assert (VM | (a.FResSelM == 0 & a.PreNVM == 0 & a.PreNXM == 0));
    inv_sel:  assert (VE | (a.FResSelE == 0 & a.PreNVE == 0 & a.PreNXE == 0 & a.OpCtrlE == 0));
    inv_fwd:  assert (~(VM & to_int(InstrM)) | InstrM[11:7] == 0 | (ieu.c.Rs1E != InstrM[11:7] & ieu.c.Rs2E != InstrM[11:7]) );
  end

  // ---- covers ----
  always_comb begin
    cov_flag:  cover (Started & VM & Retire & Fflags == 5'b00001 & SetFflagsM == 5'b10000);
    cov_dirty: cover (Started & VM & Retire & FS == 2'b01 & SetFflagsM != 0 & ~writes_f(InstrM));
    cov_rm:    cover (Started & VM & FrmM == 3'b011 & InstrM[14:12] == 3'b111 & fma(InstrM));
    cov_int:   cover (Started & VW & to_int(InstrW) & RdW != 0 & ieu.RegWriteW & ieu.c.ForwardAE == 2'b01);
    cov_trap:  cover (Started & VM & SetFflagsM != 0 & TrapM & ~StallW);
  end
endmodule
