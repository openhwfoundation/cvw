///////////////////////////////////////////
// decode_equiv.sv
//
// Purpose: Prove that rv64gc_spec and rv64gc_priv classify every instruction word as the official Sail decoder does
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// Combinational: every instruction word, every PC and every privileged state.  decode.py makes the Sail side and clauses.svh.
// This includes the floating-point words, for every FS and every frm.  fdecode_equiv.sv compares those with the RTL too.

`include "config.vh"
import cvw::*;
import rv64gc_pkg::*;
`include "parameter-defs.vh"

module decode_equiv (
  input logic [31:0] Raw,
  input logic [63:0] PC, Rs1Val, Rs2Val,
  input logic [2:0]  Frm,                    // Sail's decoder does not read frm
  input csrs_t       S
);
  `include "sail_state.svh"
  sail_toplevel sail_globals(.arg0(Raw), .*);
  `include "clauses.svh"

  // Sail: which clauses match, and the one the decoder takes, which is the first
  logic [NCLAUSE-1:0] Match, Mine, First;
  assign Match = AllMatch[NCLAUSE-1:0];
  assign Mine  = Match & (Raw[1:0] == 2'b11 ? WORD : ~WORD);
  assign First = Mine & -Mine;

  logic [31:0]  Instr;
  logic         Compressed, FetchFault, Illegal, Fence, FenceI, Sys, Csr, Cmo, Fp, Taken, RdWrite, UsesRs1, UsesRs2, UnitW;
  logic         Load, Store, Lr, Sc, Rmw, ScFail, Zero, Inval, DataFault, FirstOK, SecondOK, Cached;
  logic [63:0]  FetchFaultAdr, NextPC, RdVal, DataFaultAdr, MemAdr;
  logic [4:0]   Rd;
  logic [3:0]   UnitOp;
  logic [1:0]   MemSize;
  logic [15:0]  StoreMask;
  logic [127:0] StoreData;
  unit_t        Unit;
  logic         FsOn, FpOp, UsesRm, BadDynamic, FpOn;
  assign FsOn = in_mstatus.bits[14:13] != 2'b00;
  assign FpOn = FsOn;
  `include "spec_fp.svh"
`ifdef FP_SPEC
  rv64gc_fp_pkg::fpdec_t FpD;
`endif
  rv64gc_spec #(P) spec(`FP_ZERO .LoadLo('0), .LoadHi('0), .UnitVal('0), .Resv(1'b0), .ResvAdr('0), .Priv(2'b11), .DataPriv(2'b11), .SatpMode('0), .FetchT1('0), .FetchT2('0), .DataT1('0), .DataT2('0), .FetchPage(), .FetchPA1(), .FetchPA2(),
    .DataPage(), .MemPA1(), .MemPA2(), .PmpCfg('0), .PmpAddr('0), .*);

  // rv64gc_priv decides which SYSTEM words exist.  In machine mode that depends on no state.
  csrs_t       N, SM;
  logic        Trap, Ret, IntEnabled, IntPending, Wfi, WfiLimit, Discard, CsrWrite, PbmtOn, Early, IllegalInstr;
  logic [63:0] PrivPC, CsrVal, CsrNew;
  always_comb begin SM = S; SM.Priv = 2'b11; end
  rv64gc_priv #(P) priv(.S(SM), .Raw({32'b0, Raw}), .ExecNextPC(NextPC), .Counters('0), .MExt(1'b0), .SExt(1'b0), .MTimer(1'b0), .MSw(1'b0),
    `FP_NONE .TakeInt(1'b0), .Timeout(1'b0), .NextPC(PrivPC), .Resv(1'b0), .ResvAdr('0), .LoseResv(1'b0), .ResvN(), .ResvAdrN(), .FetchPage(1'b0), .DataPage(1'b0), .MemPA('0), .*);
  assign IllegalInstr = Trap & N.Mcause == 64'd2;

  // misa is read only here.  This is its reset value, and step_equiv.sv proves that no instruction changes it.
  always_comb misa: assume (in_misa.bits == {2'b10, 36'b0, P.MISA[25:0]});
  // The guards of the vector clauses read vtype and assert that it has a legal element width.  Sail's reset clears that
  // field, and only vector instructions, which never match, can write it.
  always_comb vtype: assume (~in_vtype.bits[5]);
  // SXL and UXL are always 2, which step_equiv.sv proves
  always_comb xl: assume (in_mstatus.bits[35:32] == 4'b1010);
  // Sail also has virtual modes, for the H extension.  step_equiv.sv proves that the hart never enters them.
  always_comb mode: assume (in_cur_privilege == Machine | in_cur_privilege == Supervisor | in_cur_privilege == User);

  // Which clauses belong to each class of the specification
  logic IsFpLoad, IsFpStore, IsLr, IsSc, IsRmw, IsLoad, IsStore, IsMul, IsDiv, IsClmul, IsXperm, IsAes, IsSha;
  // Sail decodes an instruction with a dynamic rounding mode and a reserved frm, and its execute then calls it illegal, which fp_equiv.sv compares
  localparam logic [NCLAUSE-1:0] ROUNDS = OP_F_MADD_TYPE_S | OP_F_MADD_TYPE_D | OP_F_MADD_TYPE_H | OP_F_BIN_RM_TYPE_S | OP_F_BIN_RM_TYPE_D | OP_F_BIN_RM_TYPE_H |
    OP_F_UN_RM_FF_TYPE_S | OP_F_UN_RM_FF_TYPE_D | OP_F_UN_RM_FF_TYPE_H | OP_F_UN_RM_FX_TYPE_S | OP_F_UN_RM_FX_TYPE_D | OP_F_UN_RM_FX_TYPE_H |
    OP_F_UN_RM_XF_TYPE_S | OP_F_UN_RM_XF_TYPE_D | OP_F_UN_RM_XF_TYPE_H | OP_FROUND_S | OP_FROUND_D | OP_FROUND_H | OP_FROUNDNX_S | OP_FROUNDNX_D | OP_FROUNDNX_H;
  assign FpOp       = Instr[6:0] inside {7'b0000111, 7'b0100111, 7'b1010011, 7'b1000011, 7'b1000111, 7'b1001011, 7'b1001111};
  assign UsesRm     = |(First & ROUNDS);
  assign BadDynamic = UsesRm & Instr[14:12] == 3'b111 & Frm inside {3'b101, 3'b110, 3'b111};
  assign IsFpLoad  = |(First & (OP_LOAD_FP | OP_C_FLD | OP_C_FLDSP));
  assign IsFpStore = |(First & (OP_STORE_FP | OP_C_FSD | OP_C_FSDSP));
  assign IsLr    = |(First & OP_LOADRES);
  assign IsSc    = |(First & OP_STORECON);
  assign IsRmw   = |(First & OP_AMO);
  assign IsLoad  = IsFpLoad  | |(First & (OP_LOAD | OP_LOADRES | OP_C_LW | OP_C_LD | OP_C_LWSP | OP_C_LDSP | OP_C_LBU | OP_C_LHU | OP_C_LH));
  assign IsStore = IsFpStore | |(First & (OP_STORE | OP_STORECON | OP_AMO | OP_C_SW | OP_C_SD | OP_C_SWSP | OP_C_SDSP | OP_C_SB | OP_C_SH));
  assign IsMul   = |(First & (OP_MUL | OP_MULW | OP_C_MUL));
  assign IsDiv   = |(First & (OP_DIV | OP_REM | OP_DIVW | OP_REMW));
  assign IsClmul = |(First & (OP_CLMUL | OP_CLMULH | OP_CLMULR));
  assign IsXperm = |(First & (OP_XPERM8 | OP_XPERM4));
  assign IsAes   = |(First & (OP_AES64DS | OP_AES64DSM | OP_AES64ES | OP_AES64ESM | OP_AES64IM | OP_AES64KS1I | OP_AES64KS2));
  assign IsSha   = |(First & (OP_SHA256SUM0 | OP_SHA256SUM1 | OP_SHA256SIG0 | OP_SHA256SIG1 | OP_SHA512SUM0 | OP_SHA512SUM1 | OP_SHA512SIG0 | OP_SHA512SIG1));

  always_comb begin
    no_exception: assert (~sail_have_exception);                       // Sail's functions run to their end
    kept:      assert ((Mine & ~KEPT) == '0);                          // no clause of an extension that this configuration lacks matches
    if (~FetchFault) begin
`ifdef FP_SPEC
      legal:   assert (Sys | Illegal == (Mine == '0 | BadDynamic));    // over all words, except the SYSTEM words
`else
      legal:   assert (Fp | Illegal == (Mine == '0) | Sys);            // over all words, except the floating-point and SYSTEM words
`endif
      sysword: assert (~Sys | IllegalInstr == (Mine == '0));           // these too
`ifdef FP_SPEC
      float:   assert (Fp == (|(First & FLOAT) & ~BadDynamic));         // the floating-point instructions are Sail's
`else
      float:   assert (|(First & FLOAT) == (Fp & Mine != '0));         // Sail's floating-point instructions are among the specification's
`endif
      fsoff:   assert (~Fp | FsOn | Mine == '0);                       // none of them exists with FS = 0
`ifdef FP_SPEC
      fpload:  assert (FpD.Load == IsFpLoad);
      fpstore: assert (FpD.Store == IsFpStore);
      fpnone:  assert (FpD == '0 | (Fp & ~Illegal));
`endif
      // One class each
      lr:      assert (Lr == IsLr);
      sc:      assert (Sc == IsSc);
      rmw:     assert (Rmw == IsRmw);
      load:    assert (Load == IsLoad);
      store:   assert (Store == IsStore);
      cmo:     assert (Cmo == |(First & (OP_ZICBOM | OP_ZICBOZ)));
      zero:    assert (Zero == |(First & OP_ZICBOZ));
      csr:     assert (Csr == |(First & (OP_CSRReg | OP_CSRImm)));
      fence:   assert (Fence == |(First & (OP_FENCE | OP_FENCE_TSO | OP_PAUSE)));
      fencei:  assert (FenceI == |(First & OP_FENCEI));
      sys:     assert (~Sys | Mine == '0 | |(First & (OP_ECALL | OP_EBREAK | OP_C_EBREAK | OP_MRET | OP_SRET | OP_WFI | OP_SFENCE_VMA | OP_SINVAL_VMA |
                                                        OP_SFENCE_W_INVAL | OP_SFENCE_INVAL_IR)));
      sysop:   assert (Sys | ~|(First & (OP_ECALL | OP_EBREAK | OP_C_EBREAK | OP_MRET | OP_SRET | OP_WFI | OP_SFENCE_VMA | OP_SINVAL_VMA |
                                                        OP_SFENCE_W_INVAL | OP_SFENCE_INVAL_IR)));
      // The unit and its operation
      mul:     assert ((Unit == U_MUL) == IsMul);
      div:     assert ((Unit == U_DIV) == IsDiv);
      clmul:   assert ((Unit == U_CLMUL) == IsClmul);
      xperm:   assert ((Unit == U_XPERM) == IsXperm);
      aes:     assert ((Unit == U_AES) == IsAes);
      sha:     assert ((Unit == U_SHA) == IsSha);
      wform:   assert (UnitW == |(First & (OP_MULW | OP_DIVW | OP_REMW)));
      rem:     assert (Unit != U_DIV | UnitOp[1] == |(First & (OP_REM | OP_REMW)));
      clmulop: assert (Unit != U_CLMUL | UnitOp == (First & OP_CLMUL ? 4'd1 : First & OP_CLMULH ? 4'd3 : 4'd2));
      xpermop: assert (Unit != U_XPERM | UnitOp == (First & OP_XPERM8 ? 4'd0 : 4'd1));
      aesop:   assert (Unit != U_AES | UnitOp == (First & OP_AES64DSM ? 4'b0000 : First & OP_AES64DS ? 4'b0100 : First & OP_AES64IM ? 4'b1000 :
                                                  First & OP_AES64ESM ? 4'b0001 : First & OP_AES64ES ? 4'b0101 : First & OP_AES64KS1I ? 4'b0010 : 4'b0011));
      shaop:   assert (Unit != U_SHA | UnitOp == (First & OP_SHA256SIG0 ? 4'b0000 : First & OP_SHA256SIG1 ? 4'b0001 : First & OP_SHA256SUM0 ? 4'b0010 :
                                                  First & OP_SHA256SUM1 ? 4'b0011 : First & OP_SHA512SIG0 ? 4'b1000 : First & OP_SHA512SIG1 ? 4'b1001 :
                                                  First & OP_SHA512SUM0 ? 4'b1010 : 4'b1011));
    end
    cov_word:  cover (~FetchFault & ~Compressed & IsMul);
    cov_comp:  cover (~FetchFault & Compressed & |Mine);
    cov_ill:   cover (~FetchFault & ~Compressed & Illegal);
    cov_illc:  cover (~FetchFault & Compressed & Illegal);
    cov_sys:   cover (~FetchFault & Sys & IllegalInstr);
    cov_mret:  cover (~FetchFault & |(First & OP_MRET));
    cov_float: cover (~FetchFault & Compressed & |(First & FLOAT));
`ifdef FP_SPEC
    cov_nofp:  cover (~FetchFault & FpOp & FsOn & Mine == '0);           // a floating-point word that does not exist
    cov_dyn:   cover (~FetchFault & BadDynamic);
    cov_fsoff: cover (~FetchFault & FpOp & ~FsOn & Raw[1:0] == 2'b00);
    cov_zfa:   cover (~FetchFault & |(First & OP_FCVTMOD_W_D) & ~Illegal);
    cov_flh:   cover (~FetchFault & IsFpLoad & MemSize == 2'b01);
`else
    cov_nofp:  cover (~FetchFault & Fp & FsOn & Mine == '0);           // the gap that fdecode_equiv.sv closes
`endif
    cov_ks1i:  cover (~FetchFault & |(First & OP_AES64KS1I));
    cov_ks1x:  cover (~FetchFault & Illegal & Raw[31:24] == 8'h31 & Raw[14:12] == 3'b001 & Raw[6:0] == 7'h13);  // a round that does not exist
    cov_two:   cover (Mine != First);                                  // two clauses match: a hint
  end
endmodule
