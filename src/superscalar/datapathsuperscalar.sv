///////////////////////////////////////////
// datapathsuperscalar.sv
//
// Written:  David Harris David_Harris@hmc.edu, Sarah Harris Sarah.Harris@unlv.edu 9 January 2021
// Modified: Katherine Parry, Rose Thompson, Kevin Kim, James Stine, Kip Macsai-Goren, Madeleine Masser-Frye, Shreya Sanghai
//
// Purpose: Integer datapath.
//
// Documentation: RISC-V System on Chip Design
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwfoundation/cvw
//
// Copyright (C) 2021-26 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

module datapathsuperscalar import cvw::*; #(parameter cvw_t P) (
  input  logic              clk, reset,
  // Decode stage signals
  input  logic [2:0]        Slot0ImmSrcD,                 // Selects type of immediate extension
  input  logic [31:0]       Slot0InstrD,                  // Instruction in Decode stage
  input  logic [4:0]        Slot0Rs1D, Slot0Rs2D, Slot0Rs2E,        // Source registers
  input  logic [2:0]        Slot1ImmSrcD,                // Slot 1 (superscalar): immediate format
  input  logic [31:0]       Slot1InstrD,                 // Slot 1: instruction in Decode stage
  input  logic [4:0]        Slot1Rs1D, Slot1Rs2D,          // Slot 1: source registers
  input  logic [4:0]        Slot1Rs2E,                  // Slot 1: source register 2 in Execute (ALU bit-manipulation)
  input  logic [2:0]        Slot1ForwardAE, Slot1ForwardBE,  // Slot 1: forwarding selects
  input  logic              Slot1ALUSrcAE, Slot1ALUSrcBE,    // Slot 1: ALU operands
  input  logic              Slot1ALUResultSrcE,          // Slot 1: selects ALU result or immediate
  input  logic [2:0]        Slot1ALUSelectE,             // Slot 1: ALU mux select
  input  logic [2:0]        Slot1Funct3E,               // Slot 1: funct3
  input  logic [6:0]        Slot1Funct7E,               // Slot 1: funct7
  input  logic              W64_1E, UW64_1E,         // Slot 1: RV64 W-type / .uw-type
  input  logic              Slot1SubArithE,              // Slot 1: subtract or arithmetic shift
  input  logic [3:0]        Slot1BSelectE, Slot1ZBBSelectE,  // Slot 1: bit-manipulation selects
  input  logic [2:0]        Slot1BALUControlE,           // Slot 1: bit-manipulation ALU control
  input  logic              Slot1BMUActiveE,             // Slot 1: bit-manipulation instruction active
  input  logic [1:0]        Slot1CZeroE,                 // Slot 1: czero.* active
  input  logic              Slot1BranchSignedE,          // Slot 1: branch comparison is signed
  input  logic              Slot1JumpE,                  // Slot 1: jal, whose result is its link address
  input  logic [P.XLEN-1:0] Slot1PCLinkE,                // Slot 1: its link address, the PC just past it
  output logic [1:0]        Slot1FlagsE,                 // Slot 1: comparison flags ({eq, lt})
  output logic [P.XLEN-1:0] Slot1IEUAdrE,                // Slot 1: ALU sum, which is its branch or jal target
  input  logic              Slot1RegWriteW,              // Slot 1: commits a register write this cycle
  input  logic [4:0]        Slot1RdW,                    // Slot 1: destination register in Writeback
  input  logic              Slot1MemE,                   // Slot 1: holds the bundle's memory operation
  input  logic              Slot1FuseAdrE,               // ... whose address is slot 0's sum (fused add + load/store)
  input  logic              Slot1FuseStE,                // ... whose store data is slot 0's result (fused ALU op + store)
  input  logic [2:0]        Slot1ResultSrcW,             // Slot 1: selects source of its writeback value
  input  logic              Slot1MduE,                   // Slot 1: holds the bundle's multiply
  output logic [P.XLEN-1:0] MDUSrcAE, MDUSrcBE,      // Operands to the MDU, from whichever slot holds its operation
  input  logic [1:0]        Slot1LateSelAE, Slot1LateSelBE,  // Slot 1: late ALU operand source (00 own, 01 slot 0, 10 Slot0ResultW, 11 Slot1ResultW)
  input  logic              LateBrE,                 // The late ALU compares a branch's operands instead
  input  logic              LateBr1E,                // ... slot 1's branch rather than slot 0's
  input  logic              Slot0LateRawE,               // ... or computes slot 0's ALU operation instead (ieu.sv)
  output logic [2:0]        LateFlagsM,              // ... giving {eq, lt, ltu}
  // Execute stage signals
  input  logic [P.XLEN-1:0] PCE,                     // PC in Execute stage
  input  logic [P.XLEN-1:0] Slot0PCLinkE,                 // PC + 4 (of instruction in Execute stage)
  input  logic [2:0]        Funct3E,                 // Funct3 field of instruction in Execute stage
  input  logic [6:0]        Funct7E,                 // Funct7 field of instruction in Execute stage
  input  logic              StallE, FlushE,          // Stall, flush Execute stage
  input  logic [2:0]        Slot0ForwardAE, Slot0ForwardBE,    // Forward ALU operands from later stages
  input  logic              W64E, UW64E,             // W64/.uw-type instruction
  input  logic              Slot0SubArithE,               // Subtraction or arithmetic shift
  input  logic              Slot0ALUSrcAE, Slot0ALUSrcBE,      // ALU operands
  input  logic              Slot0ALUResultSrcE,           // Selects result to pass on to Memory stage
  input  logic [2:0]        Slot0ALUSelectE,              // ALU mux select signal
  input  logic              Slot0JumpE,                   // Jump (jal or jalr) instruction
  input  logic              Slot0BranchSignedE,           // Branch comparison operands are signed (if it's a branch)
  input  logic [3:0]        Slot0BSelectE,                // BMU result select (binary encoded; see bitmanipalu)
  input  logic [3:0]        Slot0ZBBSelectE,              // ZBB mux select signal
  input  logic [2:0]        Slot0BALUControlE,            // ALU Control signals for B instructions in Execute Stage
  input  logic              Slot0BMUActiveE,              // Bit manipulation instruction being executed
  input  logic [1:0]        Slot0CZeroE,                  // {czero.nez, czero.eqz} instructions active
  output logic [1:0]        Slot0FlagsE,                  // Comparison flags ({eq, lt})
  output logic [P.XLEN-1:0] Slot0IEUAdrE,                 // Address computed by ALU: slot 0's branch/jump target
  output logic [P.XLEN-1:0] LSUAdrE,                 // Address computed by ALU: memory address, from either slot
  output logic [P.XLEN-1:0] Slot0ForwardedSrcAE, Slot0ForwardedSrcBE, // ALU sources before the mux chooses between them and PCE to put in srcA/B
  // Memory stage signals
  input  logic              StallM, FlushM,          // Stall, flush Memory stage
  input  logic              FWriteIntM, FCvtIntW,    // FPU writes integer register file, FPU converts float to int
  input  logic [P.XLEN-1:0] FIntResM,                // FPU integer result
  output logic [P.XLEN-1:0] Slot0SrcAM,                   // ALU's Source A in Memory stage to privilege unit for CSR writes
  output logic [P.XLEN-1:0] WriteDataM,              // Write data in Memory stage
  input  logic [1:0]        StDataLateM,             // Store data produced too late: 10 take Slot0ResultW, 11 Slot1ResultW
  // Writeback stage signals
  input  logic              StallW, FlushW,          // Stall, flush Writeback stage
  input  logic              Slot0RegWriteW, IntDivW,      // Write register file, integer divide instruction
  input  logic              SquashSCW,               // Squash a store conditional when a conflict arose
  input  logic [2:0]        ResultSrcW,              // Select source of result to write back to register file
  input  logic [P.XLEN-1:0] FCvtIntResW,             // FPU convert fp to integer result
  input  logic [P.XLEN-1:0] ReadDataW,               // Read data from LSU
  input  logic [P.XLEN-1:0] CSRReadValW,             // CSR read result
  input  logic [P.XLEN-1:0] MDUResultW,              // MDU (Multiply/divide unit) result
  input  logic [P.XLEN-1:0] FIntDivResultW,          // FPU's integer divide result
  input  logic [4:0]        Slot0RdW                      // Destination register
);

  // Decode stage signals
  logic [P.XLEN-1:0] Slot0R1D, R2D;                       // Read data from Rs1 (RD1), Rs2 (RD2)
  logic [P.XLEN-1:0] Slot0ImmExtD;                        // Extended immediate in Decode stage
  logic [P.XLEN-1:0] Slot1R1D, Slot1R2D;                   // Slot 1: read data from Slot1Rs1D, Slot1Rs2D
  logic [P.XLEN-1:0] Slot1ImmExtD;                       // Slot 1: extended immediate in Decode stage
  logic [P.XLEN-1:0] Slot1R1E, Slot1R2E, Slot1ImmExtE;         // Slot 1: the same, in Execute
  logic [P.XLEN-1:0] Slot1ForwardedSrcAE, Slot1ForwardedSrcBE; // Slot 1: operands after forwarding
  logic [P.XLEN-1:0] Slot1SrcAE, Slot1SrcBE;                 // Slot 1: ALU inputs
  logic [P.XLEN-1:0] Slot1ALUResultE;                    // Slot 1: ALU output.  The sum, Slot1IEUAdrE, needs no bit-0
                                                     //   mask as slot 0's does: that is for jalr, and slot 1
                                                     //   only ever jumps with jal, whose target is even.
  logic [P.XLEN-1:0] Slot1AltResultE, Slot1IEUResultE;       // Slot 1: result in Execute
  logic [P.XLEN-1:0] Slot1IEUResultM;                    // Slot 1: result in Memory
  logic [P.XLEN-1:0] Slot1IEUResultW;                    // Slot 1: result in Writeback
  logic [P.XLEN-1:0] Slot1ResultW;                       // Slot 1: value written back
  logic [P.XLEN-1:0] Slot1SrcAM, Slot1SrcBM;                 // Slot 1: ALU inputs, carried to the late ALU
  logic [P.XLEN-1:0] LateSrcAM, LateSrcBM;         // Slot 1: late ALU inputs, with slot 0's result substituted
  logic [P.XLEN-1:0] Slot1LateResultM;                   // Slot 1: late ALU result
  logic [P.XLEN-1:0] Slot1ResultM;                       // Slot 1: result entering Writeback
  logic [2:0]        Slot1ALUSelectM, Slot1Funct3M;         // Slot 1: late ALU control
  logic              Slot1SubArithM, W64_1M;
  logic [1:0]        Slot1LateSelAM, Slot1LateSelBM;         // Slot 1: where the late ALU takes each operand from
  logic              Slot1LateM;                         // Slot 1 executes on the late ALU
  logic              LateBrM;                        // The late ALU compares slot 0's branch instead
  logic              Slot0LateRawM, Slot0LateM;              // The late ALU was given slot 0's ALU operation / and computes it
  logic [2:0]        LateALUSelectE, LateFunct3E;    // Late ALU control, from whichever slot uses it
  logic              LateSubArithE, LateW64E;
  logic [P.XLEN-1:0] IFResultLateM;                  // Slot 0's result entering Writeback, the late ALU's if slot 0 was late
  logic [P.XLEN-1:0] Slot1LateInAE, Slot1LateInBE;           // What the late ALU's operand registers capture
  logic [P.XLEN-1:0] Slot1LateSumM;                      // The late ALU's adder output
  logic              LateSignA, LateSignB, LateNeg;  // ... and the signs the branch flags are formed from
  // Execute stage signals
  logic [P.XLEN-1:0] Slot0R1E, R2E;                       // Source operands read from register file
  logic [P.XLEN-1:0] Slot0ImmExtE;                        // Extended immediate in Execute stage
  logic [P.XLEN-1:0] Slot0SrcAE, Slot0SrcBE;                   // ALU operands
  logic [P.XLEN-1:0] Slot0ALUResultE, Slot0AltResultE, Slot0IEUResultE; // ALU result, Alternative result (Slot0ImmExtE or PC+4), result of execution stage
  logic [P.XLEN-1:0] IEUAdrRawE;                     // ALU sum before clearing bit 0 of a jump target
  logic [P.XLEN-1:0] WriteDataE;                     // Store data of whichever slot holds the memory operation
  logic [P.XLEN-1:0] WriteDataRawM;                  // ... as forwarded in Execute
  // Memory stage signals
  logic [P.XLEN-1:0] Slot0IEUResultM;                     // Result from execution stage
  logic [P.XLEN-1:0] IFResultM;                      // Result from either IEU or single-cycle FPU op writing an integer register
  // Writeback stage signals
  logic [P.XLEN-1:0] SCResultW;                      // Store Conditional result
  logic [P.XLEN-1:0] Slot0ResultW;                        // Result to write to register file
  logic [P.XLEN-1:0] IFResultW;                      // Result from either IEU or single-cycle FPU op writing an integer register
  logic [P.XLEN-1:0] IFCvtResultW;                   // Result from IEU, single-cycle FPU op, or 2-cycle FCVT float to int
  logic [P.XLEN-1:0] MulDivResultW;                  // Multiply always comes from MDU.  Divide could come from MDU or FPU (when using fdivsqrt for integer division)

  // Decode stage
  regfilesuperscalar #(P.XLEN, P.E_SUPPORTED, P.LATCH_BASED_REGISTERFILE, P.SUPERSCALAR_SUPPORTED) regf(clk, reset, Slot0RegWriteW, Slot1RegWriteW, Slot0Rs1D, Slot0Rs2D, Slot0RdW,
    Slot1Rs1D, Slot1Rs2D, Slot1RdW, Slot0ResultW, Slot1ResultW, Slot0R1D, R2D, Slot1R1D, Slot1R2D);
  extend #(P)        ext(.InstrD(Slot0InstrD[31:7]), .ImmSrcD(Slot0ImmSrcD), .ImmExtD(Slot0ImmExtD));

  // Execute stage pipeline register and logic
  //
  // Operand capture: while Execute is held (divide), a forwarded operand's source can retire, so the
  // register file is reloaded every stall cycle. FlushE is low whenever CaptureE is high, so the two never overlap.
  logic              CaptureE;                       // Execute held while Memory advances: keep forwarded operands
  logic [P.XLEN-1:0] Slot0R1ENext, R2ENext, Slot1R1ENext, Slot1R2ENext;
  // Execute stalled, Memory advancing: forwarded operand is about to leave the forwarding path
  assign CaptureE = StallE & ~StallM;
  // Capture the forwarded A operand each stall cycle; the producer leaves the forwarding path after one cycle
  mux2  #(P.XLEN)  r1enextmux(Slot0R1D, Slot0ForwardedSrcAE, CaptureE, Slot0R1ENext);
  // Capture the forwarded B operand each stall cycle; the producer leaves the forwarding path after one cycle
  mux2  #(P.XLEN)  r2enextmux(R2D, Slot0ForwardedSrcBE, CaptureE, R2ENext);
  // Loads Slot0R1ENext on advance or capture, clears on flush, holds otherwise. Once the producer has left
  // forwarding, faemux picks Slot0R1E (its no-forward input), so Slot0ForwardedSrcAE equals Slot0R1E and this reloads its own value.
  flopenrc #(P.XLEN) R1EReg(clk, reset, FlushE, ~StallE | CaptureE, Slot0R1ENext, Slot0R1E);
  // Loads R2ENext on advance or capture, clears on flush, holds otherwise.
  flopenrc #(P.XLEN) R2EReg(clk, reset, FlushE, ~StallE | CaptureE, R2ENext, R2E);
  // Immediate is never forwarded, so it only loads on advance
  flopenrc #(P.XLEN) ImmExtEReg(clk, reset, FlushE, ~StallE, Slot0ImmExtD, Slot0ImmExtE);

  // Forwarding sources in the order each slot's select encodes them: no forward, own Writeback,
  // own Memory, other Writeback, other Memory.  The encoding is relative to the slot, so slot 1's
  // muxes below take the same four sources with the pairs swapped.
  mux5  #(P.XLEN)  faemux(Slot0R1E, Slot0ResultW, IFResultM, Slot1ResultW, Slot1IEUResultM, Slot0ForwardAE, Slot0ForwardedSrcAE);
  mux5  #(P.XLEN)  fbemux(R2E, Slot0ResultW, IFResultM, Slot1ResultW, Slot1IEUResultM, Slot0ForwardBE, Slot0ForwardedSrcBE);
  comparator #(P.XLEN) comp(Slot0ForwardedSrcAE, Slot0ForwardedSrcBE, Slot0BranchSignedE, Slot0FlagsE);
  mux2  #(P.XLEN)  srcamux(Slot0ForwardedSrcAE, PCE, Slot0ALUSrcAE, Slot0SrcAE);
  mux2  #(P.XLEN)  srcbmux(Slot0ForwardedSrcBE, Slot0ImmExtE, Slot0ALUSrcBE, Slot0SrcBE);
  alu   #(P)       alu(Slot0SrcAE, Slot0SrcBE, W64E, UW64E, Slot0SubArithE, Slot0ALUSelectE, Slot0BSelectE, Slot0ZBBSelectE, Funct3E, Funct7E, Slot0Rs2E, Slot0BALUControlE, Slot0BMUActiveE, Slot0CZeroE, Slot0ALUResultE, IEUAdrRawE);
  // jalr clears bit 0 of its target. jal targets are already even and branches don't set Slot0JumpE,
  // so masking on Slot0JumpE alone is enough, and load/store addresses keep bit 0.
  assign Slot0IEUAdrE = {IEUAdrRawE[P.XLEN-1:1], IEUAdrRawE[0] & ~Slot0JumpE};
  // Non-ALU result: return address (PC+4) for a jump (Slot0PCLinkE), otherwise the immediate (lui)
  mux2  #(P.XLEN)  altresultmux(Slot0ImmExtE, Slot0PCLinkE, Slot0JumpE, Slot0AltResultE);
  // Final Execute result: non-ALU result when ALUResultSrcE is set, otherwise the ALU result
  mux2  #(P.XLEN)  ieuresultmux(Slot0ALUResultE, Slot0AltResultE, Slot0ALUResultSrcE, Slot0IEUResultE);

  extend #(P)        ext1(.InstrD(Slot1InstrD[31:7]), .ImmSrcD(Slot1ImmSrcD), .ImmExtD(Slot1ImmExtD));   // slot 1

  // Slot 1 (superscalar) Execute stage, mirroring slot 0 above.  A conditional branch in slot 1
  // compares with its own comparator, and its target is its ALU's sum of slot 1's PC and immediate.
  mux2  #(P.XLEN)  slot1R1ENextMux(Slot1R1D, Slot1ForwardedSrcAE, CaptureE, Slot1R1ENext);   // operand capture, as for slot 0
  mux2  #(P.XLEN)  slot1R2ENextMux(Slot1R2D, Slot1ForwardedSrcBE, CaptureE, Slot1R2ENext);
  flopenrc #(P.XLEN) Slot1R1EReg(clk, reset, FlushE, ~StallE | CaptureE, Slot1R1ENext, Slot1R1E);
  flopenrc #(P.XLEN) Slot1R2EReg(clk, reset, FlushE, ~StallE | CaptureE, Slot1R2ENext, Slot1R2E);
  flopenrc #(P.XLEN) Slot1ImmExtEReg(clk, reset, FlushE, ~StallE, Slot1ImmExtD, Slot1ImmExtE);

  mux5  #(P.XLEN)  faemux1(Slot1R1E, Slot1ResultW, Slot1IEUResultM, Slot0ResultW, IFResultM, Slot1ForwardAE, Slot1ForwardedSrcAE);
  mux5  #(P.XLEN)  fbemux1(Slot1R2E, Slot1ResultW, Slot1IEUResultM, Slot0ResultW, IFResultM, Slot1ForwardBE, Slot1ForwardedSrcBE);
  comparator #(P.XLEN) comp1(Slot1ForwardedSrcAE, Slot1ForwardedSrcBE, Slot1BranchSignedE, Slot1FlagsE);
  // Slot 1 sits one instruction after slot 0, so its PC is Slot0PCLinkE (= PCE + 4, since the issue
  // rules require an uncompressed slot 0).  Using PCE here would make every paired auipc off by 4.
  mux2  #(P.XLEN)  srcamux1(Slot1ForwardedSrcAE, Slot0PCLinkE, Slot1ALUSrcAE, Slot1SrcAE);
  mux2  #(P.XLEN)  srcbmux1(Slot1ForwardedSrcBE, Slot1ImmExtE, Slot1ALUSrcBE, Slot1SrcBE);
  alu   #(P)       alu1(Slot1SrcAE, Slot1SrcBE, W64_1E, UW64_1E, Slot1SubArithE, Slot1ALUSelectE, Slot1BSelectE, Slot1ZBBSelectE,
                        Slot1Funct3E, Slot1Funct7E, Slot1Rs2E, Slot1BALUControlE, Slot1BMUActiveE, Slot1CZeroE, Slot1ALUResultE, Slot1IEUAdrE);
  // Slot 1's non-ALU result: lui writes its immediate, a jal its link (Slot1PCLinkE, one past slot 1).
  // The jal's target is Slot1IEUAdrE, which goes to the IFU.
  mux2  #(P.XLEN)  altresultmux1(Slot1ImmExtE, Slot1PCLinkE, Slot1JumpE, Slot1AltResultE);
  mux2  #(P.XLEN)  ieuresultmux1(Slot1ALUResultE, Slot1AltResultE, Slot1ALUResultSrcE, Slot1IEUResultE);

  // Slot 1 ALU result moves one stage per clock, Execute -> Memory -> Writeback
  flopenrc #(P.XLEN) Slot1IEUResultMReg(clk, reset, FlushM, ~StallM, Slot1IEUResultE, Slot1IEUResultM);
  flopenrc #(P.XLEN) Slot1IEUResultWReg(clk, reset, FlushW, ~StallW, Slot1ResultM, Slot1IEUResultW);
  // Slot 1 writeback: load (001), MDU (011), otherwise the ALU result
  always_comb
    case (Slot1ResultSrcW)
      3'b001:  Slot1ResultW = ReadDataW;
      3'b011:  Slot1ResultW = MDUResultW;
      default: Slot1ResultW = Slot1IEUResultW;
    endcase

  // LSU address: slot 1's sum when slot 1 holds the memory op (and it isn't fused), else slot 0's.
  // Separate from Slot0IEUAdrE (with no mux between), since no instruction is both a jump and a memory access.
  mux2  #(P.XLEN)  lsuadrmux(Slot0IEUAdrE, Slot1IEUAdrE, Slot1MemE & ~Slot1FuseAdrE, LSUAdrE);
  // MDU operands: slot 1's forwarded values when slot 1 holds the MDU op, otherwise slot 0's
  mux2  #(P.XLEN)  mdusrcamux(Slot0ForwardedSrcAE, Slot1ForwardedSrcAE, Slot1MduE, MDUSrcAE);
  mux2  #(P.XLEN)  mdusrcbmux(Slot0ForwardedSrcBE, Slot1ForwardedSrcBE, Slot1MduE, MDUSrcBE);
  // This mux picks the store data (WriteDataE) that Execute sends to the load/store unit.
  // 00: Slot0ForwardedSrcBE, slot 0's rs2 after forwarding. This is the data for a slot-0 store, or any case where slot 1 isn't a memory op.
  // 01: Slot1ForwardedSrcBE, slot 1's rs2 after forwarding. This is the data for a slot-1 store, where slot 1 has its own data.
  // 10 or 11: Slot0IEUResultE, slot 0's ALU result. This is the fused case, where slot 0's ALU op and slot 1's store are merged into one op, so the store writes slot 0's result.
  mux3  #(P.XLEN)  writedatamux(Slot0ForwardedSrcBE, Slot1ForwardedSrcBE, Slot0IEUResultE, {Slot1FuseStE, Slot1MemE}, WriteDataE);

  // Late ALU: recomputes one bundle op in Memory when an operand came too late to forward in Execute.
  // One per bundle: a dependent slot 1, a late branch, or a late slot 0.
  // Execute stores both operands in Memory-stage registers (lateinamux). In Memory, an operand whose
  // producer has reached Writeback is replaced by that result (latesrcamux).

  if (P.LATE_ALU_SUPPORTED) begin : lateALU
    // 00 slot 1's ALU inputs, 01 slot 0's branch operands, 10 slot 0's ALU inputs, 11 slot 1's branch operands
    mux4  #(P.XLEN)  lateinamux(Slot1SrcAE, Slot0ForwardedSrcAE, Slot0SrcAE, Slot1ForwardedSrcAE, {Slot0LateRawE | LateBr1E, LateBrE}, Slot1LateInAE);
    mux4  #(P.XLEN)  lateinbmux(Slot1SrcBE, Slot0ForwardedSrcBE, Slot0SrcBE, Slot1ForwardedSrcBE, {Slot0LateRawE | LateBr1E, LateBrE}, Slot1LateInBE);
    // This is a 2-to-1 mux that picks the control bits for the late ALU in Execute. It's 8 bits wide, and the four fields are the ALU select, funct3, sub/arith flag, and the 64-bit flag.
    mux2  #(8)       latectrlmux({Slot1ALUSelectE, Slot1Funct3E, Slot1SubArithE, W64_1E},          // slot 1's operation
                                 {Slot0ALUSelectE,  Funct3E,   Slot0SubArithE,  W64E},            // slot 0's operation
                                 Slot0LateRawE, {LateALUSelectE, LateFunct3E, LateSubArithE, LateW64E});
    flopenrc #(P.XLEN) Slot1SrcAMReg(clk, reset, FlushM, ~StallM, Slot1LateInAE, Slot1SrcAM);
    flopenrc #(P.XLEN) Slot1SrcBMReg(clk, reset, FlushM, ~StallM, Slot1LateInBE, Slot1SrcBM);
    flopenrc #(14)     Slot1LateCtrlMReg(clk, reset, FlushM, ~StallM,
                                     {LateALUSelectE, LateFunct3E, LateSubArithE, LateW64E, Slot1LateSelAE, Slot1LateSelBE, LateBrE, Slot0LateRawE},
                                     {Slot1ALUSelectM, Slot1Funct3M, Slot1SubArithM, W64_1M, Slot1LateSelAM, Slot1LateSelBM, LateBrM, Slot0LateRawM});

    // Late flags are set only when Memory actually swaps an operand. Decode can mark slot 0 late before that is known.
    // Slot 1 uses the late ALU only when no late branch or late slot 0 does.
    assign Slot0LateM = Slot0LateRawM & (|Slot1LateSelAM | |Slot1LateSelBM);
    assign Slot1LateM = ~LateBrM & ~Slot0LateRawM & (|Slot1LateSelAM | |Slot1LateSelBM);
    // decides the alu inputs for the late ALU in Memory, and can also forward from Writeback
    mux4  #(P.XLEN)  latesrcamux(Slot1SrcAM, Slot0IEUResultM, Slot0ResultW, Slot1ResultW, Slot1LateSelAM, LateSrcAM);
    mux4  #(P.XLEN)  latesrcbmux(Slot1SrcBM, Slot0IEUResultM, Slot0ResultW, Slot1ResultW, Slot1LateSelBM, LateSrcBM);
    alu   #(P)       latealu(.A(LateSrcAM), .B(LateSrcBM), .W64(W64_1M & ~LateBrM), .UW64(1'b0),
                             .SubArith(Slot1SubArithM | LateBrM),
                             .ALUSelect(Slot1ALUSelectM), .BSelect(4'b0), .ZBBSelect(4'b0), .Funct3(Slot1Funct3M),
                             .Funct7(7'b0), .Rs2E(5'b0), .BALUControl(3'b0), .BMUActive(1'b0), .CZero(2'b0),
                             .ALUResult(Slot1LateResultM), .Sum(Slot1LateSumM));

    // Branch flags from the late ALU's subtraction A - B. Equality is compared directly rather than by zero-testing
    // the difference, which would wait for the carry chain.
    assign LateSignA = LateSrcAM[P.XLEN-1];
    assign LateSignB = LateSrcBM[P.XLEN-1];
    assign LateNeg   = Slot1LateSumM[P.XLEN-1];
    assign LateFlagsM = {(LateSrcAM == LateSrcBM),
                         (LateSignA & ~LateSignB) | (~(LateSignA ^ LateSignB) & LateNeg),    // lt
                         (~LateSignA & LateSignB) | (~(LateSignA ^ LateSignB) & LateNeg)};   // ltu
    // Slot 1 is integer only (ALU, load, MDU), so its Memory result is just the ALU result, or the late ALU's
    mux2  #(P.XLEN)  lateresultmux(Slot1IEUResultM, Slot1LateResultM, Slot1LateM, Slot1ResultM);

    // Slot 0 can also get FPU results that write an integer register, so it uses IFResultM, not the ALU result alone
    mux2  #(P.XLEN)  latewbmux(IFResultM, Slot1LateResultM, Slot0LateM, IFResultLateM);
  end else begin : nolateALU
    assign LateFlagsM    = '0;
    assign Slot1ResultM      = Slot1IEUResultM;
    assign IFResultLateM = IFResultM;
  end

  // Memory stage pipeline register
  // Slot 0 values one stage behind Execute:
  //   SrcAM: operand A, sent to the privileged unit (CSR writes) and the FPU
  //   IEUResultM: ALU result, used for Memory forwarding, the late ALU, and IFResultM
  //   WriteDataRawM: store data as forwarded in Execute, fixed up by stdatalatemux
  flopenrc #(P.XLEN) SrcAMReg(clk, reset, FlushM, ~StallM, Slot0SrcAE, Slot0SrcAM);
  flopenrc #(P.XLEN) IEUResultMReg(clk, reset, FlushM, ~StallM, Slot0IEUResultE, Slot0IEUResultM);
  flopenrc #(P.XLEN) WriteDataMReg(clk, reset, FlushM, ~StallM, WriteDataE, WriteDataRawM);
  // Late store data: a store whose data came too late to forward takes it from Writeback in Memory (stdatalatemux).
  // StDataLateM 10 picks slot 0's Writeback result, 11 slot 1's; 00 and 01 use the raw data.
  mux4 #(P.XLEN) stdatalatemux(WriteDataRawM, WriteDataRawM, Slot0ResultW, Slot1ResultW, StDataLateM, WriteDataM);

  // Writeback stage pipeline register and logic
  // Late slot 0 stores the late ALU result here, not in IFResultM (that would chain two ALUs in one cycle).
  // A dependent next-bundle instruction takes Slot0ResultW in Memory, or stalls (Slot0LateStallD).
  flopenrc #(P.XLEN) IFResultWReg(clk, reset, FlushW, ~StallW, IFResultLateM, IFResultW);

  // floating point inputs: FIntResM comes from fclass, fcmp, fmv; FCvtIntResW comes from fcvt
  if (P.F_SUPPORTED) begin : fpmux
    mux2  #(P.XLEN)  resultmuxM(Slot0IEUResultM, FIntResM, FWriteIntM, IFResultM);
    mux2  #(P.XLEN)  cvtresultmuxW(IFResultW, FCvtIntResW, FCvtIntW, IFCvtResultW);
    if (P.IDIV_ON_FPU & P.F_SUPPORTED) begin
      mux2  #(P.XLEN)  divresultmuxW(MDUResultW, FIntDivResultW, IntDivW, MulDivResultW);
    end else begin
      assign MulDivResultW = MDUResultW;
    end
  end else begin : fpmux
    assign IFResultM = Slot0IEUResultM;
    assign IFCvtResultW = IFResultW;
    assign MulDivResultW = MDUResultW;
  end
  mux5  #(P.XLEN) resultmuxW(IFCvtResultW, ReadDataW, CSRReadValW, MulDivResultW, SCResultW, ResultSrcW, Slot0ResultW);

  // handle Store Conditional result if atomic extension supported
  if (P.ZALRSC_SUPPORTED) assign SCResultW = {{(P.XLEN-1){1'b0}}, SquashSCW};
  else                    assign SCResultW = '0;
endmodule
