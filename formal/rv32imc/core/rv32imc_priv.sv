///////////////////////////////////////////
// rv32imc_priv.sv
//
// Purpose: Privileged state and its next-state function, transcribed from the Sail model
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////


// Sail text: check_CSR, doCSR, read_CSR, write_CSR, trap_handler, MRET, try_step.
// "Choice" marks where the ISA allows several results and Wally's differs from the one Sail picks.

package rv32imc_pkg;
  typedef struct packed {
    logic [1:0]        Priv;
    logic              MIE, MPIE, MPRV, TW;
    logic [1:0]        MPP;
    logic [2:0]        IE;                  // mie: external, timer, software
    logic [31:0]       Tvec, Scratch, EPC, Tval, Cause;
    logic [6:0]        CounterEn, Inhibit;  // mcounteren, mcountinhibit
    logic [6:3][31:0]  Event;               // mhpmevent
    logic [63:0]       Instret;
  } csrs_t;
endpackage

module rv32imc_priv import rv32imc_pkg::*; (
  input  csrs_t             S,              // state before the instruction
  input  logic [31:0]       PC, Instr, Raw, Rs1Val, MemAdr, FetchFaultAdr,
  input  logic              FetchFault, Illegal, Sys, Csr, Load, Store, Misaligned, AccessFault,
  input  logic [31:0]       ExecNextPC,     // where the program continues without a trap or MRET
  input  logic [6:0][63:0]  Counters,       // present values of time and the counters; [2] is not used
  input  logic [2:0]        IP,             // interrupt inputs: external, timer, software
  input  logic              TakeInt,        // an interrupt is taken instead of the instruction
  input  logic              Timeout,        // WFI gives up waiting
  input  logic              KeepInc,        // a write to half of minstret leaves the other half counting; the ISA has 0 (known problem)
  output csrs_t             N,              // state after it
  output logic [31:0]       NextPC,
  output logic              Trap, Ret,
  output logic              IntEnabled,     // an interrupt may be taken here
  output logic              Wfi,            // the instruction is WFI
  output logic              CsrWrite,       // a legal CSR write, of CsrNew
  output logic [31:0]       CsrVal, CsrNew
);
  localparam logic [1:0] M = 2'b11, U = 2'b00;

  logic [11:0] Adr;
  logic [6:0]  Bank;
  logic [4:0]  Num;
  logic        Exists, CsrLegal, WriteReq, Ecall, Ebreak, Mret, WfiInstr, IllegalInstr;
  logic [31:0] Operand, TvecBase;
  logic [4:0]  Code, IntCode;
  logic [2:0]  Pending;
  logic [63:0] Counter;

  // CSR read: which CSRs exist, and their values
  assign Adr = Instr[31:20];
  assign {Bank, Num} = Adr;
  assign Counter = Num > 5'd6 ? '0 : Num == 5'd2 ? S.Instret : Counters[Num[2:0]];
  always_comb begin
    Exists = 1'b1;
    CsrVal = '0;
    case (Adr)
      12'h300: {CsrVal[21], CsrVal[17], CsrVal[12:11], CsrVal[7], CsrVal[3]} = {S.TW, S.MPRV, S.MPP, S.MPIE, S.MIE};
      12'h301: CsrVal = 32'h40101104;                          // misa: RV32 I M C U, read only
      12'h304: {CsrVal[11], CsrVal[7], CsrVal[3]} = S.IE;
      12'h305: CsrVal = S.Tvec;
      12'h306: CsrVal[6:0] = S.CounterEn;
      12'h30A, 12'h31A, 12'h310: ;                             // menvcfg, menvcfgh, mstatush: no field is implemented
      12'h320: CsrVal[6:0] = S.Inhibit;
      12'h340: CsrVal = S.Scratch;
      12'h341: CsrVal = S.EPC;
      12'h342: CsrVal = S.Cause;
      12'h343: CsrVal = S.Tval;
      12'h344: {CsrVal[11], CsrVal[7], CsrVal[3]} = IP;
      12'hF11: CsrVal = 32'h602;                               // mvendorid, marchid, mimpid, mhartid, mconfigptr
      12'hF12: CsrVal = 32'h24;
      12'hF13: CsrVal = 32'h100;
      12'hF14, 12'hF15: ;
      default:
        case (Bank)
          7'b0011001: begin                                    // mhpmevent3-31
            Exists = Num >= 5'd3;
            if (Num >= 5'd3 & Num <= 5'd6) CsrVal = S.Event[Num[2:0]];
          end
          7'b1011000: begin Exists = Num != 5'd1; CsrVal = Counter[31:0];  end  // mcycle, minstret, mhpmcounter3-31
          7'b1011100: begin Exists = Num != 5'd1; CsrVal = Counter[63:32]; end
          7'b1100000, 7'b1100100: begin                        // cycle, time, instret, hpmcounter3-31
            Exists = S.Priv == M | (Num <= 5'd6 & S.CounterEn[Num[2:0]]);
            CsrVal = Adr[7] ? Counter[63:32] : Counter[31:0];
          end
          default: Exists = 1'b0;
        endcase
    endcase
  end

  assign Operand  = Instr[14] ? {27'b0, Instr[19:15]} : Rs1Val;
  assign WriteReq = Instr[13:12] == 2'b01 | Instr[19:15] != 5'd0;
  assign CsrLegal = Exists & (S.Priv == M | Adr[9:8] == 2'b00) & ~(WriteReq & Adr[11:10] == 2'b11);
  assign CsrNew   = Instr[13:12] == 2'b01 ? Operand : Instr[13:12] == 2'b10 ? CsrVal | Operand : CsrVal & ~Operand;

  // SYSTEM instructions other than CSR access
  assign Ecall    = Sys & Adr == 12'h000 & Instr[19:15] == 0;
  assign Ebreak   = Sys & Adr == 12'h001 & Instr[19:15] == 0;
  assign Mret     = Sys & Adr == 12'h302 & Instr[19:15] == 0 & S.Priv == M;
  assign WfiInstr = Sys & Adr == 12'h105 & Instr[19:15] == 0;
  assign Wfi      = WfiInstr;

  // interrupts: machine ones only, taken before the instruction
  assign Pending    = IP & S.IE;
  assign IntEnabled = Pending != 0 & (S.Priv != M | S.MIE);
  assign IntCode    = Pending[2] ? 5'd11 : Pending[0] ? 5'd3 : 5'd7;

  // traps
  assign IllegalInstr = Illegal | (Csr & ~CsrLegal) | (Sys & ~(Ecall | Ebreak | Mret | WfiInstr)) | (WfiInstr & S.TW & S.Priv == U & Timeout);
  assign Trap     = TakeInt | FetchFault | IllegalInstr | Ecall | Ebreak | Misaligned | AccessFault;
  assign Ret      = Mret & ~Trap;
  assign CsrWrite = Csr & WriteReq & ~Trap;
  assign Code     = FetchFault ? 5'd1 : IllegalInstr ? 5'd2 : Ebreak ? 5'd3 : Ecall ? {3'b010, S.Priv} :
                    Misaligned ? (Store ? 5'd6 : 5'd4) : (Store ? 5'd7 : 5'd5);
  assign TvecBase = {S.Tvec[31:2], 2'b00};
  assign NextPC   = Trap ? TvecBase + ((TakeInt & S.Tvec[0]) ? {25'b0, IntCode, 2'b00} : 32'd0) : Ret ? S.EPC : ExecNextPC;

  always_comb begin
    N = S;
    if (Trap) begin
      N.Cause = TakeInt ? {27'h4000000, IntCode} : {27'b0, Code};
      N.EPC   = PC;
      N.Tval  = (TakeInt | Ecall & ~IllegalInstr) ? 32'd0 : FetchFault ? FetchFaultAdr : IllegalInstr ? Raw : Ebreak ? PC : MemAdr;
      {N.MPP, N.MPIE, N.MIE, N.Priv} = {S.Priv, S.MIE, 1'b0, M};
    end else begin
      if (~S.Inhibit[2]) N.Instret = S.Instret + 64'd1;
      if (Ret) {N.Priv, N.MIE, N.MPIE, N.MPP, N.MPRV} = {S.MPP, S.MPIE, 1'b1, U, S.MPRV & S.MPP == M};
      if (CsrWrite)
        case (Adr)
          12'h300: begin
            {N.TW, N.MPRV, N.MPIE, N.MIE} = {CsrNew[21], CsrNew[17], CsrNew[7], CsrNew[3]};
            if (CsrNew[12:11] == M | CsrNew[12:11] == U) N.MPP = CsrNew[12:11];
          end
          12'h304: N.IE = {CsrNew[11], CsrNew[7], CsrNew[3]};
          // Choice: the reserved modes 2 and 3 become 0 and 1.  Sail keeps the old mode.
          12'h305: N.Tvec = CsrNew[0] ? {CsrNew[31:6], 6'd1} : {CsrNew[31:2], 2'b00};
          12'h306: N.CounterEn = CsrNew[6:0];
          12'h320: N.Inhibit = CsrNew[6:0] & 7'h7D;
          12'h340: N.Scratch = CsrNew;
          12'h341: N.EPC = {CsrNew[31:1], 1'b0};
          // Choice: an unsupported cause is stored without bits 30:5.  Sail keeps the old value.
          12'h342: N.Cause = {CsrNew[31], 26'b0, CsrNew[4:0]};
          12'h343: N.Tval = CsrNew;
          // the write replaces the increment, unless KeepInc
          12'hB02: N.Instret = {S.Instret[63:32] + {31'b0, KeepInc & ~S.Inhibit[2] & (&S.Instret[31:0])}, CsrNew};
          12'hB82: N.Instret = {CsrNew, S.Instret[31:0] + {31'b0, KeepInc & ~S.Inhibit[2]}};
          12'h323, 12'h324, 12'h325, 12'h326: N.Event[Num[2:0]] = CsrNew;
          default: ;
        endcase
    end
  end
endmodule
