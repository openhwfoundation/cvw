///////////////////////////////////////////
// step_equiv.sv
//
// Purpose: Prove that rv32imc_priv agrees with the official Sail step function on traps, CSR access, MRET, WFI and interrupts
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
import rv32imc_pkg::*;
`include "parameter-defs.vh"

// The invariant: what rv32imc_priv leaves out is constant, and what it holds is what Sail holds
module sail_abstract import rv32imc_pkg::*; (
  input  logic [63:0]       mstatus, medeleg, menvcfg, instret,
  input  logic [31:0]       misa, mie, mip, mideleg, mtvec, mcause, mepc, mtval, mscratch, counteren, inhibit,
  input  logic [63:0]       mhpmevent[32], mhpmcounter[32],
  input  logic              elp, Machine, User,
  output csrs_t             S,
  output logic              Ok
);
  localparam logic [63:0] STATUS = 64'h0000_0000_0022_1888;          // TW, MPRV, MPP, MPIE, MIE
  logic HpmOk;
  assign S = '{Priv: {2{Machine}}, MIE: mstatus[3], MPIE: mstatus[7], MPRV: mstatus[17], TW: mstatus[21], MPP: mstatus[12:11],
               IE: {mie[11], mie[7], mie[3]}, Tvec: mtvec, Scratch: mscratch, EPC: mepc, Tval: mtval, Cause: mcause,
               CounterEn: counteren[6:0], Inhibit: inhibit[6:0], Instret: instret,
               Event: {mhpmevent[6][31:0], mhpmevent[5][31:0], mhpmevent[4][31:0], mhpmevent[3][31:0]}};
  always_comb begin
    HpmOk = 1'b1;
    for (int i = 3; i < 32; i++) HpmOk &= mhpmevent[i][63:32] == 0 & (i <= 6 | (mhpmevent[i][31:0] == 0 & mhpmcounter[i] == 0));
  end
  assign Ok = (Machine | User) & (mstatus & ~STATUS) == 0 & (mstatus[12] == mstatus[11]) & misa == 32'h40101104 &
              (mie & ~32'h888) == 0 & (mip & ~32'h888) == 0 & medeleg == 0 & mideleg == 0 & menvcfg == 0 & ~elp &
              ~mtvec[1] & (~mtvec[0] | mtvec[5:2] == 0) & (mcause & 32'h7fffffe0) == 0 & ~mepc[0] &
              (counteren & ~32'h7f) == 0 & (inhibit & ~32'h7d) == 0 & HpmOk;
endmodule

module step_equiv (
  input logic Waiting, ExitWait           // the hart waits in WFI, and the wait times out
);
  (* keep *) csrs_t  S, SOut, N, E;             // before, after in Sail, after in rv32imc_priv, and N with Sail's choice
  (* keep *) logic [31:0] SailPC;
  logic              OkIn, OkOut, Waits;
  logic [31:0]       XIn[32], XOut[32];
  logic [31:0]       Word, Raw, PC, Instr, Rs1Val, MemAdr, FetchFaultAdr, ExecNextPC, NextPC, CsrVal, CsrNew;
  logic              FetchFault, Illegal, Sys, Csr, Load, Store, Misaligned, AccessFault;
  logic              Trap, Ret, IntEnabled, Wfi, CsrWrite, TakeInt, Timeout, Wake, Enter;
  logic [2:0]        IP;
  logic [6:0][63:0]  Counters;
  logic [63:0]       McycleNew;
  logic [6:3][63:0]  HpmNew;

  `include "sail_state.svh"
  sail_toplevel sail_globals(.arg0(Waiting), .arg1(ExitWait), .sail_return(Waits), .*);

  sail_abstract abstract_in(.mstatus(in_mstatus.bits), .medeleg(in_medeleg.bits), .menvcfg(in_menvcfg.bits), .instret(in_minstret),
    .misa(in_misa.bits), .mie(in_mie.bits), .mip(in_mip.bits), .mideleg(in_mideleg.bits), .mtvec(in_mtvec.bits),
    .mcause(in_mcause.bits), .mepc(in_mepc), .mtval(in_mtval), .mscratch(in_mscratch),
    .counteren(in_mcounteren.bits), .inhibit(in_mcountinhibit.bits), .mhpmevent(in_mhpmevent), .mhpmcounter(in_mhpmcounter),
    .elp(in_elp), .Machine(in_cur_privilege == Machine), .User(in_cur_privilege == User), .S(S), .Ok(OkIn));
  sail_abstract abstract_out(.mstatus(out_mstatus.bits), .medeleg(out_medeleg.bits), .menvcfg(out_menvcfg.bits), .instret(out_minstret),
    .misa(out_misa.bits), .mie(out_mie.bits), .mip(out_mip.bits), .mideleg(out_mideleg.bits), .mtvec(out_mtvec.bits),
    .mcause(out_mcause.bits), .mepc(out_mepc), .mtval(out_mtval), .mscratch(out_mscratch),
    .counteren(out_mcounteren.bits), .inhibit(out_mcountinhibit.bits), .mhpmevent(out_mhpmevent), .mhpmcounter(out_mhpmcounter),
    .elp(out_elp), .Machine(out_cur_privilege == Machine), .User(out_cur_privilege == User), .S(SOut), .Ok(OkOut));
  assign XIn[0]  = '0;
  assign XOut[0] = '0;
  assign {XIn[1], XOut[1]} = {in_x1, out_x1};
  assign {XIn[2], XOut[2]} = {in_x2, out_x2};
  assign {XIn[3], XOut[3]} = {in_x3, out_x3};
  assign {XIn[4], XOut[4]} = {in_x4, out_x4};
  assign {XIn[5], XOut[5]} = {in_x5, out_x5};
  assign {XIn[6], XOut[6]} = {in_x6, out_x6};
  assign {XIn[7], XOut[7]} = {in_x7, out_x7};
  assign {XIn[8], XOut[8]} = {in_x8, out_x8};
  assign {XIn[9], XOut[9]} = {in_x9, out_x9};
  assign {XIn[10], XOut[10]} = {in_x10, out_x10};
  assign {XIn[11], XOut[11]} = {in_x11, out_x11};
  assign {XIn[12], XOut[12]} = {in_x12, out_x12};
  assign {XIn[13], XOut[13]} = {in_x13, out_x13};
  assign {XIn[14], XOut[14]} = {in_x14, out_x14};
  assign {XIn[15], XOut[15]} = {in_x15, out_x15};
  assign {XIn[16], XOut[16]} = {in_x16, out_x16};
  assign {XIn[17], XOut[17]} = {in_x17, out_x17};
  assign {XIn[18], XOut[18]} = {in_x18, out_x18};
  assign {XIn[19], XOut[19]} = {in_x19, out_x19};
  assign {XIn[20], XOut[20]} = {in_x20, out_x20};
  assign {XIn[21], XOut[21]} = {in_x21, out_x21};
  assign {XIn[22], XOut[22]} = {in_x22, out_x22};
  assign {XIn[23], XOut[23]} = {in_x23, out_x23};
  assign {XIn[24], XOut[24]} = {in_x24, out_x24};
  assign {XIn[25], XOut[25]} = {in_x25, out_x25};
  assign {XIn[26], XOut[26]} = {in_x26, out_x26};
  assign {XIn[27], XOut[27]} = {in_x27, out_x27};
  assign {XIn[28], XOut[28]} = {in_x28, out_x28};
  assign {XIn[29], XOut[29]} = {in_x29, out_x29};
  assign {XIn[30], XOut[30]} = {in_x30, out_x30};
  assign {XIn[31], XOut[31]} = {in_x31, out_x31};

  // The instruction.  fetch_equiv.sv and access_equiv.sv prove that the official fetch and data access have these outcomes.
  assign Word = in_w_word;
  assign Raw  = in_w_rvc ? {16'b0, Word[15:0]} : Word;
  assign PC   = in_PC;
  assign SailPC = out_PC;
  assign Rs1Val = XIn[Instr[19:15]];
  rv32imc_spec #(P) spec(.Raw, .PC, .Rs1Val, .Rs2Val('0), .LoadWord('0), .Product('0), .Quotient('0), .Remainder('0), .Instr,
    .FetchFault, .FetchFaultAdr, .Illegal, .Sys, .Csr, .Load, .Store, .Misaligned, .AccessFault, .MemAdr, .NextPC(ExecNextPC));
  always_comb begin
    fetch_size:  assume (in_w_rvc == (Word[1:0] != 2'b11));
    fetch_fault: assume (in_w_fault == FetchFault & in_w_adr == FetchFaultAdr);
    // Other instructions only retire here, with the next PC that jump_equiv.sv and arith_equiv.sv compare
    other:       assume (in_w_other == (~FetchFault & ~Illegal & ~Sys & ~Csr & ~Load & ~Store) & in_w_next == ExecNextPC);
    data_access: assume (in_w_misaligned == Misaligned & in_w_access == AccessFault & in_w_data_adr == MemAdr);
  end

  // The state before the step.  The assertions below show that the step keeps this, so only the first state is assumed.
  always_comb begin
    inv_in: assume (OkIn & ~PC[0] & in_written_trigger_index.tag == ZNONEZIZ8IZCETDATAZ5Z9ZK & in_minstretcfg.bits == 0);
    // A hart waits only after it has executed WFI, when nextPC is the address after it
    if (Waiting) wait_in: assume (~FetchFault & Word == 32'h10500073 & in_nextPC == PC + 32'd4);
  end

  // Interrupts as Sail samples them, at the start of the step
  assign IP = {in_mip.bits[11] | in_sig_meip, in_mtimecmp <= in_mtime,
               in_msip[0] | in_sig_msip};
  assign Counters = {in_mhpmcounter[6], in_mhpmcounter[5], in_mhpmcounter[4], in_mhpmcounter[3],
                     64'b0, in_mtime, in_mcycle};
  assign Wake    = (IP & S.IE) != 0;
  assign TakeInt = IntEnabled & ~Waiting;      // Sail takes every enabled interrupt at once, and a waiting WFI retires first
  assign Timeout = Waiting & ExitWait & ~Wake;
  // KeepInc turns on a known problem of the RTL (../core/README.md).  Sail does what the ISA says, so it is 0.
  rv32imc_priv priv(.S, .PC, .Instr, .Raw, .Rs1Val, .MemAdr, .FetchFaultAdr, .FetchFault, .Illegal, .Sys, .Csr, .Load, .Store, .Misaligned,
    .AccessFault, .ExecNextPC, .Counters, .IP, .TakeInt, .Timeout, .KeepInc(1'b0), .N, .NextPC, .Trap, .Ret, .IntEnabled, .Wfi, .CsrWrite, .CsrVal, .CsrNew);

  assign Enter   = ~Waiting & Wfi & ~Trap;

  // The two legal choices in ../core/README.md
  logic TvecChoice, CauseChoice, CauseLegal;
  assign TvecChoice  = CsrWrite & Instr[31:20] == 12'h305 & CsrNew[1];
  assign CauseChoice = CsrWrite & Instr[31:20] == 12'h342 & ~CauseLegal;
  // The causes that Sail accepts: machine and supervisor interrupts, and the exceptions of the base privileged architecture
  assign CauseLegal  = CsrNew[31] ? CsrNew[30:0] inside {1, 3, 5, 7, 9, 11} : CsrNew[30:0] inside {[0:9], 11, 12, 13, 15};
  always_comb begin
    E = N;
    if (TvecChoice)  E.Tvec  = S.Tvec[0] ? {CsrNew[31:6], 6'd1} : {CsrNew[31:2], 2'b00};   // Sail keeps the old mode
    if (CauseChoice) E.Cause = S.Cause;                                                     // Sail keeps the old value
  end

  always_comb begin
    no_exception: assert (~sail_have_exception);
    inv_out:      assert (OkOut & ~out_PC[0] & out_written_trigger_index.tag == ZNONEZIZ8IZCETDATAZ5Z9ZK & out_minstretcfg.bits == 0);
    if (Enter | (Waiting & ~Wake & ~ExitWait)) begin
      // WFI starts to wait or goes on waiting: nothing changes
      wait_ret:  assert (Waits);
      wait_csrs: assert (SOut == S & out_PC == PC);
      wait_out:  assert (out_nextPC == PC + 32'd4);
    end else begin
      step_ret:  assert (~Waits);
      step_pc:   assert (out_PC == NextPC);
      step_csrs: assert (SOut == E);
    end
  end
  // The next step starts from N.  Where N is not Sail's result, for the two choices, it must satisfy the invariant too.
  always_comb inv_spec: assert (N.Priv[0] == N.Priv[1] & N.MPP[0] == N.MPP[1] & ~N.Tvec[1] & (~N.Tvec[0] | N.Tvec[5:2] == 0) &
                                (N.Cause & 32'h7fffffe0) == 0 & ~N.EPC[0] & ~N.Inhibit[1] & ~NextPC[0]);
  for (genvar i = 1; i < 32; i++) begin : regs
    always_comb if (~Load & ~in_w_other) eq_reg: assert (XOut[i] == ((Csr & ~Trap & Instr[11:7] == i) ? CsrVal : XIn[i]));
  end

  // Writes to the counters that rv32imc_priv leaves to its caller
  always_comb begin
    McycleNew = Counters[0];
    if (CsrWrite & Instr[31:20] == 12'hB00) McycleNew[31:0]  = CsrNew;
    if (CsrWrite & Instr[31:20] == 12'hB80) McycleNew[63:32] = CsrNew;
    HpmNew = Counters[6:3];
    for (int i = 3; i <= 6; i++) begin
      if (CsrWrite & Instr[31:20] == 12'hB00 + i) HpmNew[i][31:0]  = CsrNew;
      if (CsrWrite & Instr[31:20] == 12'hB80 + i) HpmNew[i][63:32] = CsrNew;
    end
    eq_mcycle: assert (out_mcycle == McycleNew);
    eq_mtime:  assert (out_mtime == in_mtime);
    eq_hpm:    assert (out_mhpmcounter[3] == HpmNew[3] & out_mhpmcounter[4] == HpmNew[4] &
                       out_mhpmcounter[5] == HpmNew[5] & out_mhpmcounter[6] == HpmNew[6]);
    cov_other:   cover (in_w_other & ~TakeInt & S.Instret[31:0] == '1 & SOut.Instret[31:0] == '0 & NextPC[1:0] == 2'b10 & Raw[1:0] == 2'b01);
    cov_int2:    cover (in_w_other & TakeInt);
    cov_csr:     cover (CsrWrite & Instr[31:20] == 12'h300 & N.MPP != S.MPP);
    cov_csr_u:   cover (Csr & ~Trap & S.Priv == 0 & Instr[11:7] != 0 & CsrVal != 0);
    cov_mret:    cover (Ret & N.Priv == 0 & S.MPRV & ~N.MPRV);
    cov_int:     cover (TakeInt & NextPC[6:2] == 5'd11 & S.Tvec[0]);
    cov_illegal: cover (Trap & N.Cause == 2 & Raw[1:0] == 2'b01);
    cov_fetch:   cover (Trap & N.Cause == 1 & N.Tval == PC + 32'd2);
    cov_store:   cover (Trap & N.Cause == 7);
    cov_rvc:     cover (~Waiting & Load & ~Trap & Raw[1:0] == 2'b10);
    cov_mis:     cover (Trap & N.Cause == 4 & N.Tval == MemAdr & Raw[1:0] == 2'b00);
    cov_ebreak:  cover (Trap & N.Cause == 3 & Raw[1:0] == 2'b10);
    cov_wake:    cover (Waiting & ~Waits & ~Trap & Wake);
    cov_timeout: cover (Waiting & ~Waits & Trap);
    cov_enter:   cover (~Waiting & Waits);
    cov_tvec:    cover (TvecChoice & SOut.Tvec != N.Tvec);
    cov_cause:   cover (CauseChoice);
  end
endmodule
