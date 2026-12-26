///////////////////////////////////////////
// rv32imc_spec.sv
//
// Purpose: Combinational next-state function of one instruction, transcribed from the ISA manual
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// RV32I, M and Zca.  SYSTEM instructions are only classified here; rv32imc_priv gives their effect.

module rv32imc_spec import cvw::*; #(parameter cvw_t P) (
  input  logic [31:0] Raw,             // instruction as fetched; a compressed one is in the low half
  input  logic [31:0] PC,
  input  logic [31:0] Rs1Val, Rs2Val,  // register operands
  input  logic [31:0] LoadWord,        // aligned memory word containing the load address
  input  logic [63:0] Product,         // of Rs1Val and Rs2Val, with the signs that MulDivOp gives
  input  logic [31:0] Quotient, Remainder,
  output logic [31:0] Instr,           // after decompression
  output logic        Compressed,
  output logic        FetchFault,      // no other output below holds anything but its default then
  output logic [31:0] FetchFaultAdr,
  output logic        Illegal,         // not an instruction in any mode; likewise
  output logic        Sys, Csr,        // SYSTEM instruction with funct3 = 0, CSR access
  output logic        Misaligned, AccessFault,
  output logic [31:0] NextPC,
  output logic        Taken,           // NextPC is a jump or branch target
  output logic        RdWrite,         // writes a register other than x0
  output logic [4:0]  Rd,
  output logic [31:0] RdVal,
  output logic        UsesRs1, UsesRs2,
  output logic        Load, Store,
  output logic        MulDiv,          // M instruction, with operation MulDivOp
  output logic [2:0]  MulDivOp,
  output logic        TIM,             // the data address is in the tightly integrated memory, not on the bus
  output logic [31:0] MemAdr,
  output logic [1:0]  MemSize,
  output logic [3:0]  StoreStrb,
  output logic [31:0] StoreWord
);

  logic [6:0]  Op, F7;
  logic [2:0]  F3;
  logic [31:0] ImmI, ImmS, ImmB, ImmU, ImmJ, SrcB, LoadShift, OpResult, Link;
  logic [4:0]  Shamt;
  logic        Legal, WritesRd, BranchTaken, Alt, IllegalComp, MisalignedAdr, Mapped;

  // fetch: only the instruction memory is executable
  function automatic logic InRange(input logic [31:0] Adr, input logic [63:0] Base, Range);
    InRange = ((Adr ^ Base[31:0]) & ~Range[31:0]) == 32'b0;
  endfunction

  assign Compressed = Raw[1:0] != 2'b11;
  assign FetchFault = ~InRange(PC, P.IROM_BASE, P.IROM_RANGE) | (~Compressed & ~InRange(PC + 32'd2, P.IROM_BASE, P.IROM_RANGE));
  assign FetchFaultAdr = InRange(PC, P.IROM_BASE, P.IROM_RANGE) ? PC + 32'd2 : PC;
  decompress #(P) decompress(.InstrRawD(Raw), .InstrD(Instr), .IllegalCompInstrD(IllegalComp));

  assign Link = PC + (Compressed ? 32'd2 : 32'd4);
  assign {F7, F3, Op} = {Instr[31:25], Instr[14:12], Instr[6:0]};
  assign Rd   = Instr[11:7];
  assign ImmI = {{20{Instr[31]}}, Instr[31:20]};
  assign ImmS = {{20{Instr[31]}}, Instr[31:25], Instr[11:7]};
  assign ImmB = {{19{Instr[31]}}, Instr[31], Instr[7], Instr[30:25], Instr[11:8], 1'b0};
  assign ImmU = {Instr[31:12], 12'b0};
  assign ImmJ = {{11{Instr[31]}}, Instr[31], Instr[19:12], Instr[20], Instr[30:21], 1'b0};

  // OP and OP-IMM
  assign SrcB  = (Op == 7'b0110011) ? Rs2Val : ImmI;
  assign Shamt = SrcB[4:0];
  assign Alt   = Instr[30] & (Op == 7'b0110011 | F3 == 3'b101);
  always_comb
    case (F3)
      3'b000: OpResult = Alt ? Rs1Val - SrcB : Rs1Val + SrcB;
      3'b001: OpResult = Rs1Val << Shamt;
      3'b010: OpResult = {31'b0, $signed(Rs1Val) < $signed(SrcB)};
      3'b011: OpResult = {31'b0, Rs1Val < SrcB};
      3'b100: OpResult = Rs1Val ^ SrcB;
      3'b101: if (Alt) OpResult = $signed(Rs1Val) >>> Shamt;
              else     OpResult = Rs1Val >> Shamt;
      3'b110: OpResult = Rs1Val | SrcB;
      3'b111: OpResult = Rs1Val & SrcB;
    endcase

  always_comb
    case (F3)
      3'b000:  BranchTaken = Rs1Val == Rs2Val;
      3'b001:  BranchTaken = Rs1Val != Rs2Val;
      3'b100:  BranchTaken = $signed(Rs1Val) < $signed(Rs2Val);
      3'b101:  BranchTaken = $signed(Rs1Val) >= $signed(Rs2Val);
      3'b110:  BranchTaken = Rs1Val < Rs2Val;
      3'b111:  BranchTaken = Rs1Val >= Rs2Val;
      default: BranchTaken = 1'b0;
    endcase

  // memory
  assign MemAdr     = Rs1Val + (Store ? ImmS : ImmI);
  assign MemSize    = F3[1:0];
  assign LoadShift  = LoadWord >> {MemAdr[1:0], 3'b000};
  assign StoreWord  = Rs2Val << {MemAdr[1:0], 3'b000};
  assign MisalignedAdr = (MemSize == 2'b01 & MemAdr[0]) | (MemSize == 2'b10 & MemAdr[1:0] != 2'b00);
  always_comb
    case (MemSize)
      2'b00:   StoreStrb = 4'b0001 << MemAdr[1:0];
      2'b01:   StoreStrb = 4'b0011 << MemAdr[1:0];
      default: StoreStrb = 4'b1111;
    endcase

  // platform memory map, with the access sizes each device takes
  assign TIM    = InRange(MemAdr, P.DTIM_BASE, P.DTIM_RANGE);
  assign Mapped = TIM | InRange(MemAdr, P.CLINT_BASE, P.CLINT_RANGE) |
                  (InRange(MemAdr, P.UART_BASE, P.UART_RANGE) & MemSize == 2'b00) |
                  ((InRange(MemAdr, P.GPIO_BASE, P.GPIO_RANGE) | InRange(MemAdr, P.PLIC_BASE, P.PLIC_RANGE) |
                    InRange(MemAdr, P.SPI_BASE, P.SPI_RANGE) | InRange(MemAdr, P.PWM_BASE, P.PWM_RANGE)) & MemSize == 2'b10);

  always_comb begin
    {Legal, WritesRd, UsesRs1, UsesRs2, Load, Store, Taken, MulDiv, Sys, Csr} = '0;
    NextPC = Link;
    RdVal  = '0;
    case (Op)
      7'b0110111: begin {Legal, WritesRd} = 2'b11; RdVal = ImmU; end      // LUI
      7'b0010111: begin {Legal, WritesRd} = 2'b11; RdVal = PC + ImmU; end // AUIPC
      7'b1101111: begin                                                   // JAL
        {Legal, WritesRd, Taken} = 3'b111;
        RdVal  = Link;
        NextPC = PC + ImmJ;
      end
      7'b1100111: begin                                                   // JALR
        Legal = F3 == 3'b000;
        {WritesRd, UsesRs1, Taken} = 3'b111;
        RdVal  = Link;
        NextPC = (Rs1Val + ImmI) & ~32'd1;
      end
      7'b1100011: begin                                                   // BRANCH
        Legal = F3 != 3'b010 & F3 != 3'b011;
        {UsesRs1, UsesRs2} = 2'b11;
        Taken = BranchTaken;
        if (BranchTaken) NextPC = PC + ImmB;
      end
      7'b0000011: begin                                                   // LOAD
        Legal = F3 == 3'b000 | F3 == 3'b001 | F3 == 3'b010 | F3 == 3'b100 | F3 == 3'b101;
        {WritesRd, UsesRs1, Load} = 3'b111;
        case (F3)
          3'b000:  RdVal = {{24{LoadShift[7]}},  LoadShift[7:0]};
          3'b001:  RdVal = {{16{LoadShift[15]}}, LoadShift[15:0]};
          3'b100:  RdVal = {24'b0, LoadShift[7:0]};
          3'b101:  RdVal = {16'b0, LoadShift[15:0]};
          default: RdVal = LoadShift;
        endcase
      end
      7'b0100011: begin                                                   // STORE
        Legal = F3 == 3'b000 | F3 == 3'b001 | F3 == 3'b010;
        {UsesRs1, UsesRs2, Store} = 3'b111;
      end
      7'b0010011: begin                                                   // OP-IMM
        Legal = (F3 != 3'b001 & F3 != 3'b101) | F7 == 7'b0000000 | (F3 == 3'b101 & F7 == 7'b0100000);
        {WritesRd, UsesRs1} = 2'b11;
        RdVal = OpResult;
      end
      7'b0110011: begin                                                   // OP
        MulDiv = F7 == 7'b0000001;
        Legal  = MulDiv | F7 == 7'b0000000 | (F7 == 7'b0100000 & (F3 == 3'b000 | F3 == 3'b101));
        {WritesRd, UsesRs1, UsesRs2} = 3'b111;
        if (~MulDiv)    RdVal = OpResult;
        else case (F3)
          3'b000:         RdVal = Product[31:0];                          // MUL
          3'b001, 3'b010,
          3'b011:         RdVal = Product[63:32];                         // MULH, MULHSU, MULHU
          3'b100, 3'b101: RdVal = Quotient;                               // DIV, DIVU
          default:        RdVal = Remainder;                              // REM, REMU
        endcase
      end
      7'b0001111: Legal = F3 == 3'b000;                                   // FENCE: no other observer, so no effect
      7'b1110011: begin                                                   // SYSTEM
        Sys = F3 == 3'b000 & Rd == 5'd0;
        Csr = F3[1:0] != 2'b00;
        Legal = Sys | Csr;
        WritesRd = Csr;
        UsesRs1  = Csr & ~F3[2];
      end
      default: ;
    endcase
    if (~Legal | IllegalComp | FetchFault) begin
      {WritesRd, UsesRs1, UsesRs2, Load, Store, Taken, MulDiv, Sys, Csr} = '0;
      NextPC = Link;
    end
  end

  assign MulDivOp = F3;
  assign RdWrite = WritesRd & Rd != 5'd0;
  assign Illegal     = (~Legal | IllegalComp) & ~FetchFault;
  assign Misaligned  = (Load | Store) & MisalignedAdr;
  assign AccessFault = (Load | Store) & ~MisalignedAdr & ~Mapped;
endmodule
