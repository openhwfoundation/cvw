///////////////////////////////////////////
// rv32e_spec.sv
//
// Purpose: Combinational next-state function of one RV32E instruction, transcribed from the unprivileged ISA
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// Defined = 0 marks behavior this configuration leaves open because it has no traps: illegal and
// reserved encodings, x16-x31, ECALL/EBREAK, misaligned data addresses and misaligned jump targets.

module rv32e_spec (
  input  logic [31:0] Instr, PC,
  input  logic [31:0] Rs1Val, Rs2Val,  // register operands
  input  logic [31:0] LoadWord,        // aligned memory word containing the load address
  output logic        Defined,
  output logic [31:0] NextPC,
  output logic        Taken,           // NextPC is a jump or branch target
  output logic        RdWrite,         // writes a register other than x0
  output logic [4:0]  Rd,
  output logic [31:0] RdVal,
  output logic        UsesRs1, UsesRs2,
  output logic        Load, Store,
  output logic [31:0] MemAdr,
  output logic [1:0]  MemSize,
  output logic [3:0]  StoreStrb,
  output logic [31:0] StoreWord
);

  logic [6:0]  Op, F7;
  logic [2:0]  F3;
  logic [31:0] ImmI, ImmS, ImmB, ImmU, ImmJ, SrcB, LoadShift, OpResult;
  logic [4:0]  Shamt;
  logic        Legal, WritesRd, BranchTaken, Alt;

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
  assign MemAdr    = Rs1Val + (Store ? ImmS : ImmI);
  assign MemSize   = F3[1:0];
  assign LoadShift = LoadWord >> {MemAdr[1:0], 3'b000};
  assign StoreWord = Rs2Val << {MemAdr[1:0], 3'b000};
  always_comb
    case (MemSize)
      2'b00:   StoreStrb = 4'b0001 << MemAdr[1:0];
      2'b01:   StoreStrb = 4'b0011 << MemAdr[1:0];
      default: StoreStrb = 4'b1111;
    endcase

  always_comb begin
    {Legal, WritesRd, UsesRs1, UsesRs2, Load, Store, Taken} = '0;
    NextPC = PC + 32'd4;
    RdVal  = '0;
    case (Op)
      7'b0110111: begin {Legal, WritesRd} = 2'b11; RdVal = ImmU; end      // LUI
      7'b0010111: begin {Legal, WritesRd} = 2'b11; RdVal = PC + ImmU; end // AUIPC
      7'b1101111: begin                                                   // JAL
        {Legal, WritesRd, Taken} = 3'b111;
        RdVal  = PC + 32'd4;
        NextPC = PC + ImmJ;
      end
      7'b1100111: begin                                                   // JALR
        Legal = F3 == 3'b000;
        {WritesRd, UsesRs1, Taken} = 3'b111;
        RdVal  = PC + 32'd4;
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
        Legal = F7 == 7'b0000000 | (F7 == 7'b0100000 & (F3 == 3'b000 | F3 == 3'b101));
        {WritesRd, UsesRs1, UsesRs2} = 3'b111;
        RdVal = OpResult;
      end
      7'b0001111: Legal = F3 == 3'b000 & ~Instr[19] & ~Instr[11];         // FENCE: no other observer, so no effect
      default: ;
    endcase
  end

  assign RdWrite = WritesRd & Rd != 5'd0;
  assign Defined = Legal & ~(WritesRd & Rd[4]) & ~(UsesRs1 & Instr[19]) & ~(UsesRs2 & Instr[24]) &
                   NextPC[1:0] == 2'b00 &
                   ~((Load | Store) & ((MemSize == 2'b01 & MemAdr[0]) | (MemSize == 2'b10 & MemAdr[1:0] != 2'b00)));
endmodule
