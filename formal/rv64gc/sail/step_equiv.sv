///////////////////////////////////////////
// step_equiv.sv
//
// Purpose: Prove that rv64gc_priv agrees with the official Sail step function on traps, CSR access, MRET, SRET, WFI, interrupts and delegation
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// Combinational: one call of Sail's try_step from any state that satisfies the invariant below, on any word.
// The proof also shows that the step keeps the invariant, so the result holds for any number of steps.

`include "config.vh"
import cvw::*;
import rv64gc_pkg::*;
`include "parameter-defs.vh"

// The invariant: what rv64gc_priv leaves out is constant, and what it holds is what Sail holds
module sail_abstract import cvw::*; import rv64gc_pkg::*; #(parameter cvw_t P) (
  input  logic [63:0]        misa, mstatus, medeleg, mideleg, mie, mip, mtvec, stvec, mscratch, sscratch, mepc, sepc, mcause, scause, mtval, stval,
  input  logic [63:0]        menvcfg, senvcfg, mseccfg, stimecmp, satp, instret, minstretcfg,
  input  logic [31:0]        mcounteren, scounteren, inhibit, fcsr,
  input  logic [31:0][63:0]  mhpmevent,
  input  logic [63:0][7:0]   pmpcfg,
  input  logic [63:0][63:0]  pmpaddr,
  input  logic               elp, Machine, Supervisor, User,
  output csrs_t              S,
  output logic               Ok
);
  localparam logic [63:0] STATUS = 64'h0000_0000_007E_79AA;          // TSR, TW, TVM, MXR, SUM, MPRV, FS, MPP, SPP, MPIE, SPIE, MIE, SIE
  logic HpmOk, PmpOk;
  always_comb begin
    S = '0;
    S.Priv = Machine ? 2'b11 : {1'b0, Supervisor};
    {S.TSR, S.TW, S.TVM, S.MXR, S.SUM, S.MPRV} = mstatus[22:17];
    {S.FS, S.MPP, S.SPP, S.MPIE, S.SPIE, S.MIE, S.SIE} = {mstatus[14:11], mstatus[8], mstatus[7], mstatus[5], mstatus[3], mstatus[1]};
    {S.Medeleg, S.Mideleg, S.IE, S.IPsw} = {medeleg[15:0], mideleg[11:0], mie[11:0], mip[11:0] & 12'h222};
    {S.Mcounteren, S.Scounteren, S.Inhibit} = {mcounteren, scounteren, inhibit};
    {S.Mtvec, S.Stvec, S.Mscratch, S.Sscratch, S.Mepc, S.Sepc, S.Mcause, S.Scause, S.Mtval, S.Stval} =
      {mtvec, stvec, mscratch, sscratch, mepc, sepc, mcause, scause, mtval, stval};
    {S.Menvcfg, S.Senvcfg, S.Stimecmp, S.Satp, S.Instret, S.Frm, S.Fflags} = {menvcfg, senvcfg, stimecmp, satp, instret, fcsr[7:0]};
    for (int i = 0; i < 16; i++) {S.PmpCfg[i], S.PmpAddr[i]} = {pmpcfg[i], pmpaddr[i][53:0]};
    HpmOk = mhpmevent[2:0] == '0;
    for (int i = 3; i < 32; i++) begin
      S.Event[i] = mhpmevent[i];
      HpmOk &= mhpmevent[i][63:56] == '0;
    end
    PmpOk = pmpcfg[63:16] == '0 & pmpaddr[63:16] == '0;
    for (int i = 0; i < 16; i++) PmpOk &= spec_legal_cfg(pmpcfg[i]) & pmpaddr[i][63:54] == '0;
  end
  // no reserved bits, no NA4, and no W without R
  function automatic logic spec_legal_cfg(input logic [7:0] c);
    spec_legal_cfg = c[6:5] == 2'b00 & c[4:3] != 2'b10 & (c[0] | ~c[1]);
  endfunction
  // Sail stores bit 63 of mstatus, SD, and updates it with FS
  assign Ok = (Machine | Supervisor | User) & mstatus[63] == (S.FS == 2'b11) & (mstatus[62:0] & ~STATUS[62:0]) == 63'hA_0000_0000 & S.MPP != 2'b10 &
              misa == {2'b10, 36'b0, P.MISA[25:0]} & (medeleg & ~64'hB3FE) == 0 & (mideleg & ~64'h222) == 0 & (mie & ~64'hAAA) == 0 & (mip & ~64'h2AA) == 0 &
              ~mtvec[1] & (~mtvec[0] | mtvec[5:2] == 0) & ~stvec[1] & (~stvec[0] | stvec[5:2] == 0) & ~mepc[0] & ~sepc[0] &
              mcause[62:5] == 0 & scause[62:5] == 0 & menvcfg[60:8] == 0 & menvcfg[3:1] == 0 & menvcfg[5:4] != 2'b10 &
              senvcfg[63:8] == 0 & senvcfg[3:1] == 0 & senvcfg[5:4] != 2'b10 & mseccfg == 0 & satp[63:60] inside {4'd0, 4'd8, 4'd9, 4'd10} & ~inhibit[1] & fcsr[31:8] == 0 &
              minstretcfg == 0 & ~elp & HpmOk & PmpOk;
endmodule

`define STATE(x) \
    .misa(x``_misa.bits), .mstatus(x``_mstatus.bits), .medeleg(x``_medeleg.bits), .mideleg(x``_mideleg.bits), .mie(x``_mie.bits), .mip(x``_mip.bits), \
    .mtvec(x``_mtvec.bits), .stvec(x``_stvec.bits), .mscratch(x``_mscratch), .sscratch(x``_sscratch), .mepc(x``_mepc), .sepc(x``_sepc), \
    .mcause(x``_mcause.bits), .scause(x``_scause.bits), .mtval(x``_mtval), .stval(x``_stval), .menvcfg(x``_menvcfg.bits), .senvcfg(x``_senvcfg.bits), \
    .mseccfg(x``_mseccfg.bits), .stimecmp(x``_stimecmp), .satp(x``_satp), .instret(x``_minstret), .minstretcfg(x``_minstretcfg.bits), \
    .mcounteren(x``_mcounteren.bits), .scounteren(x``_scounteren.bits), .inhibit(x``_mcountinhibit.bits), .fcsr(x``_fcsr.bits), .elp(x``_elp), \
    .Machine(x``_cur_privilege == Machine), .Supervisor(x``_cur_privilege == Supervisor), .User(x``_cur_privilege == User)

module step_equiv (
  input logic        Waiting, ExitWait,          // the hart waits in WFI, and the wait times out
  input logic [55:3] ResvAdr,
  input logic [4:0]  Reg,                        // any register
  input trans_t      FetchT1, FetchT2, DataT1, DataT2          // any translation
);
  (* keep *) csrs_t  S, SOut, N, E;             // before, after in Sail, after in rv64gc_priv, and N with Sail's choice
  (* keep *) logic [63:0] SailPC;
  logic              OkIn, OkOut, Waits;
  logic [31:0]       Word, Raw, Instr;
  logic [63:0]       PC, Rs1Val, FetchFaultAdr, ExecNextPC, NextPC, CsrVal, CsrNew, DataFaultAdr, MemAdr;
  logic              FetchFault, Illegal, Sys, Csr, Cmo, Fp, Load, Store, Zero, FetchPage, DataFault, DataPage, Data, Lr, Sc, ResvN;
  logic [55:3]       ResvAdrN;
  logic              FpOn;
  logic [2:0]        Frm;
  logic [4:0]        FpFlags;
`ifdef FP_SPEC
  rv64gc_fp_pkg::fpdec_t FpD;
`endif
  `include "spec_fp.svh"
  logic [55:0]       MemPA1;
  logic              Trap, Ret, IntEnabled, IntPending, Wfi, WfiLimit, Discard, CsrWrite, Early, TakeInt, Timeout, Enter;
  logic [31:0][63:0] Counters, HpmIn, HpmOut, EventIn, EventOut;
  logic [63:0][7:0]  CfgIn, CfgOut;
  logic [63:0][63:0] AddrIn, AddrOut;
  logic [11:0]       CsrAdr;

  `include "sail_state.svh"
  `include "xregs.svh"
  sail_toplevel sail_globals(.arg0(Waiting), .arg1(ExitWait), .sail_return(Waits), .*);
  for (genvar i = 0; i < 32; i++) begin : hpm
    assign {HpmIn[i], HpmOut[i], EventIn[i], EventOut[i]} = {in_mhpmcounter[i], out_mhpmcounter[i], in_mhpmevent[i], out_mhpmevent[i]};
  end
  for (genvar i = 0; i < 64; i++) begin : pmp
    assign {CfgIn[i], CfgOut[i], AddrIn[i], AddrOut[i]} = {in_pmpcfg_n[i].bits, out_pmpcfg_n[i].bits, in_pmpaddr_n[i], out_pmpaddr_n[i]};
  end
  sail_abstract #(P) abstract_in (`STATE(in),  .mhpmevent(EventIn),  .pmpcfg(CfgIn),  .pmpaddr(AddrIn),  .S(S),    .Ok(OkIn));
  sail_abstract #(P) abstract_out(`STATE(out), .mhpmevent(EventOut), .pmpcfg(CfgOut), .pmpaddr(AddrOut), .S(SOut), .Ok(OkOut));

  // The instruction.  The other proofs of this directory show that the official fetch, data access and cache-block operations have these outcomes.
  assign Word   = in_w_word;
  assign Raw    = in_w_rvc ? {16'b0, Word[15:0]} : Word;
  assign PC     = in_PC;
  assign SailPC = out_PC;
  assign Rs1Val = XIn[Instr[19:15]];
  assign CsrAdr = Instr[31:20];
  rv64gc_spec #(P) spec(.Raw, .PC, .Rs1Val, .Rs2Val('0), .LoadLo('0), .LoadHi('0), .UnitVal('0), .Resv(1'b0), .ResvAdr('0), .Priv(S.Priv), .DataPriv(S.Priv),
    .SatpMode(S.Satp[63:60]), .FetchT1, .FetchT2, .DataT1, .DataT2, .FetchPage, .FetchPA1(), .FetchPA2(), .DataPage, .MemPA1, .MemPA2(),
    .PmpCfg('0), .PmpAddr('0), .Instr, .Compressed(), .FetchFault, .FetchFaultAdr, .Illegal, .Fence(), .FenceI(), .Sys, .Csr, .Cmo, .Fp, .NextPC(ExecNextPC),
    `FP_ZERO .Taken(), .RdWrite(), .Rd(), .RdVal(), .UsesRs1(), .UsesRs2(), .Unit(), .UnitOp(), .UnitW(), .Load, .Store, .Lr, .Sc, .Rmw(), .ScFail(), .Zero, .Inval(),
    .DataFault, .FirstOK(), .SecondOK(), .DataFaultAdr, .Cached(), .MemAdr, .MemSize(), .StoreMask(), .StoreData());
  assign Data = Load | Store;
  assign FpOn    = S.FS != 2'b00;
  assign Frm     = S.Frm;
  assign FpFlags = Fp & ~Data ? in_w_fp_flags : 5'd0;
  always_comb begin
    fetch_size:  assume (in_w_rvc == (Word[1:0] != 2'b11));
    fetch_fault: assume (in_w_fault == FetchFault & in_w_page == FetchPage & in_w_adr == FetchFaultAdr);
    // Other instructions only retire here, with the next PC that jump_equiv.sv and arith_equiv.sv compare
`ifdef FP_SPEC
    other:       assume (in_w_other == (~FetchFault & ~Illegal & ~Sys & ~Csr & ~Data & ~Cmo) & in_w_next == ExecNextPC);
    // fp_equiv.sv and fpaccess_equiv.sv prove that a legal floating-point instruction ends so, whatever flags the arithmetic raises
    float:       assume (in_w_fp_arith == (Fp & ~Data) & in_w_fp_writes == FpD.WritesF);
`else
    other:       assume (in_w_other == (~FetchFault & ~Illegal & ~Sys & ~Csr & ~Data & ~Cmo & ~Fp) & in_w_next == ExecNextPC);
    // The specification stops at floating-point instructions with FS on
    float:       assume ((~Fp | S.FS == 2'b00) & ~in_w_fp_arith & ~in_w_fp_writes);
`endif
    data_access: assume (in_w_data == Data & in_w_store == Store & in_w_access == DataFault & in_w_dpage == DataPage & in_w_data_adr == DataFaultAdr);
  end

  // The state before the step.  The assertions below show that the step keeps this, so only the first state is assumed.
  always_comb begin
    inv_in: assume (OkIn & ~PC[0] & in_written_trigger_index.tag == ZNONEZIZ8IZCETDATAZ5Z9ZK & in_written_event_index.tag == ZNONEZIZ8IZCEEVENT_CSRZ5Z9ZK);
    // Sail's interrupt generator also has a supervisor software interrupt, which Wally's platform does not have
    no_ssip: assume (in_sig_ssip == 1'b0);
    // A hart waits only after it has executed WFI, when nextPC is the address after it.  In user mode Sail never waits.
    if (Waiting) wait_in: assume (~FetchFault & Word == 32'h10500073 & in_nextPC == PC + 64'd4 & S.Priv != 2'b00);
  end

  // Interrupts and counters as Sail samples them, at the start of the step
  logic MExt, SExt, MTimer, MSw, Wake;
  assign {MExt, SExt, MTimer, MSw} = {in_sig_meip, in_sig_seip, in_mtimecmp <= in_mtime, in_msip[0] | in_sig_msip};
  assign Counters = {HpmIn[31:3], 64'b0, in_mtime, in_mcycle};
  assign Wake     = IntPending;
  assign TakeInt  = IntEnabled & ~Waiting;      // Sail takes every enabled interrupt at once, and a waiting WFI retires first
  // In user mode, Sail's WFI traps at once: a time limit of 0
  assign Timeout  = Waiting ? ExitWait & ~Wake : S.Priv == 2'b00;
  rv64gc_priv #(P) priv(`FP_PRIV .S, .PC, .Raw({32'b0, Raw}), .Rs1Val, .FetchFaultAdr, .DataFaultAdr, .Instr, .FetchFault, .FetchPage, .Illegal, .Sys, .Csr, .Cmo, .Fp,
    .Store(Store | Cmo), .DataFault, .DataPage, .ExecNextPC, .Counters, .MExt, .SExt, .MTimer, .MSw, .TakeInt, .Timeout, .N, .NextPC, .Trap, .Ret, .IntEnabled,
    .IntPending, .Wfi, .WfiLimit, .Lr, .Sc, .Resv(in_w_reserved), .ResvAdr, .MemPA(MemPA1[55:3]), .LoseResv(1'b0), .ResvN, .ResvAdrN, .Discard, .CsrWrite, .CsrVal, .CsrNew, .PbmtOn(), .Early);
  assign Enter    = ~Waiting & Wfi & ~Trap;

  // The legal choices, listed in README.md.  E is what the specification would do with Sail's choice.
  logic        MtvecChoice, StvecChoice, McauseChoice, ScauseChoice, EventChoice, StipChoice;
  logic [15:0] PermChoice, Na4Choice;
  logic [7:0]  NewCfg[16];
  assign MtvecChoice  = CsrWrite & CsrAdr == 12'h305 & CsrNew[1];
  assign StvecChoice  = CsrWrite & CsrAdr == 12'h105 & CsrNew[1];
  // The causes that Sail accepts: machine and supervisor interrupts, and the exceptions of the base privileged architecture; for scause, all below 32
  assign McauseChoice = CsrWrite & CsrAdr == 12'h342 & ~(CsrNew[63] ? CsrNew[62:0] inside {1, 3, 5, 7, 9, 11} : CsrNew[62:0] inside {[0:9], 11, 12, 13, 15});
  assign ScauseChoice = CsrWrite & CsrAdr == 12'h142 & CsrNew[62:5] != 0;
  assign EventChoice  = CsrWrite & CsrAdr >= 12'h323 & CsrAdr <= 12'h33F & CsrNew[63:56] != 0;
  assign StipChoice   = S.Menvcfg[63];
  for (genvar i = 0; i < 16; i++) begin : cfg
    logic Written;
    assign NewCfg[i]     = CsrNew[8*(i%8)+:8];
    assign Written       = CsrWrite & CsrAdr == (i < 8 ? 12'h3A0 : 12'h3A2) & ~S.PmpCfg[i][7];
    assign PermChoice[i] = Written & NewCfg[i][1:0] == 2'b10;
    assign Na4Choice[i]  = Written & NewCfg[i][4:3] == 2'b10;
  end
  always_comb begin
    E = N;
    if (MtvecChoice)  E.Mtvec  = S.Mtvec[0] ? {CsrNew[63:6], 6'd1} : {CsrNew[63:2], 2'b00};                // Sail keeps the old mode
    if (StvecChoice)  E.Stvec  = S.Stvec[0] ? {CsrNew[63:6], 6'd1} : {CsrNew[63:2], 2'b00};
    if (McauseChoice) E.Mcause = S.Mcause;                                                                 // and the old cause
    if (ScauseChoice) E.Scause = S.Scause;
    for (int i = 0; i < 16; i++) begin
      if (PermChoice[i]) E.PmpCfg[i][2:0] = 3'b000;                                                        // and clears X too
      if (Na4Choice[i])  E.PmpCfg[i][4:3] = 2'b00;                                                         // and turns the entry off
    end
    if (EventChoice) for (int i = 3; i < 32; i++) E.Event[i][63:56] = '0;                                  // and has 56 bits
    if (StipChoice)  E.IPsw[5] = in_mtime >= S.Stimecmp;                                                   // and stores the comparison in mip.STIP
  end

  always_comb begin
    no_exception: assert (~sail_have_exception);
    inv_out: assert (OkOut & ~out_PC[0] & out_written_trigger_index.tag == ZNONEZIZ8IZCETDATAZ5Z9ZK &
                                  (Waits | out_written_event_index.tag == ZNONEZIZ8IZCEEVENT_CSRZ5Z9ZK) & out_sig_ssip == 1'b0);
    if (Enter | (Waiting & ~Wake & ~ExitWait)) begin
      // WFI starts to wait or goes on waiting: nothing changes but mip.STIP
      wait_ret:  assert (Waits & S.Priv != 2'b00);
      wait_csrs: assert ({SOut.IPsw[11:6], SOut.IPsw[4:0]} == {S.IPsw[11:6], S.IPsw[4:0]} & out_PC == PC & out_written_event_index == in_written_event_index);
      wait_out:  assert (out_nextPC == PC + 64'd4);
    end else begin
      step_ret:  assert (~Waits);
      step_pc:   assert (out_PC == NextPC);
    end
  end
  // The CSRs, in groups, so that a failure says where
  csrs_t W;
  assign W = Enter | (Waiting & ~Wake & ~ExitWait) ? '{IPsw: {S.IPsw[11:6], StipChoice ? in_mtime >= S.Stimecmp : S.IPsw[5], S.IPsw[4:0]}, default: '0} : E;
  logic Stay;
  assign Stay = Enter | (Waiting & ~Wake & ~ExitWait);
  csrs_t X;                       // what Sail must have after the step
  always_comb begin
    X = Stay ? S : E;
    X.IPsw = W.IPsw;
  end
  always_comb begin
    eq_priv:    assert (SOut.Priv == X.Priv);
    eq_status:  assert ({SOut.MIE, SOut.SIE, SOut.MPIE, SOut.SPIE, SOut.SPP, SOut.MPRV, SOut.SUM, SOut.MXR, SOut.TVM, SOut.TW, SOut.TSR, SOut.MPP} ==
                        {X.MIE, X.SIE, X.MPIE, X.SPIE, X.SPP, X.MPRV, X.SUM, X.MXR, X.TVM, X.TW, X.TSR, X.MPP});
    eq_float:   assert ({SOut.FS, SOut.Frm, SOut.Fflags} == {X.FS, X.Frm, X.Fflags});
    eq_deleg:   assert ({SOut.Medeleg, SOut.Mideleg, SOut.IE} == {X.Medeleg, X.Mideleg, X.IE});
    eq_ip:      assert (SOut.IPsw == X.IPsw);
    eq_counten: assert ({SOut.Mcounteren, SOut.Scounteren, SOut.Inhibit} == {X.Mcounteren, X.Scounteren, X.Inhibit});
    eq_tvec:    assert ({SOut.Mtvec, SOut.Stvec} == {X.Mtvec, X.Stvec});
    eq_scratch: assert ({SOut.Mscratch, SOut.Sscratch} == {X.Mscratch, X.Sscratch});
    eq_epc:     assert ({SOut.Mepc, SOut.Sepc} == {X.Mepc, X.Sepc});
    eq_cause:   assert ({SOut.Mcause, SOut.Scause} == {X.Mcause, X.Scause});
    eq_tval:    assert ({SOut.Mtval, SOut.Stval} == {X.Mtval, X.Stval});
    eq_envcfg:  assert ({SOut.Menvcfg, SOut.Senvcfg} == {X.Menvcfg, X.Senvcfg});
    eq_stimecmp: assert (SOut.Stimecmp == X.Stimecmp);
    eq_satp:    assert (SOut.Satp == X.Satp);
    eq_pmpcfg:  assert (SOut.PmpCfg == X.PmpCfg);
    eq_pmpaddr: assert (SOut.PmpAddr == X.PmpAddr);
    eq_instret: assert (SOut.Instret == X.Instret);
    eq_event:   assert (SOut.Event == X.Event);
    eq_all:     assert (SOut == X);
  end
  // The next step starts from N.  Where N is not Sail's result, for the choices, it must satisfy the invariant too.
  logic PmpN;
  always_comb begin
    PmpN = 1'b1;
    for (int i = 0; i < 16; i++) PmpN &= N.PmpCfg[i][6:5] == 0 & N.PmpCfg[i][4:3] != 2'b10 & (N.PmpCfg[i][0] | ~N.PmpCfg[i][1]);
    inv_spec: assert (N.Priv != 2'b10 & N.MPP != 2'b10 & ~N.Mtvec[1] & (~N.Mtvec[0] | N.Mtvec[5:2] == 0) & ~N.Stvec[1] & (~N.Stvec[0] | N.Stvec[5:2] == 0) &
                      N.Mcause[62:5] == 0 & N.Scause[62:5] == 0 & ~N.Mepc[0] & ~N.Sepc[0] & ~N.Inhibit[1] & ~NextPC[0] & PmpN &
                      N.Menvcfg[60:8] == 0 & N.Menvcfg[3:1] == 0 & N.Menvcfg[5:4] != 2'b10 & N.Senvcfg[63:8] == 0 & N.Senvcfg[3:1] == 0 & N.Senvcfg[5:4] != 2'b10 &
                      N.Satp[63:60] inside {4'd0, 4'd8, 4'd9, 4'd10} & (N.Medeleg & ~16'hB3FE) == 0 & (N.Mideleg & ~12'h222) == 0 & (N.IE & ~12'hAAA) == 0 & (N.IPsw & ~12'h222) == 0);
  end
  always_comb if (Reg != 5'd0) eq_reg: assert (XOut[Reg] == ((Csr & ~Trap & Instr[11:7] == Reg) ? CsrVal : XIn[Reg]));
  // The reservation: Sail keeps it here, as the specification does with LoseResv = 0.  atomic_equiv.sv is about LR and SC with this result.
  always_comb begin
    resv:     assert (ResvN == (Trap ? out_w_reserved : Lr | out_w_reserved & ~Sc));
    resv_adr: assert (ResvAdrN == (Lr & ~Trap ? MemPA1[55:3] : ResvAdr));
  end

  // Writes to the counters that rv64gc_priv leaves to its caller
  logic [31:0][63:0] HpmNew;
  always_comb begin
    eq_mcycle: assert (out_mcycle == (CsrWrite & CsrAdr == 12'hB00 ? CsrNew : in_mcycle));
    eq_time:   assert (out_mtime == in_mtime & out_mtimecmp == in_mtimecmp & out_msip == in_msip);
    HpmNew = HpmIn;
    for (int i = 3; i < 32; i++) if (CsrWrite & CsrAdr == 12'hB00 + i) HpmNew[i] = CsrNew;
    eq_hpm:    assert (HpmOut == HpmNew);
    // Cache-block operations and SFENCE.VMA
    if (Cmo & ~Zero & ~Trap) eq_discard: assert (out_w_discard == Discard);
    eq_flush:  assert (out_w_flush == (in_w_flush | (Sys & ~Trap & ~Waiting & Instr[31:27] == 5'b00010 & Instr[25] & Instr[14:7] == 0)));
  end
  // WFI in user mode, where Sail traps at once.  Wally may also retire it, when an interrupt arrives within the time limit.
  csrs_t NU;
  logic  TrapU;
  logic [63:0] NextU;
  rv64gc_priv #(P) privu(`FP_PRIV .S, .PC, .Raw({32'b0, Raw}), .Rs1Val, .FetchFaultAdr, .DataFaultAdr, .Instr, .FetchFault, .FetchPage, .Illegal, .Sys, .Csr, .Cmo, .Fp,
    .Store(Store | Cmo), .DataFault, .DataPage, .ExecNextPC, .Counters, .MExt, .SExt, .MTimer, .MSw, .TakeInt(1'b0), .Timeout(1'b0), .N(NU), .NextPC(NextU), .Trap(TrapU),
    .Ret(), .IntEnabled(), .IntPending(), .Wfi(), .WfiLimit(), .Lr, .Sc, .Resv(1'b0), .ResvAdr('0), .MemPA(MemPA1[55:3]), .LoseResv(1'b0), .ResvN(), .ResvAdrN(), .Discard(), .CsrWrite(), .CsrVal(), .CsrNew(), .PbmtOn(), .Early());
  csrs_t SU;
  always_comb begin
    SU = S;
    if (~S.Inhibit[2]) SU.Instret = S.Instret + 64'd1;
    if (Wfi & ~FetchFault & S.Priv == 2'b00) wfi_user: assert (~TrapU & NU == SU & NextU == PC + 64'd4);
  end

  always_comb begin
    cov_other:   cover (in_w_other & ~TakeInt & S.Instret[31:0] == '1 & SOut.Instret[31:0] == '0 & NextPC[1:0] == 2'b10 & Raw[1:0] == 2'b01);
    cov_int2:    cover (in_w_other & TakeInt);
    cov_csr:     cover (CsrWrite & CsrAdr == 12'h300 & N.MPP != S.MPP);
    cov_csr_u:   cover (Csr & ~Trap & S.Priv == 0 & CsrAdr == 12'hC1F & Instr[11:7] != 0 & CsrVal != 0);
    cov_mret:    cover (Ret & S.Priv == 3 & N.Priv == 0 & S.MPRV & ~N.MPRV);
    cov_sret:    cover (Ret & S.Priv == 1 & N.Priv == 1 & N.SIE & ~S.SIE);
    cov_tsr:     cover (Trap & S.Priv == 1 & S.TSR & Raw == 32'h10200073 & N.Mcause == 2);
    cov_int:     cover (TakeInt & N.Priv == 1 & NextPC[6:2] == 5'd5 & S.Stvec[0]);
    cov_mint:    cover (TakeInt & N.Priv == 3 & S.Priv == 3 & NextPC[6:2] == 5'd11 & S.Mtvec[0]);
    cov_stip:    cover (TakeInt & S.Menvcfg[63] & ~S.IPsw[5] & N.Scause[4:0] == 5'd5);
    cov_deleg:   cover (Trap & ~TakeInt & N.Priv == 1 & N.Scause == 2 & S.Priv == 0 & Raw[1:0] == 2'b01);
    cov_ecall_s: cover (Trap & ~TakeInt & N.Mcause == 9 & S.Priv == 1);
    cov_fetch:   cover (Trap & N.Mcause == 1 & N.Mtval == PC + 64'd2);
    cov_store:   cover (Trap & N.Scause == 7 & N.Priv == 1);
    cov_cbo:     cover (Trap & Cmo & N.Mcause == 7 & S.Priv == 0);
    cov_cbo_ill: cover (Trap & Cmo & N.Mcause == 2 & S.Priv == 0 & S.Menvcfg[7:4] == 4'b1111);
    cov_inval:   cover (Discard & S.Priv == 0);
    cov_fsoff:   cover (Trap & Illegal & Instr[6:0] == 7'b1010011 & S.FS == 2'b00 & Instr[31:12] == '0);
`ifdef FP_SPEC
    cov_fdyn:    cover (Trap & Illegal & Instr[6:0] == 7'b1010011 & S.FS == 2'b11 & S.Frm == 3'd5 & Instr[31:12] == 20'h00007);
    cov_flags:   cover (in_w_other & ~TakeInt & Fp & ~FpD.WritesF & S.FS == 2'b01 & SOut.FS == 2'b11 & SOut.Fflags == 5'b10001 & S.Fflags == 5'b00001);
    cov_fclean:  cover (in_w_other & ~TakeInt & Fp & FpD.WritesX & S.FS == 2'b10 & SOut.FS == 2'b10);
    cov_fload:   cover (~TakeInt & Fp & Load & ~DataFault & S.FS == 2'b01 & SOut.FS == 2'b11);
    cov_ffault:  cover (~TakeInt & Fp & Load & DataFault & S.FS == 2'b01 & SOut.FS == 2'b01);
`endif
    cov_fcsr:    cover (CsrWrite & CsrAdr == 12'h003 & S.FS == 1);
    cov_ebreak:  cover (Trap & N.Mcause == 3 & Raw[1:0] == 2'b10);
    cov_wake:    cover (Waiting & ~Waits & ~Trap & Wake);
    cov_timeout: cover (Waiting & ~Waits & Trap & S.Priv == 1);
    cov_enter:   cover (~Waiting & Waits);
    cov_wfi_u:   cover (~Waiting & Trap & Wfi & S.Priv == 0 & ~TakeInt);
    cov_mtvec:   cover (MtvecChoice & SOut.Mtvec != N.Mtvec);
    cov_stvec:   cover (StvecChoice & SOut.Stvec != N.Stvec);
    cov_mcause:  cover (McauseChoice);
    cov_scause:  cover (ScauseChoice);
    cov_event:   cover (EventChoice);
    cov_perm:    cover (PermChoice[9] & SOut.PmpCfg[9] != N.PmpCfg[9]);
    cov_na4:     cover (Na4Choice[3] & SOut.PmpCfg[3] != N.PmpCfg[3]);
    cov_stce:    cover (StipChoice & CsrWrite & CsrAdr == 12'h30A & ~N.Menvcfg[63] & SOut.IPsw[5] != N.IPsw[5]);
    cov_lock:    cover (CsrAdr == 12'h3B4 & CsrWrite & S.PmpCfg[5] == 8'h8F & N.PmpAddr[4] == S.PmpAddr[4] & CsrNew[53:0] != S.PmpAddr[4]);
    cov_satp:    cover (CsrWrite & CsrAdr == 12'h180 & CsrNew[63:60] == 4'd9 & SOut.Satp == CsrNew & S.Satp != CsrNew & S.Priv == 1);
    cov_fpage:   cover (Trap & N.Scause == 12 & N.Priv == 1 & N.Stval == PC + 64'd2 & S.Priv == 0);
    cov_lpage:   cover (Trap & Load & N.Scause == 13 & N.Priv == 1);
    cov_cpage:   cover (Trap & Cmo & N.Mcause == 15);
    cov_sfence:  cover (~in_w_flush & out_w_flush & S.Priv == 1);
  end
endmodule
