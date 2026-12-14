///////////////////////////////////////////
// issue.sv
//
// Written: September 2026
//
// Purpose: decide whether the two fetched instructions may issue together. Runs in Fetch,
//          since the PC advance depends on it.
//          A whitelist: if Slot1IssueF is low, slot 1 is refetched and runs alone, so nothing is skipped.
//          Slot 1 may hold any one-cycle ALU op, one load/store, one mul/div, a branch or jal, but no jalr or CSR.
//          Illegal encodings are left to the decoder and replayed alone.
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2021-23 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
//
// Licensed under the Solderpad Hardware License v 2.1 (the “License”); you may not use this file
// except in compliance with the License, or, at your option, the Apache License version 2.0. You
// may obtain a copy of the License at
//
// https://solderpad.org/licenses/SHL-2.1/
//
// Unless required by applicable law or agreed to in writing, any work distributed under the
// License is distributed on an “AS IS” BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND,
// either express or implied. See the License for the specific language governing permissions
// and limitations under the License.
////////////////////////////////////////////////////////////////////////////////////////////////

module issue import cvw::*;  #(parameter cvw_t P) (
  input  logic [31:0] Slot0InstrF,        // Slot 0 raw instruction (at PCF)
  input  logic [31:0] Slot1InstrF,        // Slot 1 raw instruction, already aligned to bit 0
  input  logic        Instr1ValidF,   // Slot 1 holds a complete instruction from the I$
  input  logic        BPPCSrcF,       // Branch predictor says this fetch is a taken branch or jump
  input  logic [4:0]  LoadRdD,        // Register a load or M-extension op in the bundle now in Decode writes, else x0
  output logic        Slot1IssueF,        // Both slots may issue together this cycle
  output logic        Slot1LateAF, Slot1LateBF, // Slot 1's rs1 / rs2 is slot 0's rd: its operand comes from the late ALU's bypass
  output logic        LateOK1F,         // Slot 1 is an operation the late ALU implements
  output logic        Slot1FuseF,           // The pair is fused into one indexed load, executed by slot 0
  output logic        Slot1FuseAdrF,        // The pair is fused into one add + load/store at the sum
  output logic        Slot1FuseStF          // The pair is fused into one ALU op + store of its result
);

  // Opcodes
  localparam [6:0] LUI      = 7'b0110111;
  localparam [6:0] AUIPC    = 7'b0010111;
  localparam [6:0] OP       = 7'b0110011;
  localparam [6:0] OP_IMM   = 7'b0010011;
  localparam [6:0] OP_32    = 7'b0111011;   // RV64 only: addw, subw, sllw, srlw, sraw
  localparam [6:0] OP_IMM_32= 7'b0011011;   // RV64 only: addiw, slliw, srliw, sraiw
  localparam [6:0] BRANCH   = 7'b1100011;
  localparam [6:0] JAL      = 7'b1101111;
  localparam [6:0] JALR     = 7'b1100111;
  localparam [6:0] SYSTEM   = 7'b1110011;
  localparam [6:0] MISC_MEM = 7'b0001111;
  // LOAD and STORE are still named for the access-width checks below.  The other memory opcodes --
  // the floating-point loads and stores, and the atomics -- are not listed here: instrfields reports
  // which slots occupy the load/store unit, for compressed and 32-bit instructions alike.
  localparam [6:0] LOAD     = 7'b0000011;
  localparam [6:0] STORE    = 7'b0100011;

  logic [6:0] Slot0OpF, Slot1OpF, Slot1Funct7F;
  logic [2:0] Slot1Funct3F;
  logic [4:0] Slot0RdF;                          // What slot 0 writes -- its sources do not matter, it runs first
  logic [4:0] Slot0DestF;                        // ... masked to x0 for a branch or store, whose rd field is immediate bits
  logic [4:0] Slot1RdF, Slot1Rs1F, Slot1Rs2F;          // Slot 1's register fields, whatever its length
  logic       Slot0RecognizedF, Slot1RecognizedF;    // instrfields decoded this slot's fields
  logic [1:0] Slot0MemRWF, Slot1MemRWF;              // ... and whether it uses the load/store unit
  logic       Slot0IsBranchF, Slot1IsBranchF;        // ... and whether each slot is a conditional branch
  logic       BothRecognizedF, Slot0CanPairF, Slot1CanPairF, DependencyOKF;
  logic       Slot0EarlyF;                // Slot 0 is an integer ALU operation: its result is in Slot0IEUResultM
  logic       Slot1LateOKF;               // Slot 1 is an operation the late ALU implements
  logic       SrcDepF, SameRdF;           // Slot 1 reads / overwrites slot 0's destination (SameRdF: statistics only)
  logic       Slot0IsMemF, Slot1IsMemF, OneMemOpF;
  logic       MExtF;                      // Slot 1 is a multiply/divide, which needs the one MDU
  logic       MulF;                       // ... and specifically a multiply, which the MDU can take from slot 1
  logic       DivF;                       // ... or a divide, which it can take when the divider is the MDU's
  logic       MduOKF;                     // Slot 1's multiply or divide may pair
  logic       Slot0ReadsFPF;              // Slot 0 reads floating-point registers
  logic       Slot0IsMduF, Slot1IsMduF, OneMduOpF;
  logic       Branch1OKF;                 // A conditional branch or a jal in slot 1 may pair
  logic       Slot0IsJalF, Slot1IsJalF;           // Each slot is a jal, c.j or c.jal
  logic       Slot0FuseAddF;                  // Slot 0 is add, sh1add, sh2add, sh3add, c.add or c.mv
  logic       Slot1FuseLoadF;                 // Slot 1 is a load with offset 0
  logic       Slot0AddF;                      // Slot 0 is add, addi, c.addi, c.li, c.mv or c.add (li, mv are addi)
  logic [4:0] Slot0Rs1F, Slot0Rs2F;           // Slot 0's sources, used only to foresee its load-use
  logic       Slot0UsesRs2F, Slot1UsesRs2F;   // ... rs2 is a register, not immediate bits
  logic       Slot0LateOKF;                   // Slot 0 is an operation the late ALU implements
  logic       Slot0LoadUseF, Slot1LoadUseF;   // Slot 0 / slot 1 reads the load in the bundle now in Decode
  logic       Slot0GoesLateF;                 // Slot 0 will go late to avoid that load-use stall
  logic       LateFirstOKF;                   // Pairing does not keep slot 0 from going late
  logic       Slot1FuseMemF;                  // Slot 1 is a load or store with offset 0

  assign Slot0OpF      = Slot0InstrF[6:0];
  assign Slot1OpF      = Slot1InstrF[6:0];
  assign Slot1Funct3F = Slot1InstrF[14:12];
  assign Slot1Funct7F = Slot1InstrF[31:25];

  // Register fields come from instrfields, since compressed instructions keep them elsewhere.
  instrfields #(P) fields0(.Instr(Slot0InstrF), .Rd(Slot0RdF), .Rs1(Slot0Rs1F), .Rs2(Slot0Rs2F), .MemRW(Slot0MemRWF), .IsBranch(Slot0IsBranchF), .IsJal(Slot0IsJalF), .Recognized(Slot0RecognizedF));
  instrfields #(P) fields1(.Instr(Slot1InstrF), .Rd(Slot1RdF), .Rs1(Slot1Rs1F), .Rs2(Slot1Rs2F), .MemRW(Slot1MemRWF), .IsBranch(Slot1IsBranchF), .IsJal(Slot1IsJalF), .Recognized(Slot1RecognizedF));

  // Both slots must be recognized by instrfields. An unrecognized slot costs the pair, not correctness,
  // and slot 0's opcode checks below are meaningless if it's compressed.
  assign BothRecognizedF = Slot0RecognizedF & Slot1RecognizedF;

  // Slot 0 can't pair if it's a jal/jalr, SYSTEM, or fence.i, or predicted taken (unless slot 1 is a branch or jal).
  // BPPCSrcF is the predictor's taken signal for the bundle, which drives the PC mux.
  assign Slot0CanPairF = (~BPPCSrcF | Slot1IsBranchF | Slot1IsJalF) & ~Slot0IsJalF & (Slot0OpF != JALR) &
                         (Slot0OpF != SYSTEM) & (Slot0OpF != MISC_MEM);

  // Slot 1 takes any ALU op, plus at most one load/store and one multiply/divide per bundle.
  // Multiplies always pair. Divides pair only if the core's own divider does them, not the FPU.
  // Illegal encodings aren't caught here; the decoder replays them alone.
  assign MExtF  = (Slot1Funct7F == 7'b0000001);
  assign MulF   = P.ZMMUL_SUPPORTED & MExtF & ~Slot1Funct3F[2];
  assign DivF   = P.M_SUPPORTED & ~(P.IDIV_ON_FPU & P.F_SUPPORTED) & MExtF & Slot1Funct3F[2];
  assign Slot0ReadsFPF = (&Slot0InstrF[1:0]) &
                         ((Slot0OpF == 7'b0100111) | (Slot0OpF == 7'b1010011) |       // FP store, FP arithmetic
                          (Slot0OpF[6:4] == 3'b100) & (Slot0OpF[1:0] == 2'b11));      // fmadd, fmsub, fnmsub, fnmadd
  assign MduOKF = MulF | (DivF & ~Slot0IsBranchF & ~Slot0ReadsFPF);

  // Slot 1 may hold a branch or jal if slot 0 is not a jump, divide, or FP op (and compressed is supported).
  // A jal can't follow a slot 0 branch. Two branches may share a bundle; a wrong guess is caught in Execute (Memory for a late branch).
  assign Branch1OKF = P.ZCA_SUPPORTED & ~(Slot0IsBranchF & Slot1IsJalF) & ~(Slot0IsMduF & Slot0InstrF[14]) & ~Slot0ReadsFPF;

  always_comb
    // A compressed slot 1 is admitted if instrfields recognizes it (ALU, load/store, or branch/jump).
    // Compressed branches and jumps follow the same rule as their 32-bit forms.
    if (~&Slot1InstrF[1:0]) begin
      if (Slot1IsBranchF | Slot1IsJalF) Slot1CanPairF = Branch1OKF;     // c.beqz, c.bnez, c.j, c.jal
      else                      Slot1CanPairF = Slot1RecognizedF;   // everything else instrfields decodes
    end else case (Slot1OpF)
      BRANCH, JAL: Slot1CanPairF = Branch1OKF;
      LUI, AUIPC: Slot1CanPairF = 1'b1;
      OP_IMM:     Slot1CanPairF = 1'b1;
      OP:         Slot1CanPairF = ~MExtF | MduOKF;
      OP_IMM_32:  Slot1CanPairF = (P.XLEN == 64);
      // On OP-32, funct3 001-011 with funct7 = 0000001 is reserved; mulw and the four W divides are not
      OP_32:      Slot1CanPairF = (P.XLEN == 64) & (~MExtF | (MduOKF & ((Slot1Funct3F == 3'b000) | Slot1Funct3F[2])));
      // Loads and stores pair. A faulting slot 1 access is replayed alone; a store beside a slot 0 branch is killed before Memory.
      // Funct3 is checked here, so an illegal one declines to pair
      LOAD:       case (Slot1Funct3F)
                    3'b011, 3'b110: Slot1CanPairF = (P.XLEN == 64);   // ld, lwu
                    3'b111:         Slot1CanPairF = 1'b0;             // reserved
                    default:        Slot1CanPairF = 1'b1;             // lb, lh, lw, lbu, lhu
                  endcase
      STORE:      case (Slot1Funct3F)
                    3'b000, 3'b001, 3'b010: Slot1CanPairF = 1'b1;              // sb, sh, sw
                    3'b011:                 Slot1CanPairF = (P.XLEN == 64);   // sd
                    default:                Slot1CanPairF = 1'b0;             // reserved
                  endcase
      default:    Slot1CanPairF = 1'b0;
    endcase

  // Slot 1 depends on slot 0 only through slot 0's rd. Branches and stores have no rd, so they're masked to x0;
  // lr, sc, and AMOs do write rd, so they aren't masked.
  assign Slot0DestF = (Slot0IsBranchF | (Slot0MemRWF == 2'b01)) ? 5'b0 : Slot0RdF;
  assign SrcDepF = (Slot0DestF != 5'b0) & ((Slot1Rs1F == Slot0DestF) | (Slot1Rs2F == Slot0DestF));
  assign SameRdF = (Slot0DestF != 5'b0) & (Slot1RdF == Slot0DestF);

  // Slot0EarlyF: slot 0 is an integer ALU op, so its result is ready at the start of Memory.
  // Loads, multiplies, divides, CSR reads, and FPU-to-integer moves arrive later, so they're excluded.
  always_comb
    if (~&Slot0InstrF[1:0]) Slot0EarlyF = ~|Slot0MemRWF & ~Slot0IsBranchF;
    else case (Slot0OpF)
      LUI, AUIPC, OP_IMM: Slot0EarlyF = 1'b1;
      OP_IMM_32:          Slot0EarlyF = (P.XLEN == 64);
      OP:                 Slot0EarlyF = (Slot0InstrF[31:25] != 7'b0000001);
      OP_32:              Slot0EarlyF = (P.XLEN == 64) & (Slot0InstrF[31:25] != 7'b0000001);
      default:            Slot0EarlyF = 1'b0;
    endcase

  // Checks whether slot 1 can run on the late ALU. LateOK1F lets a dependent slot 1 pair.
  lateok #(P) lateok1(.Instr(Slot1InstrF), .MemRW(Slot1MemRWF), .IsBranch(Slot1IsBranchF | Slot1IsJalF), .Recognized(Slot1RecognizedF), .LateOK(Slot1LateOKF));

  // Both slots may write one register; slot 1 wins, and a stall on the wrong one costs only time.
  // A dependent slot 1 pairs only through the late ALU (Slot0EarlyF & LateOK1F).
  assign DependencyOKF = ~SrcDepF | (Slot0EarlyF & LateOK1F) | Slot1FuseF | Slot1FuseAdrF | Slot1FuseStF;

  // Slot 0 is an add whose ALU sum is its result, for the add + memory access fusion below.
  //   compressed:  c.addi 01_000, c.li 01_010, c.mv/c.add 10_100 (rs2 != 0, else c.jr/c.jalr/c.ebreak)
  //   32-bit:      addi, add (funct3 000, add needs funct7 = 0)
  always_comb
    if (~&Slot0InstrF[1:0])
      Slot0AddF = ({Slot0InstrF[1:0], Slot0InstrF[15:13]} == 5'b01_000) |                                // c.addi
                  ({Slot0InstrF[1:0], Slot0InstrF[15:13]} == 5'b01_010) |                                // c.li
                  ({Slot0InstrF[1:0], Slot0InstrF[15:13]} == 5'b10_100) & (Slot0InstrF[6:2] != 5'b0);    // c.mv, c.add
    else
      Slot0AddF = ((Slot0OpF == OP_IMM) | (Slot0OpF == OP) & (Slot0InstrF[31:25] == 7'b0)) & (Slot0InstrF[14:12] == 3'b000);

  // Indexed-load fusion: an add whose result is only the address of the next load (which overwrites it)
  // runs as one op in slot 0. E.g. add a0,a1,a2 ; ld a0,0(a0) becomes a0 = mem[a1+a2].
  always_comb
    if (~&Slot0InstrF[1:0])
      Slot0FuseAddF = ({Slot0InstrF[1:0], Slot0InstrF[15:13]} == 5'b10_100) & (Slot0InstrF[6:2] != 5'b0);   // c.mv, c.add
    else
      Slot0FuseAddF = (Slot0OpF == OP) & ((Slot0InstrF[31:25] == 7'b0000000) & (Slot0InstrF[14:12] == 3'b000) |  // add
                                  P.ZBA_SUPPORTED & (Slot0InstrF[31:25] == 7'b0010000) &             // sh1add,
                                  ~Slot0InstrF[12] & (Slot0InstrF[14:13] != 2'b00));                     // sh2add, sh3add

  always_comb
    if (~&Slot1InstrF[1:0])
      case ({Slot1InstrF[1:0], Slot1InstrF[15:13]})
        5'b00_010: Slot1FuseLoadF = (Slot1InstrF[12:10] == 3'b0) & (Slot1InstrF[6:5] == 2'b0);                  // c.lw
        5'b00_011: Slot1FuseLoadF = (P.XLEN == 64) & (Slot1InstrF[12:10] == 3'b0) & (Slot1InstrF[6:5] == 2'b0); // c.ld
        default:   Slot1FuseLoadF = 1'b0;
      endcase
    else Slot1FuseLoadF = (Slot1OpF == LOAD) & (Slot1InstrF[31:20] == 12'b0);

  assign Slot1FuseF = P.FUSION_SUPPORTED & Slot0FuseAddF & Slot1FuseLoadF & (Slot0RdF != 5'b0) & (Slot1Rs1F == Slot0RdF) & (Slot1RdF == Slot0RdF);

  // Add + access fusion: a load or store whose address is exactly slot 0's add result is fused with it.
  // E.g. add a5,a5,s1 ; lh t2,0(a5) gives a5 = a5+s1 and t2 = mem[a5+s1]; both results are kept.
  always_comb
    if (~&Slot1InstrF[1:0])
      case ({Slot1InstrF[1:0], Slot1InstrF[15:13]})
        5'b00_010, 5'b00_110: Slot1FuseMemF = (Slot1InstrF[12:10] == 3'b0) & (Slot1InstrF[6:5] == 2'b0);                  // c.lw, c.sw
        5'b00_011, 5'b00_111: Slot1FuseMemF = (P.XLEN == 64) & (Slot1InstrF[12:10] == 3'b0) & (Slot1InstrF[6:5] == 2'b0); // c.ld, c.sd
        default:              Slot1FuseMemF = 1'b0;
      endcase
    else Slot1FuseMemF = (Slot1OpF == LOAD)  & (Slot1InstrF[31:20] == 12'b0) |
                         (Slot1OpF == STORE) & (Slot1InstrF[31:25] == 7'b0) & (Slot1InstrF[11:7] == 5'b0);

  assign Slot1FuseAdrF = P.FUSION_SUPPORTED & (Slot0AddF | Slot0FuseAddF) & Slot1FuseMemF & ~Slot1FuseF &
                         (Slot0RdF != 5'b0) & (Slot1Rs1F == Slot0RdF) & (Slot1Rs2F != Slot0RdF);

  // ALU op + store fusion: a store whose data is slot 0's result is fused with it.
  // E.g. or a2,a2,a6 ; sh a2,0(a0) writes a2 and stores that value to mem[a0] in one bundle.
  assign Slot1FuseStF = P.FUSION_SUPPORTED & Slot0EarlyF & (Slot1MemRWF == 2'b01) &
                        (Slot0RdF != 5'b0) & (Slot1Rs2F == Slot0RdF) & (Slot1Rs1F != Slot0RdF);

  // LateOK1F: slot 1 is an op the late ALU can run, so a dependent slot 1 may pair through it.
  // With LATE_ALU_SUPPORTED = 0 nothing is late, so a dependent slot 1 pairs only when fused.
  assign LateOK1F = P.LATE_ALU_SUPPORTED & Slot1LateOKF;
  assign Slot1LateAF = (Slot0DestF != 5'b0) & (Slot1Rs1F == Slot0DestF);
  assign Slot1LateBF = (Slot0DestF != 5'b0) & (Slot1Rs2F == Slot0DestF);

  // One load/store unit: at most one memory op per bundle, in either slot.
  // Slot 1 holds only integer loads and stores; slot 0 may also hold FP or atomic memory ops.
  assign Slot0IsMemF = |Slot0MemRWF;
  assign Slot1IsMemF = |Slot1MemRWF;
  assign OneMemOpF   = ~(Slot0IsMemF & Slot1IsMemF);

  // Likewise there is one multiply/divide unit, so a bundle may hold at most one MDU operation.  Only
  // 32-bit encodings are MDU operations here: c.mul is not recognized by instrfields, so a compressed
  // slot never pairs as one, and for a compressed slot 0 bits 31:25 belong to the next instruction.
  assign Slot0IsMduF = (&Slot0InstrF[1:0]) & ((Slot0OpF == OP) | (Slot0OpF == OP_32)) & (Slot0InstrF[31:25] == 7'b0000001);
  assign Slot1IsMduF = (&Slot1InstrF[1:0]) & ((Slot1OpF == OP) | (Slot1OpF == OP_32)) & MExtF;
  assign OneMduOpF   = ~(Slot0IsMduF & Slot1IsMduF);

  // Slot 0 goes late for a load-use only if slot 1 doesn't also need the late ALU (or, for a branch, a memory op).
  // E.g. bne a5,a4,L ; lbu a3,1(a0) issues alone.
  always_comb begin
    if (~&Slot0InstrF[1:0]) Slot0UsesRs2F = 1'b1;
    else case (Slot0OpF)
      OP, OP_32, BRANCH, STORE: Slot0UsesRs2F = 1'b1;
      default:                  Slot0UsesRs2F = 1'b0;
    endcase
    if (~&Slot1InstrF[1:0]) Slot1UsesRs2F = 1'b1;
    else case (Slot1OpF)
      OP, OP_32, BRANCH, STORE: Slot1UsesRs2F = 1'b1;
      default:                  Slot1UsesRs2F = 1'b0;
    endcase
  end
  lateok #(P) lateok0(.Instr(Slot0InstrF), .MemRW(Slot0MemRWF), .IsBranch(Slot0IsBranchF | Slot0IsJalF), .Recognized(Slot0RecognizedF), .LateOK(Slot0LateOKF));
  // These check whether a Fetch-stage instruction depends on the slow result in the bundle ahead.
  assign Slot0LoadUseF  = (LoadRdD != 5'b0) & ((Slot0Rs1F == LoadRdD) | Slot0UsesRs2F & (Slot0Rs2F == LoadRdD));
  assign Slot1LoadUseF  = (LoadRdD != 5'b0) & ((Slot1Rs1F == LoadRdD) | Slot1UsesRs2F & (Slot1Rs2F == LoadRdD));
  assign Slot0GoesLateF = P.LATE_ALU_SUPPORTED & Slot0LoadUseF & (Slot0IsBranchF | Slot0LateOKF);
  assign LateFirstOKF   = ~(Slot0GoesLateF & (SrcDepF | Slot1LoadUseF | Slot0IsBranchF & Slot1IsMemF)) &
                          ~(Slot1LoadUseF & ~LateOK1F);

  // With SUPERSCALAR_SUPPORTED = 0 slot 1 never issues, and every slot 1 path below is constant.
  // Slot 1 issues with slot 0 only if all of these hold:
  //   Instr1ValidF:    slot 1 holds a complete instruction in this fetch
  //   BothRecognizedF: instrfields recognizes both slots
  //   Slot0CanPairF:   slot 0 may pair (not jal/jalr, SYSTEM, fence.i, or a predicted-taken branch)
  //   Slot1CanPairF:   slot 1's type may pair
  //   DependencyOKF:   slot 1 does not read slot 0's result, or the late ALU/fusion covers it
  //   OneMemOpF:       at most one memory op in the bundle (one LSU)
  //   OneMduOpF:       at most one multiply/divide in the bundle (one MDU)
  //   LateFirstOKF:    a late slot 0 does not conflict with slot 1 (load-use, or branch before a memory op)
  assign Slot1IssueF =P.SUPERSCALAR_SUPPORTED & Instr1ValidF & BothRecognizedF & Slot0CanPairF & Slot1CanPairF &
                   DependencyOKF & OneMemOpF & OneMduOpF & LateFirstOKF;

endmodule
