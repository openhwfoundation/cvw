///////////////////////////////////////////
// rv64gc_priv.sv
//
// Purpose: Privileged state and its next-state function, transcribed from the Sail model; not yet compared with it
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////


// Sail text: check_CSR, doCSR, read_CSR, write_CSR, trap_handler, exception_delegatee, getPendingSet, MRET, SRET, SFENCE.VMA, WFI, try_step.
// "Choice" marks where the ISA allows several results and Wally's differs from the one Sail picks.

module rv64gc_priv import cvw::*; import rv64gc_pkg::*; #(parameter cvw_t P) (
  input  csrs_t             S,              // state before the instruction
  input  logic [63:0]       PC, Raw, Rs1Val, FetchFaultAdr, DataFaultAdr,
  input  logic [31:0]       Instr,
  input  logic              FetchFault, FetchPage, Illegal, Sys, Csr, Cmo, Fp, Store, DataFault, DataPage,  // Store: a fault is one of a store; Page: it is a page fault
  input  logic [63:0]       ExecNextPC,     // where the program continues without a trap or return
  input  logic [31:0][63:0] Counters,       // present values of the counters; [1] is time, [2] is not used
  input  logic              MExt, SExt, MTimer, MSw,    // interrupt inputs
  input  logic              TakeInt,        // an interrupt is taken instead of the instruction
  input  logic              Timeout,        // WFI gives up waiting
  output csrs_t             N,              // state after it
  output logic [63:0]       NextPC,
  output logic              Trap, Ret,
  output logic              IntEnabled,     // an interrupt may be taken here
  output logic              IntPending,     // one is pending and enabled in mie, whatever mstatus says: WFI ends
  output logic              Wfi, WfiLimit,  // the instruction is WFI; it may give up waiting in this mode
  input  logic              FpWritesF,      // FP: the instruction writes f[rd]
  input  logic [4:0]        FpFlags,        // FP: the flags that it raises; 0 for loads, stores and all other instructions
  input  logic              Lr, Sc, Resv,   // the reservation before the instruction
  input  logic [55:3]       ResvAdr,
  input  logic [55:3]       MemPA,          // physical address of the access
  input  logic              LoseResv,       // choice: a trap loses the reservation
  output logic              ResvN,          // the reservation after it
  output logic [55:3]       ResvAdrN,
  output logic              Discard,        // CBO.INVAL may drop what was not written back
  output logic              CsrWrite,       // a legal CSR write, of CsrNew
  output logic [63:0]       CsrVal, CsrNew,
  output logic              PbmtOn,         // it would turn page-based memory types on
  output logic              Early           // an exception that is known as soon as the instruction arrives
);
  localparam logic [1:0]  M = 2'b11, SUP = 2'b01, U = 2'b00;
  localparam logic [11:0] SINTS = 12'h222;            // interrupts that can be delegated

  logic [11:0] Adr, IP, MaskS;
  logic [6:0]  Bank;
  logic [4:0]  Num;
  logic        Exists, CsrLegal, WriteReq, Ecall, Ebreak, Mret, Sret, Vma, FenceInval, WfiInstr, IllegalInstr, ToS, FsOn, TimeOk;
  logic [63:0] Operand, CsrOld, Tvec, Tval, Cause, Mstatus, Sstatus;
  logic [4:0]  Code, IntCode;
  logic [11:0] PendM, PendS, Take;

  // cache-block operations: CBZE, CBCFE and CBIE of menvcfg, and in user mode of senvcfg too
  logic [3:0] Cbe;
  logic       CmoOK;
  assign Cbe     = S.Priv == M ? 4'b1111 : S.Menvcfg[7:4] & (S.Priv == U ? S.Senvcfg[7:4] : 4'b1111);
  assign CmoOK   = Instr[22] ? Cbe[3] : Instr[21:20] == 2'b00 ? Cbe[1:0] != 2'b00 : Cbe[2];
  assign Discard = Cmo & Instr[22:20] == 3'b000 & Cbe[1:0] == 2'b11 & ~Trap;

  // LR makes a reservation and SC ends it, whether it succeeds or not
  assign ResvN    = Trap ? Resv & ~LoseResv : Lr | Resv & ~Sc;
  assign ResvAdrN = Lr & ~Trap ? MemPA : ResvAdr;

  assign FsOn   = S.FS != 2'b00;
  assign TimeOk = S.Priv == M | (S.Mcounteren[1] & S.Menvcfg[63]);                // stimecmp

  // mip.  With menvcfg.STCE the timer interrupt of supervisor mode comes from stimecmp.
  assign IP = {MExt, 1'b0, SExt | S.IPsw[9], 1'b0, MTimer, 1'b0, S.Menvcfg[63] ? Counters[1] >= S.Stimecmp : S.IPsw[5], 1'b0,
               MSw, 1'b0, S.IPsw[1], 1'b0};

  ///////////////////////////////////////////
  // CSR read: which CSRs exist, and their values
  ///////////////////////////////////////////
  assign Adr = Instr[31:20];
  assign {Bank, Num} = Adr;
  assign MaskS = SINTS & S.Mideleg;
  always_comb begin
    Sstatus = '0;                                                                // SD, UXL = 64, no big-endian mode
    {Sstatus[63], Sstatus[33:32], Sstatus[19:18], Sstatus[14:13], Sstatus[8], Sstatus[5], Sstatus[1]} =
      {S.FS == 2'b11, 2'b10, S.MXR, S.SUM, S.FS, S.SPP, S.SPIE, S.SIE};
    Mstatus = Sstatus;
    {Mstatus[35:34], Mstatus[22:20], Mstatus[17], Mstatus[12:11], Mstatus[7], Mstatus[3]} =
      {2'b10, S.TSR, S.TW, S.TVM, S.MPRV, S.MPP, S.MPIE, S.MIE};
  end
  always_comb begin
    Exists = 1'b1;
    CsrVal = '0;
    case (Adr)
      12'h001: begin Exists = FsOn; CsrVal[4:0] = S.Fflags; end                  // fflags, frm, fcsr
      12'h002: begin Exists = FsOn; CsrVal[2:0] = S.Frm; end
      12'h003: begin Exists = FsOn; CsrVal[7:0] = {S.Frm, S.Fflags}; end
      12'h100: CsrVal = Sstatus;
      12'h104: CsrVal[11:0] = S.IE & MaskS;
      12'h105: CsrVal = S.Stvec;
      12'h106: CsrVal[31:0] = S.Scounteren;
      12'h10A: CsrVal = S.Senvcfg;
      12'h140: CsrVal = S.Sscratch;
      12'h141: CsrVal = S.Sepc;
      12'h142: CsrVal = S.Scause;
      12'h143: CsrVal = S.Stval;
      12'h144: CsrVal[11:0] = IP & MaskS;
      12'h14D: begin Exists = TimeOk; CsrVal = S.Stimecmp; end
      12'h180: begin Exists = S.Priv == M | ~S.TVM; CsrVal = S.Satp; end
      12'h300: CsrVal = Mstatus;
      12'h301: CsrVal = {2'b10, 36'b0, P.MISA[25:0]};                            // misa, read only
      12'h302: CsrVal[15:0] = S.Medeleg;
      12'h303: CsrVal[11:0] = S.Mideleg;
      12'h304: CsrVal[11:0] = S.IE;
      12'h305: CsrVal = S.Mtvec;
      12'h306: CsrVal[31:0] = S.Mcounteren;
      12'h30A: CsrVal = S.Menvcfg;
      12'h320: CsrVal[31:0] = S.Inhibit;
      12'h340: CsrVal = S.Mscratch;
      12'h341: CsrVal = S.Mepc;
      12'h342: CsrVal = S.Mcause;
      12'h343: CsrVal = S.Mtval;
      12'h344: CsrVal[11:0] = IP;
      12'h3A0: CsrVal = S.PmpCfg[7:0];
      12'h3A2: CsrVal = S.PmpCfg[15:8];
      12'hF11: CsrVal = 64'h602;                                                 // mvendorid, marchid, mimpid, mhartid, mconfigptr
      12'hF12: CsrVal = 64'h24;
      12'hF13: CsrVal = 64'h100;
      12'hF14, 12'hF15: ;
      default:
        case (Bank)
          7'b0011001: begin Exists = Num >= 5'd3; if (Exists) CsrVal = S.Event[Num]; end           // mhpmevent3-31
          7'b0011101: begin Exists = Num >= 5'd16; CsrVal[53:0] = PmpAdr(S.PmpAddr[Num[3:0]], S.PmpCfg[Num[3:0]]); end   // pmpaddr0-15
          7'b1011000: begin Exists = Num != 5'd1; CsrVal = Num == 5'd2 ? S.Instret : Counters[Num]; end      // mcycle, minstret, mhpmcounter3-31
          7'b1100000: begin                                                      // cycle, time, instret, hpmcounter3-31
            Exists = S.Priv == M | S.Mcounteren[Num] & (S.Priv == SUP | S.Scounteren[Num]);
            CsrVal = Num == 5'd2 ? S.Instret : Counters[Num];
          end
          default: Exists = 1'b0;
        endcase
    endcase
  end

  assign Operand  = Instr[14] ? {59'b0, Instr[19:15]} : Rs1Val;
  assign WriteReq = Instr[13:12] == 2'b01 | Instr[19:15] != 5'd0;
  assign CsrLegal = Exists & S.Priv >= Adr[9:8] & ~(WriteReq & Adr[11:10] == 2'b11);
  // CSRRS and CSRRC to mip and sip start from the bits that software wrote, without the interrupt inputs
  assign CsrOld   = (Adr == 12'h344 | Adr == 12'h144) ? {52'b0, S.IPsw} : CsrVal;
  assign CsrNew   = Instr[13:12] == 2'b01 ? Operand : Instr[13:12] == 2'b10 ? CsrOld | Operand : CsrOld & ~Operand;

  ///////////////////////////////////////////
  // SYSTEM instructions other than CSR access
  ///////////////////////////////////////////
  logic Rs1Zero, RdZero;
  assign {Rs1Zero, RdZero} = {Instr[19:15] == 5'd0, Instr[11:7] == 5'd0};
  assign Ecall      = Sys & RdZero & Rs1Zero & Adr == 12'h000;
  assign Ebreak     = Sys & RdZero & Rs1Zero & Adr == 12'h001;
  assign Sret       = Sys & RdZero & Rs1Zero & Adr == 12'h102 & (S.Priv == M | S.Priv == SUP & ~S.TSR);
  assign Mret       = Sys & RdZero & Rs1Zero & Adr == 12'h302 & S.Priv == M;
  assign WfiInstr   = Sys & RdZero & Rs1Zero & Adr == 12'h105;
  // SFENCE.VMA and SINVAL.VMA; SFENCE.W.INVAL and SFENCE.INVAL.IR.  They only limit which page tables a later translation may come from.
  assign Vma        = Sys & RdZero & (Adr[11:5] == 7'b0001001 | Adr[11:5] == 7'b0001011) & (S.Priv == M | S.Priv == SUP & ~S.TVM);
  assign FenceInval = Sys & RdZero & Rs1Zero & (Adr == 12'h180 | Adr == 12'h181) & S.Priv != U;
  assign Wfi        = WfiInstr;
  // Choice: in user mode WFI may give up with mstatus.TW = 0 too, as the ISA allows when there is a supervisor mode
  assign WfiLimit   = S.Priv == U | S.TW & S.Priv != M;

  ///////////////////////////////////////////
  // Interrupts, taken before the instruction
  ///////////////////////////////////////////
  assign PendM      = (S.Priv != M | S.MIE) ? IP & S.IE & ~S.Mideleg : '0;
  assign PendS      = (S.Priv == U | S.Priv == SUP & S.SIE) ? IP & S.IE & S.Mideleg : '0;
  assign Take       = PendM != 0 ? PendM : PendS;
  assign IntPending = (IP & S.IE) != 0;
  assign IntEnabled = Take != 0;
  assign IntCode    = Take[11] ? 5'd11 : Take[3] ? 5'd3 : Take[7] ? 5'd7 : Take[9] ? 5'd9 : Take[1] ? 5'd1 : 5'd5;

  ///////////////////////////////////////////
  // Traps
  ///////////////////////////////////////////
  assign IllegalInstr = Illegal | (Fp & ~FsOn) | (Csr & ~CsrLegal) | (Cmo & ~CmoOK) | (Sys & ~(Ecall | Ebreak | Mret | Sret | Vma | FenceInval | WfiInstr)) |
                        (WfiInstr & WfiLimit & Timeout);
  assign Early    = FetchFault | (IllegalInstr & ~(WfiInstr & ~Illegal)) | Ecall | Ebreak;
  assign Trap     = TakeInt | FetchFault | IllegalInstr | Ecall | Ebreak | DataFault;
  assign Ret      = (Mret | Sret) & ~Trap;
  assign CsrWrite = Csr & WriteReq & ~Trap;
  assign PbmtOn   = CsrWrite & Adr == 12'h30A & CsrNew[62];
  assign Code     = FetchFault ? (FetchPage ? 5'd12 : 5'd1) : IllegalInstr ? 5'd2 : Ebreak ? 5'd3 : Ecall ? {3'b010, S.Priv} : DataPage ? (Store ? 5'd15 : 5'd13) : Store ? 5'd7 : 5'd5;
  assign ToS      = S.Priv != M & (TakeInt ? S.Mideleg[IntCode[3:0]] : S.Medeleg[Code[3:0]]);
  assign Cause    = TakeInt ? {1'b1, 58'b0, IntCode} : {59'b0, Code};
  assign Tval     = TakeInt ? '0 : FetchFault ? FetchFaultAdr : IllegalInstr ? Raw : Ebreak ? PC : Ecall ? '0 : DataFaultAdr;
  assign Tvec     = ToS ? S.Stvec : S.Mtvec;
  assign NextPC   = Trap ? {Tvec[63:2], 2'b00} + ((TakeInt & Tvec[0]) ? {57'b0, IntCode, 2'b00} : 64'd0) : Ret ? (Mret ? S.Mepc : S.Sepc) : ExecNextPC;

  ///////////////////////////////////////////
  // Next state
  ///////////////////////////////////////////
  function automatic logic [63:0] LegalTvec(input logic [63:0] New);
    LegalTvec = New[0] ? {New[63:6], 6'd1} : {New[63:2], 2'b00};
  endfunction
  function automatic logic [7:0] LegalEnv(input logic [7:0] Old, New);           // CBZE, CBCFE, CBIE, FIOM; the reserved CBIE 10 keeps the old value
    LegalEnv = {New[7:6], New[5:4] == 2'b10 ? Old[5:4] : New[5:4], 3'b0, New[0]};
  endfunction
  function automatic logic [7:0] LegalCfg(input logic [7:0] Old, New);           // locked entries keep their value; NA4 is not selectable with this grain
    LegalCfg = Old[7] ? Old : {New[7], 2'b00, New[4:3] == 2'b10 ? Old[4:3] : New[4:3], New[2], New[1] & New[0], New[0]};
  endfunction

  always_comb begin
    N = S;
    if (Trap) begin
      if (ToS) begin
        {N.Scause, N.Sepc, N.Stval} = {Cause, PC, Tval};
        {N.SPP, N.SPIE, N.SIE, N.Priv} = {S.Priv[0], S.SIE, 1'b0, SUP};
      end else begin
        {N.Mcause, N.Mepc, N.Mtval} = {Cause, PC, Tval};
        {N.MPP, N.MPIE, N.MIE, N.Priv} = {S.Priv, S.MIE, 1'b0, M};
      end
    end else begin
      if (~S.Inhibit[2]) N.Instret = S.Instret + 64'd1;
      if (Mret) {N.Priv, N.MIE, N.MPIE, N.MPP, N.MPRV} = {S.MPP, S.MPIE, 1'b1, U, S.MPRV & S.MPP == M};
      if (Sret) {N.Priv, N.SIE, N.SPIE, N.SPP, N.MPRV} = {1'b0, S.SPP, S.SPIE, 1'b1, 1'b0, 1'b0};
      if (Fp) begin                                                              // FP: Sail's fflags_dirty_policy is Fflags_Dirty_Flag
        N.Fflags = S.Fflags | FpFlags;
        if (FpWritesF | FpFlags != 5'd0) N.FS = 2'b11;
      end
      if (CsrWrite)
        case (Adr)
          12'h001: {N.Fflags, N.FS} = {CsrNew[4:0], 2'b11};
          12'h002: {N.Frm, N.FS} = {CsrNew[2:0], 2'b11};
          12'h003: {N.Frm, N.Fflags, N.FS} = {CsrNew[7:0], 2'b11};
          12'h100, 12'h300: begin
            {N.MXR, N.SUM, N.FS, N.SPP, N.SPIE, N.SIE} = {CsrNew[19:18], CsrNew[14:13], CsrNew[8], CsrNew[5], CsrNew[1]};
            if (Adr[9]) begin
              {N.TSR, N.TW, N.TVM, N.MPRV, N.MPIE, N.MIE} = {CsrNew[22:20], CsrNew[17], CsrNew[7], CsrNew[3]};
              if (CsrNew[12:11] != 2'b10) N.MPP = CsrNew[12:11];
            end
          end
          12'h104: N.IE = S.IE & ~MaskS | CsrNew[11:0] & MaskS;
          // Choice: the reserved modes 2 and 3 become 0 and 1.  Sail keeps the old mode.  Vectored bases are aligned to 64 bytes.
          12'h105: N.Stvec = LegalTvec(CsrNew);
          12'h305: N.Mtvec = LegalTvec(CsrNew);
          12'h106: N.Scounteren = CsrNew[31:0];
          12'h306: N.Mcounteren = CsrNew[31:0];
          12'h10A: N.Senvcfg = {56'b0, LegalEnv(S.Senvcfg[7:0], CsrNew[7:0])};
          12'h30A: N.Menvcfg = {CsrNew[63:61], 53'b0, LegalEnv(S.Menvcfg[7:0], CsrNew[7:0])};
          12'h140: N.Sscratch = CsrNew;
          12'h340: N.Mscratch = CsrNew;
          12'h141: N.Sepc = {CsrNew[63:1], 1'b0};
          12'h341: N.Mepc = {CsrNew[63:1], 1'b0};
          // Choice: an unsupported cause is stored without bits 62:5.  Sail keeps the old value.
          12'h142: N.Scause = {CsrNew[63], 58'b0, CsrNew[4:0]};
          12'h342: N.Mcause = {CsrNew[63], 58'b0, CsrNew[4:0]};
          12'h143: N.Stval = CsrNew;
          12'h343: N.Mtval = CsrNew;
          12'h144: N.IPsw[1] = S.Mideleg[1] ? CsrNew[1] : S.IPsw[1];
          12'h344: {N.IPsw[9], N.IPsw[5], N.IPsw[1]} = {CsrNew[9], CsrNew[5] & ~S.Menvcfg[63], CsrNew[1]};
          12'h14D: N.Stimecmp = CsrNew;
          12'h180: if (CsrNew[63:60] inside {4'd0, 4'd8, 4'd9, 4'd10}) N.Satp = CsrNew;      // an unsupported mode leaves satp unchanged
          12'h302: N.Medeleg = CsrNew[15:0] & 16'hB3FE;
          12'h303: N.Mideleg = CsrNew[11:0] & SINTS;
          12'h304: N.IE = CsrNew[11:0] & 12'hAAA;
          12'h320: N.Inhibit = CsrNew[31:0] & 32'hFFFFFFFD;
          12'hB02: N.Instret = CsrNew;                                           // the write replaces the increment
          12'h3A0: for (int i = 0; i < 8; i++) N.PmpCfg[i]   = LegalCfg(S.PmpCfg[i],   CsrNew[8*i+:8]);
          12'h3A2: for (int i = 0; i < 8; i++) N.PmpCfg[i+8] = LegalCfg(S.PmpCfg[i+8], CsrNew[8*i+:8]);
          default: begin
            for (int i = 3; i < 32; i++) if (Adr == 12'h320 + 12'(i)) N.Event[i] = CsrNew;
            // pmpaddr: locked by its own entry, or by the next one if that is a locked TOR entry
            for (int i = 0; i < 16; i++)
              if (Adr == 12'h3B0 + 12'(i) & ~S.PmpCfg[i][7] & ~(i < 15 & S.PmpCfg[(i+1)%16][7] & S.PmpCfg[(i+1)%16][4:3] == 2'b01)) N.PmpAddr[i] = CsrNew[53:0];
          end
        endcase
    end
  end
endmodule
