///////////////////////////////////////////
// ieu.sv
//
// Written:  David Harris David_Harris@hmc.edu 9 January 2021
// Modified: Rose Thompson, Katherine Parry, Kevin Kim, James Stine, Ben Bracker
//
// Purpose: Integer execution unit.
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

module ieusuperscalar import cvw::*; #(parameter cvw_t P) (
  input  logic              clk, reset,
  // Decode stage signals
  input  logic [31:0]       Slot0InstrD,                           // Instruction
  input  logic [31:0]       Slot1InstrD,                          // Second instruction (superscalar slot 1), decoded but not issued
  input  logic              Slot1IssueD,                          // Slot 1 is paired with slot 0 this cycle
  input  logic              Slot1IssueM, Slot1IssueW,                 // ... and still committing in Memory / Writeback
  input  logic              Slot1LateAD, Slot1LateBD,                 // Slot 1's rs1 / rs2 field matches slot 0's rd
  input  logic              Slot1LateOKD,                         // Slot 1 is an operation the late ALU implements
  input  logic              Slot1FuseD,                           // The pair is fused into one indexed load (issue.sv)
  input  logic              Slot1FuseAdrD,                        // The pair is fused into one add + load/store at the sum (issue.sv)
  input  logic              Slot1FuseStD,                         // The pair is fused into one ALU op + store of its result (issue.sv)
  output logic              FuseM,                            // ... which is now in Memory
  input  logic              Slot1ReplayM,                         // ... and faulted: slot 0 commits as the add alone
  input  logic              PredTakenE,                       // Fetch went to slot 0's branch target (predicted taken)
  output logic              LateBrM,                          // The bundle's branch has its direction checked in Memory
  output logic              LateBr1M,                         // ... and it is slot 1's
  output logic              LateBrTakenM,                     // ... its real direction
  output logic              LateBrWrongM,                     // ... and fetch went the other way: redirect from Memory
  output logic              Slot1MemM,                            // The bundle's memory operation is slot 1's
  output logic              Slot1IllegalM,                        // Slot 1 is an illegal instruction; replay it alone
  input  logic [1:0]        STATUS_FS,                        // is FPU enabled?
  input  logic [3:0]        ENVCFG_CBE,                       // Cache block operation enables
  input  logic              IllegalIEUFPUInstrD,              // Illegal instruction
  output logic              Slot0IllegalBaseInstrD,                // Illegal base integer instruction, or illegal RV32E access to upper 16 registers
  // Execute stage signals
  input  logic [P.XLEN-1:0] PCE,                              // PC
  input  logic [P.XLEN-1:0] Slot0PCLinkE,                          // PC + 4
  output logic              Slot0PCSrcE,                           // Select next PC (between PC+4 and Slot0IEUAdrE)
  input  logic              FWriteIntE, FCvtIntE,             // FPU writes to integer register file, FPU converts float to int
  output logic [P.XLEN-1:0] Slot0IEUAdrE,                          // Branch / jump target, from slot 0
  output logic [P.XLEN-1:0] LSUAdrE,                          // Memory address, from whichever slot holds one
  output logic              Slot0IntDivE, W64E,                    // Integer divide, RV64 W-type instruction
  output logic [2:0]        Funct3E,                          // Funct3 instruction field
  output logic [P.XLEN-1:0] Slot0ForwardedSrcAE, Slot0ForwardedSrcBE,   // ALU src inputs before the mux choosing between them and PCE to put in srcA/B
  output logic [4:0]        Slot0RdE,                              // Destination register
  output logic              MDUActiveE,                       // Mul/Div instruction being executed, in either slot
  output logic [P.XLEN-1:0] MDUSrcAE, MDUSrcBE,               // MDU operands, from whichever slot holds the bundle's multiply
  output logic [2:0]        MDUFunct3E, MDUFunct3M,           // MDU operation, from that slot
  output logic              MDUW64E,                          // MDU W-type, from that slot
  output logic              MDUIntDivE,                       // MDU integer divide, from that slot
  output logic [3:0]        CMOpM,                            // 1: cbo.inval; 2: cbo.clean; 4: cbo.flush; 8: cbo.zero
  output logic              IFUPrefetchE,                     // instruction prefetch
  output logic              LSUPrefetchM,                     // data prefetch
  // Memory stage signals
  input  logic              SquashSCW,                        // Squash store conditional, from LSU
  output logic [1:0]        MemRWE,                           // Read/write control goes to LSU
  output logic [1:0]        MemRWM,                           // Read/write control goes to LSU
  output logic [1:0]        AtomicM,                          // Atomic control goes to LSU
  output logic [P.XLEN-1:0] WriteDataM,                       // Write data to LSU
  output logic [2:0]        Funct3M,                          // Funct3 of slot 0, to the FPU
  output logic [2:0]        MemFunct3M,                       // Funct3 (size and signedness) to LSU, from either slot
  output logic [P.XLEN-1:0] Slot0SrcAM,                            // ALU SrcA to Privileged unit and FPU
  output logic [4:0]        Slot0RdM,                              // Destination register
  input  logic [P.XLEN-1:0] FIntResM,                         // Integer result from FPU (fmv, fclass, fcmp)
  output logic              InvalidateICacheM, FlushDCacheM,  // Invalidate I$, flush D$
  output logic              Slot0InstrValidD, InstrValidE, InstrValidM, // Instruction is valid
  output logic              Slot0BranchD, Slot0BranchE,
  output logic              Slot0JumpD, Slot0JumpE,
  output logic              Slot1BranchD, Slot1BranchE,               // Slot 1 is a conditional branch (Slot1BranchD before the issue decision)
  output logic              Slot1JumpD, Slot1JumpE,                   // ... or a jal
  output logic              Slot1BranchM, Slot1JumpM,                 // Slot 1's branch / jal in Memory, for the HPM branch and jump counters
  output logic              Slot0BranchM, Slot0JumpM,                 // Slot 0's branch / jump in Memory; the bundle class bit cannot separate the two slots
  output logic              Slot1PCSrcE,                          // ... that resolved taken (always, for a jal)
  output logic [P.XLEN-1:0] Slot1IEUAdrE,                         // ... to this target
  input  logic [P.XLEN-1:0] Slot1PCLinkE,                         // Slot 1's link address, written by a slot 1 jal
  // Writeback stage signals
  input  logic [P.XLEN-1:0] FIntDivResultW,                   // Integer divide result from FPU (fdivsqrt)
  input  logic [P.XLEN-1:0] CSRReadValW,                      // CSR read value,
  input  logic [P.XLEN-1:0] MDUResultW,                       // multiply/divide unit result
  input  logic [P.XLEN-1:0] FCvtIntResW,                      // FPU's float to int conversion result
  input  logic              FCvtIntW,                         // FPU converts float to int
  output logic [4:0]        Slot0RdW,                              // Destination register
  input  logic [P.XLEN-1:0] ReadDataW,                        // LSU's read data
  // Hazard unit signals
  input  logic              StallD, StallE, StallM, StallW,   // Stall signals from hazard unit
  input  logic              FlushD, FlushE, FlushM, FlushW,   // Flush signals
  output logic              StructuralStallD,                 // IEU detects structural hazard in Decode stage
  output logic              Slot0LoadStallD,                       // Structural stalls for load, sent to performance counters
  output logic              StoreStallD,                      // load after store hazard
  output logic              CSRReadM, CSRWriteM, PrivilegedM, // CSR read, CSR write, is privileged instruction
  output logic              CSRWriteFenceM                    // CSR write or fence instruction needs to flush subsequent instructions
);

  logic [2:0] Slot0ImmSrcD;                                        // Select type of immediate extension
  logic [1:0] Slot0FlagsE;                                         // Comparison flags ({eq, lt})
  logic       Slot0ALUSrcAE, Slot0ALUSrcBE;                             // ALU source operands
  logic [2:0] ResultSrcW;                                     // Selects result in Writeback stage
  logic       Slot0ALUResultSrcE;                                  // Selects ALU result to pass on to Memory stage
  logic [2:0] Slot0ALUSelectE;                                     // ALU select mux signal
  logic       FWriteIntM;                                     // FPU writing to integer register file
  logic       IntDivW;                                        // Integer divide instruction
  logic [3:0] Slot0BSelectE;                                       // BMU result select (binary encoded; see bitmanipalu)
  logic [3:0] Slot0ZBBSelectE;                                     // ZBB Result Select Signal in Execute Stage
  logic [2:0] Slot0BALUControlE;                                   // ALU Control signals for B instructions in Execute Stage
  logic       Slot0SubArithE;                                      // Subtraction or arithmetic shift
  logic       UW64E;                                          // .uw-type instruction

  logic [6:0] Funct7E;

  // Forwarding signals
  logic [4:0] Slot0Rs1D, Slot0Rs2D;
  logic [4:0] Slot0Rs1E, Slot0Rs2E;                                // Source registers

  // Slot 1 (superscalar) Decode-stage outputs: the same signals the controller produces in D for slot 0.
  // Slot 1 is decoded alongside slot 0 but does not issue yet, so these are observed by the testbench only.
  logic [4:0] Slot1Rs1D, Slot1Rs2D;                                 // Slot 1 source registers
  logic [2:0] Slot1ImmSrcD;                                       // Slot 1 immediate format
  logic       Slot1IllegalBaseInstrD;                             // Slot 1 is an illegal base instruction
  logic       Slot1IllegalBaseInstrE;                             // ... carried to Execute
  logic       Slot1IllegalBaseInstrRawM;                          // ... carried to Memory, before the commit gate
  logic       Slot1InstrValidD;                                   // Slot 1 controller valid bit (not yet qualified by the IFU's Instr1ValidD)
  logic       Slot0StructuralStallD;                              // Slot 0's own structural hazards
  logic [1:0] Slot0MemRWD, Slot0MemRWM;                               // Slot 0 memory read/write in Decode / Memory
  logic       Slot1StructuralStallD;                              // Slot 1 depends on a result not ready to forward
  logic       Slot1SlowStallD;                                    // A slot 1 load, multiply or late op's result is not ready to forward yet
  logic       BundleStoreStallD;                              // The bundle's load would collide with a store on the memory's one port
  logic       Slot0RegWriteM;                                      // Slot 0 writes a register in Memory
  logic       Slot1RegWriteRawM, Slot1RegWriteRawW;                   // What slot 1's controller decoded
  logic       Slot1RegWriteM, Slot1RegWriteW;                         // ... once it is known slot 1 still commits
  logic [4:0] Slot1RdM, Slot1RdW;                                     // Slot 1 destination register in Memory / Writeback

  // Slot 1 Execute-stage signals.  Slot 1 computes a result but does not commit it yet.
  logic [4:0] Slot1Rs1E, Slot1Rs2E;                                 // Slot 1 source registers in Execute
  logic [4:0] Slot1RdE;                                           // Slot 1 destination register in Execute
  logic       Slot1RegWriteE;                                     // Slot 1 writes an integer register in Execute
  logic [2:0] Slot1ForwardAE, Slot1ForwardBE;                         // Slot 1 forwarding selects (from controller c1)
  logic       Slot1ALUSrcAE, Slot1ALUSrcBE, Slot1ALUResultSrcE;           // Slot 1 ALU operand and result selects
  logic [2:0] Slot1ALUSelectE;                                    // Slot 1 ALU operation
  logic [2:0] Slot1Funct3E;                                      // Slot 1 funct3
  logic [6:0] Slot1Funct7E;                                      // Slot 1 funct7
  logic       W64_1E, UW64_1E, Slot1SubArithE;                    // Slot 1 W-type, .uw-type, subtract/arithmetic-shift
  logic [3:0] Slot1BSelectE, Slot1ZBBSelectE;                         // Slot 1 bit-manipulation selects
  logic [2:0] Slot1BALUControlE;                                  // Slot 1 bit-manipulation ALU control
  logic       Slot1BMUActiveE;                                    // Slot 1 bit-manipulation instruction active
  logic [1:0] Slot1CZeroE;                                        // Slot 1 czero.* active
  logic [1:0] Slot1FlagsE;                                        // Slot 1 comparison flags ({eq, lt})
  logic       Slot1BranchSignedE;                                 // Slot 1 branch compares signed

  // Slot 1 late ALU.  A slot 1 that reads slot 0's result executes one stage later, in Memory, where
  // slot 0's result is already registered in Slot0IEUResultM.  See issue.sv for which pairs qualify.
  logic       Slot1LateARawE, Slot1LateBRawE;                         // issue.sv's field matches, in Execute
  logic [1:0] Slot1LateWAD, Slot1LateWBD;                             // Slot 1 operand produced too late by the bundle ahead
  logic [1:0] LateWA1RawE, LateWB1RawE;                       // ... in Execute
  logic [1:0] Slot1LateSelAE, Slot1LateSelBE;                         // Where the late ALU takes each operand from
  logic       Slot1LateE;                                         // Slot 1 executes on the late ALU
  logic       Slot0SlowResultE, Slot1SlowE;                           // Slot 0 / slot 1 in Execute has a result not ready in Memory
  logic       CaptureE;                                       // Execute held while Memory advances

  // Late branch: a slot 0 conditional branch whose operand the bundle ahead produces too late to compare
  // in Execute.  Its direction is checked by the late ALU in Memory instead of stalling it in Decode.
  logic [1:0] Slot0LateWAD, Slot0LateWBD;                             // Slot 0 operand produced too late (as Slot1LateWAD, for slot 0)
  logic       LateBrD, LateBrE;                               // Slot 0 is a late branch
  logic       LateBr1D, LateBr1E;                             // Slot 1 is a late branch
  logic       Slot0PCSrcRawE, Slot1PCSrcRawE;                 // Each controller's PCSrcE, before the late-branch override
  logic       LateBr1KeptE;                                   // ... and slot 0 did not kill it
  logic       Slot1GoLateD;                                   // Slot 1 uses the late ALU: an ALU operation or a late branch
  logic       Slot0StDataLateD, Slot1StDataLateD;             // Slot 0 / slot 1 is a store whose data is produced too late
  logic [1:0] StDataLateD, StDataLateE, StDataLateM;          // ... where Memory takes it from (Slot1LateWAD's codes)
  logic       AssumedTakenM;                                  // The direction it was given in Execute
  logic [2:0] LateBrFunct3M;                                  // ... and its comparison
  logic [2:0] LateFlagsM;                                     // {eq, lt, ltu} from the late ALU
  logic       StructuralStall0GD;                             // Slot 0's own stalls, less those a late branch avoids

  // Late slot 0: a slot 0 ALU operation whose operand the bundle ahead produces too late, run on the
  // late ALU in Memory instead of stalling it in Decode, as a late branch is.
  logic       Slot0LateOKD;                                       // Slot 0 is an operation the late ALU implements
  logic       Slot0LateD, Slot0LateRawE;                              // Slot 0 is to run late / was sent late
  logic       Slot0LateE;                                         // ... and some operand really is substituted
  logic       Slot0SlowE;                                         // Slot 0 in Execute has a result not ready in Memory
  logic       Slot0LateStallD;                                    // A late slot 0's result is not ready to forward yet

  // Slot 1 Memory/Writeback-stage signals.  The core has one load/store unit, so at most one slot of
  // a bundle may hold a memory operation; Slot1MemE/Slot1MemM say it is slot 1's and steer the LSU's inputs
  // to slot 1.  c1 pipelines its own control to M and W with the real StallM/FlushM, exactly as c does.
  logic [1:0] Slot1MemRWD, Slot1MemRWE, Slot1MemRWM, Slot1MemRWRawM;          // Slot 1 memory read/write, before and after the commit gate
  logic       Slot1MemE;                                          // The bundle's memory operation is in slot 1, in Execute
  logic [2:0] Slot1Funct3M;                                      // Slot 1 access size and signedness
  logic [2:0] Slot1ResultSrcW;                                    // Slot 1 writeback source select

  // Slot 1 multiply/divide.  The core has one multiply/divide unit, so at most one slot of a bundle may
  // hold an MDU operation; Slot1MduE/Slot1MduM say it is slot 1's and steer the MDU's inputs to slot 1.
  logic       Slot0MDUActiveE, Slot1MDUActiveE;                       // Slot 0 / slot 1 holds a multiply or divide
  logic       Slot1IntDivE;                                       // Slot 1 holds a divide
  logic       Slot1MduE, Slot1MduM;                                   // The bundle's MDU operation is slot 1's

  // Indexed-load fusion: slot 0 executes the add and the load after it as one load (issue.sv).
  logic       FuseD, FuseE;                                   // The bundle is a fused indexed load
  logic [2:0] FuseFunct3E, FuseFunct3M;                       // ... with the load's width and signedness
  logic [2:0] Mem0Funct3M;                                    // Slot 0's memory funct3: its own, or the fused load's
  logic       UnfuseW;                                        // The fused load faulted: slot 0 writes the add's sum
  logic [2:0] Slot0ResultSrcRawW;                                    // Slot 0's writeback select from the controller
  logic       FuseAdrD, Slot1FuseAdrE;                            // Fused add + load/store: the LSU takes slot 0's sum as the address
  logic       FuseStD, Slot1FuseStE;                              // Fused ALU op + store: the LSU takes slot 0's result as the store data

  logic [2:0] Slot0ForwardAE, Slot0ForwardBE;                           // Select signals for forwarding multiplexers
  logic       Slot0RegWriteW;                                      // Register will be written in Writeback stage
  logic       Slot0BranchSignedE;                                  // Branch does signed comparison on operands
  logic       Slot0BMUActiveE;                                     // Bit manipulation instruction being executed
  logic [1:0] Slot0CZeroE;                                         // {czero.nez, czero.eqz} instructions active

  controller #(P) c(
    .clk, .reset, .StallD, .FlushD, .InstrD(Slot0InstrD), .STATUS_FS, .ENVCFG_CBE, .ImmSrcD(Slot0ImmSrcD),
    .IllegalIEUFPUInstrD, .IllegalBaseInstrD(Slot0IllegalBaseInstrD),
    .StructuralStallD(Slot0StructuralStallD), .LoadStallD(Slot0LoadStallD), .StoreStallD, .Rs1D(Slot0Rs1D), .Rs2D(Slot0Rs2D), .Rs2E(Slot0Rs2E), .MemRWD(Slot0MemRWD),
    .FuseLoadD(FuseD),                                        // slot 0's add also does slot 1's load
    .SlowResultE(Slot0SlowResultE), .Rs1E(Slot0Rs1E),
    .StallE, .FlushE, .FlagsE(Slot0FlagsE), .FWriteIntE,
    .PCSrcE(Slot0PCSrcRawE), .ALUSrcAE(Slot0ALUSrcAE), .ALUSrcBE(Slot0ALUSrcBE), .ALUResultSrcE(Slot0ALUResultSrcE), .ALUSelectE(Slot0ALUSelectE),
    .Funct3E, .Funct7E, .IntDivE(Slot0IntDivE), .W64E, .UW64E, .SubArithE(Slot0SubArithE), .BranchD(Slot0BranchD), .BranchE(Slot0BranchE), .JumpD(Slot0JumpD), .JumpE(Slot0JumpE),
    .BranchSignedE(Slot0BranchSignedE), .BSelectE(Slot0BSelectE), .ZBBSelectE(Slot0ZBBSelectE), .BALUControlE(Slot0BALUControlE), .BMUActiveE(Slot0BMUActiveE), .CZeroE(Slot0CZeroE), .MDUActiveE(Slot0MDUActiveE),
    .FCvtIntE, .ForwardAE(), .ForwardBE(), .CMOpM, .IFUPrefetchE, .LSUPrefetchM,   // forwarding is computed below for both slots
    .StallM, .FlushM, .MemRWE, .MemRWM(Slot0MemRWM), .CSRReadM, .CSRWriteM, .PrivilegedM, .AtomicM, .Funct3M,
    .FlushDCacheM, .InstrValidM, .InstrValidE, .InstrValidD(Slot0InstrValidD), .FWriteIntM,
    .RegWriteM(Slot0RegWriteM),
    .StallW, .FlushW, .RegWriteW(Slot0RegWriteW), .IntDivW, .ResultSrcW(Slot0ResultSrcRawW), .CSRWriteFenceM, .InvalidateICacheM,
    .RdW(Slot0RdW), .RdE(Slot0RdE), .RdM(Slot0RdM), .RegWriteE());

  // Slot 0's redirect in Execute.  A late branch can't be compared here, so it uses the direction fetch
  // predicted (PredTakenE); Memory checks that guess (LateBrWrongM).  A taken result also kills slot 1.
  assign Slot0PCSrcE = LateBrE ? (Slot0JumpE | Slot0BranchE & PredTakenE) : Slot0PCSrcRawE;

  // Each slot can forward from either slot's Memory or Writeback result, so the select is relative to the slot:
  // 000 none, 001 own W, 010 own M, 011 other W, 100 other M. Memory before Writeback, slot 1 before slot 0; no Execute bypass between slots.
  always_comb begin
    Slot0ForwardAE = 3'b000;
    Slot0ForwardBE = 3'b000;
    if (Slot0Rs1E != 5'b0)
      if      ((Slot0Rs1E == Slot1RdM) & Slot1RegWriteM) Slot0ForwardAE = 3'b100;
      else if ((Slot0Rs1E == Slot0RdM) & Slot0RegWriteM) Slot0ForwardAE = 3'b010;
      else if ((Slot0Rs1E == Slot1RdW) & Slot1RegWriteW) Slot0ForwardAE = 3'b011;
      else if ((Slot0Rs1E == Slot0RdW) & Slot0RegWriteW) Slot0ForwardAE = 3'b001;
    if (Slot0Rs2E != 5'b0)
      if      ((Slot0Rs2E == Slot1RdM) & Slot1RegWriteM) Slot0ForwardBE = 3'b100;
      else if ((Slot0Rs2E == Slot0RdM) & Slot0RegWriteM) Slot0ForwardBE = 3'b010;
      else if ((Slot0Rs2E == Slot1RdW) & Slot1RegWriteW) Slot0ForwardBE = 3'b011;
      else if ((Slot0Rs2E == Slot0RdW) & Slot0RegWriteW) Slot0ForwardBE = 3'b001;
  end

  // Slot 1 waits, like slot 0, when a slot 0 Execute result isn't ready to forward (SlowResultE).
  // Note: we could move this between fetch and decode too, but that means more decoding done upstream fro a lazy fetch
  assign Slot1StructuralStallD = Slot0SlowResultE & ((Slot1Rs1D == Slot0RdE) | (Slot1Rs2D == Slot0RdE)) & (Slot0RdE != 5'b0);

  // Slot 1 controller (superscalar): decodes Slot1InstrD and drives slot 1's Execute, Memory, and Writeback control.
  if (P.SUPERSCALAR_SUPPORTED) begin : slot1ctrl
    controller #(P) c1(
      .clk, .reset, .StallD, .FlushD, .InstrD(Slot1InstrD), .STATUS_FS, .ENVCFG_CBE, .ImmSrcD(Slot1ImmSrcD),
      .IllegalIEUFPUInstrD(1'b0), .IllegalBaseInstrD(Slot1IllegalBaseInstrD),
      // c1's stall outputs stay open: slot 1's stall is built in ieusuperscalar, which sees both slots' registers.
      .StructuralStallD(), .LoadStallD(), .StoreStallD(),
      .SlowResultE(), .FuseLoadD(1'b0),
      .Rs1D(Slot1Rs1D), .Rs2D(Slot1Rs2D), .Rs1E(Slot1Rs1E), .Rs2E(Slot1Rs2E), .MemRWD(Slot1MemRWD),
      // An unpaired or fused slot 1 is flushed into Execute, so its control reads as zero and nothing downstream checks pairing.
      // It still counts as issued (Slot1IssueE/M/W), so minstret and the tracer see it.
      .StallE, .FlushE(FlushE | ~Slot1IssueD | FuseD), .FlagsE(Slot1FlagsE), .FWriteIntE(1'b0),
      .PCSrcE(Slot1PCSrcRawE), .ALUSrcAE(Slot1ALUSrcAE), .ALUSrcBE(Slot1ALUSrcBE), .ALUResultSrcE(Slot1ALUResultSrcE), .ALUSelectE(Slot1ALUSelectE),
      .Funct3E(Slot1Funct3E), .Funct7E(Slot1Funct7E), .IntDivE(Slot1IntDivE), .W64E(W64_1E), .UW64E(UW64_1E), .SubArithE(Slot1SubArithE),
      .BranchD(Slot1BranchD), .BranchE(Slot1BranchE), .JumpD(Slot1JumpD), .JumpE(Slot1JumpE),
      .BranchSignedE(Slot1BranchSignedE), .BSelectE(Slot1BSelectE), .ZBBSelectE(Slot1ZBBSelectE), .BALUControlE(Slot1BALUControlE),
      .BMUActiveE(Slot1BMUActiveE), .CZeroE(Slot1CZeroE), .MDUActiveE(Slot1MDUActiveE),
      .FCvtIntE(1'b0), .ForwardAE(), .ForwardBE(), .CMOpM(), .IFUPrefetchE(), .LSUPrefetchM(),
      // Open outputs (AtomicM, CSR*, PrivilegedM, CMOpM, FlushDCacheM) can't be slot 1 instructions (issue.sv).
      // A slot 1 killed by a taken branch in slot 0 is flushed in Execute into Memory, which clears Slot1RegWriteRawM.
      .StallM, .FlushM(FlushM | Slot0PCSrcE), .MemRWE(Slot1MemRWE), .MemRWM(Slot1MemRWRawM), .CSRReadM(), .CSRWriteM(), .PrivilegedM(), .AtomicM(), .Funct3M(Slot1Funct3M),
      .FlushDCacheM(), .InstrValidM(), .InstrValidE(), .InstrValidD(Slot1InstrValidD), .FWriteIntM(),
      .RegWriteM(Slot1RegWriteRawM),
      .StallW, .FlushW, .RegWriteW(Slot1RegWriteRawW), .IntDivW(), .ResultSrcW(Slot1ResultSrcW), .CSRWriteFenceM(), .InvalidateICacheM(),
      .RdW(Slot1RdW), .RdE(Slot1RdE), .RdM(Slot1RdM), .RegWriteE(Slot1RegWriteE));
    // Slot 1's forwarding, as slot 0's above.  Slot 1 is the younger slot, so within a stage its own result is tested first.
    always_comb begin
      Slot1ForwardAE = 3'b000;
      Slot1ForwardBE = 3'b000;
      if (Slot1Rs1E != 5'b0)
        if      ((Slot1Rs1E == Slot1RdM) & Slot1RegWriteRawM) Slot1ForwardAE = 3'b010;
        else if ((Slot1Rs1E == Slot0RdM) & Slot0RegWriteM)    Slot1ForwardAE = 3'b100;
        else if ((Slot1Rs1E == Slot1RdW) & Slot1RegWriteRawW) Slot1ForwardAE = 3'b001;
        else if ((Slot1Rs1E == Slot0RdW) & Slot0RegWriteW)    Slot1ForwardAE = 3'b011;
      if (Slot1Rs2E != 5'b0)
        if      ((Slot1Rs2E == Slot1RdM) & Slot1RegWriteRawM) Slot1ForwardBE = 3'b010;
        else if ((Slot1Rs2E == Slot0RdM) & Slot0RegWriteM)    Slot1ForwardBE = 3'b100;
        else if ((Slot1Rs2E == Slot1RdW) & Slot1RegWriteRawW) Slot1ForwardBE = 3'b001;
        else if ((Slot1Rs2E == Slot0RdW) & Slot0RegWriteW)    Slot1ForwardBE = 3'b011;
    end
    // A late slot 1 branch goes the way fetch went until Memory checks it, as for slot 0 above.
    assign Slot1PCSrcE = LateBr1E ? (Slot1JumpE | Slot1BranchE & PredTakenE) : Slot1PCSrcRawE;
    // Slot 1's illegal-instruction bit, carried to Memory for its replay, with c1's own flushes and stalls.
    flopenrc #(1) Slot1IllegalEReg(clk, reset, FlushE | ~Slot1IssueD | FuseD, ~StallE, Slot1IllegalBaseInstrD, Slot1IllegalBaseInstrE);
    flopenrc #(1) Slot1IllegalMReg(clk, reset, FlushM | Slot0PCSrcE, ~StallM, Slot1IllegalBaseInstrE, Slot1IllegalBaseInstrRawM);
    // Slot 1's branch and jal flags follow it into Memory so the HPM counters can count it there.
    flopenrc #(2) Slot1ClassMReg(clk, reset, FlushM, ~StallM, {Slot1BranchE, Slot1JumpE}, {Slot1BranchM, Slot1JumpM});
    flopenrc #(2) Slot0ClassMReg(clk, reset, FlushM, ~StallM, {Slot0BranchE, Slot0JumpE}, {Slot0BranchM, Slot0JumpM});
  end

  // Slot 1 can be abandoned after its Execute registers load: slot 0 took a branch, or Memory replays it.
  // Slot1RegWriteM/W gate the write port and forwarding with Slot1IssueM/W, so an abandoned slot 1 writes nothing.
  assign Slot1RegWriteM = Slot1RegWriteRawM & Slot1IssueM;
  assign Slot1RegWriteW = Slot1RegWriteRawW & Slot1IssueW;

  // A slot 1 store is gated with Slot1IssueM, so an abandoned store never writes memory.
  // Gating in Memory uses registered inputs
  assign Slot1MemRWM = Slot1MemRWRawM & {2{Slot1IssueM}};

  // Check for illegal slot1 pairing
  assign Slot1IllegalM = Slot1IllegalBaseInstrRawM & Slot1IssueM;

  // Slot 1 owns the LSU when Slot1MemE is set (at most one memory op per bundle). ~Slot0PCSrcE makes sure
  // slot0 hasn't redirected
  assign Slot1MemE = |Slot1MemRWE & ~Slot0PCSrcE;
  assign Slot1MemM = |Slot1MemRWM;

  // Decides which slot's memory operation goes to the LSU.
  if (P.SUPERSCALAR_SUPPORTED) begin : memslot
    mux2 #(2) memrwmmux(Slot0MemRWM, Slot1MemRWM, Slot1MemM, MemRWM);
    mux2 #(3) memfunct3mmux(Mem0Funct3M, Slot1Funct3M, Slot1MemM, MemFunct3M);
  end

  // Indexed-load fusion (issue.sv): the load's funct3 rides beside slot 0's (which drives the ALU) to Memory.
  // A fault replays the pair unfused: the add commits alone, then the load runs by itself and traps there.
  assign FuseD = Slot1IssueD & Slot1FuseD;
  if (P.FUSION_SUPPORTED) begin : fuseload
    flopenrc #(4) FuseEReg(clk, reset, FlushE, ~StallE, {FuseD, Slot1InstrD[14:12]}, {FuseE, FuseFunct3E});
    flopenrc #(4) FuseMReg(clk, reset, FlushM, ~StallM, {FuseE, FuseFunct3E}, {FuseM, FuseFunct3M});
    flopenrc #(1) UnfuseWReg(clk, reset, FlushW, ~StallW, FuseM & Slot1ReplayM, UnfuseW);
    mux2 #(3) resultsrcwmux(Slot0ResultSrcRawW, 3'b000, UnfuseW, ResultSrcW);   // 000: the ALU result, the add's sum
    mux2 #(3) mem0funct3mmux(Funct3M, FuseFunct3M, FuseM, Mem0Funct3M);   // the fused load's width (above)
  end else begin : nofuseload
    assign {FuseE, FuseFunct3E, FuseM, FuseFunct3M, UnfuseW} = '0;
    assign ResultSrcW  = Slot0ResultSrcRawW;
    assign Mem0Funct3M = Funct3M;
  end

  // Fetch's late flags (issue.sv) are rechecked against slot 0's rd in Decode (Slot0InstrD, decompressed),
  // then registered in Slot1LateEReg for Execute.
  logic Slot1LateADQ, Slot1LateBDQ;
  assign Slot1LateADQ = Slot1LateAD & (Slot1Rs1D == Slot0InstrD[11:7]);
  assign Slot1LateBDQ = Slot1LateBD & (Slot1Rs2D == Slot0InstrD[11:7]);
  // Fused pairs (FuseD, FuseAdrD, FuseStD) clear this register, so slot 1 is never marked late for them.
  // else it passes the late flags into execute
  flopenrc #(2) Slot1LateEReg(clk, reset, FlushE | ~Slot1IssueD | FuseD | FuseAdrD | FuseStD, ~StallE, {Slot1LateADQ, Slot1LateBDQ}, {Slot1LateARawE, Slot1LateBRawE});

  // Fused add + access: the LSU takes slot 0's sum as the address (lsuadrmux), so Slot0LateD refuses to go late.
  // Fused ALU + store: the LSU takes slot 0's result as the store data (writedatamux), with the same late refusal.
  assign FuseAdrD = Slot1IssueD & Slot1FuseAdrD;
  assign FuseStD  = Slot1IssueD & Slot1FuseStD;
  if (P.FUSION_SUPPORTED) begin : fuseadr
    flopenrc #(2) FuseAdrEReg(clk, reset, FlushE, ~StallE, {FuseAdrD, FuseStD}, {Slot1FuseAdrE, Slot1FuseStE});
  end else begin : nofuseadr
    assign {Slot1FuseAdrE, Slot1FuseStE} = '0;
  end

  // These tell the late alu where the slots come from
  // Slot 1 is in Decode, so the bundle ahead is in Execute (Slot1RdE, Slot0RdE are its destinations).
  // Slot1LateWAD/WBD give the code for slot 1's rs1/rs2: 11 = the bundle-ahead slot 1 writes that register and is slow,
  // 10 = the bundle-ahead slot 0 writes it and is slow, 00 = neither. An operand is taken from Writeback in Memory if slot 1 goes late.
  assign Slot0SlowE   = Slot0SlowResultE | Slot0LateE;
  assign Slot1SlowE   = Slot1MemRWE[1] | Slot1MDUActiveE | Slot1LateE;
  assign Slot1LateWAD = ((Slot1RdE != 5'b0) & Slot1RegWriteE & ~Slot0PCSrcE & (Slot1Rs1D == Slot1RdE)) ? {2{Slot1SlowE}} :
                    ((Slot0RdE  != 5'b0) & (Slot1Rs1D == Slot0RdE) & Slot0SlowE) ? 2'b10 : 2'b00;
  assign Slot1LateWBD = ((Slot1RdE != 5'b0) & Slot1RegWriteE & ~Slot0PCSrcE & (Slot1Rs2D == Slot1RdE)) ? {2{Slot1SlowE}} :
                    ((Slot0RdE  != 5'b0) & (Slot1Rs2D == Slot0RdE) & Slot0SlowE) ? 2'b10 : 2'b00;
  assign CaptureE = StallE & ~StallM;

  // Slot 0 is in Decode, so the bundle ahead is in Execute (Slot1RdE, Slot0RdE are its destinations).
  // Slot0LateWAD/WBD give the same codes for slot 0's rs1/rs2: 11 = the bundle-ahead slot 1 writes that register and is slow,
  // 10 = the bundle-ahead slot 0 writes it and is slow, 00 = neither. A slot 1 producer counts only if slot 0 isn't taking a branch.
  assign Slot0LateWAD = ((Slot1RdE != 5'b0) & Slot1RegWriteE & ~Slot0PCSrcE & (Slot0Rs1D == Slot1RdE)) ? {2{Slot1SlowE}} :
                    ((Slot0RdE  != 5'b0) & (Slot0Rs1D == Slot0RdE) & Slot0SlowE) ? 2'b10 : 2'b00;
  assign Slot0LateWBD = ((Slot1RdE != 5'b0) & Slot1RegWriteE & ~Slot0PCSrcE & (Slot0Rs2D == Slot1RdE)) ? {2{Slot1SlowE}} :
                    ((Slot0RdE  != 5'b0) & (Slot0Rs2D == Slot0RdE) & Slot0SlowE) ? 2'b10 : 2'b00;
  assign LateBrD  = P.LATE_ALU_SUPPORTED & (P.ZICSR_SUPPORTED | P.ZIFENCEI_SUPPORTED) & P.ZCA_SUPPORTED &
                    Slot0BranchD & (|Slot0LateWAD | |Slot0LateWBD) &
                    ~(Slot1IssueD & (|Slot1MemRWD | Slot1LateADQ | Slot1LateBDQ | |Slot1LateWAD | |Slot1LateWBD));
  flopenrc #(1) LateBrEReg(clk, reset, FlushE, ~StallE, LateBrD, LateBrE);

  // A slot 1 branch whose operand the bundle ahead produces too late goes late (LateBr1D).
  assign LateBr1D = P.LATE_ALU_SUPPORTED & (P.ZICSR_SUPPORTED | P.ZIFENCEI_SUPPORTED) & P.ZCA_SUPPORTED &
                    Slot1IssueD & Slot1BranchD & (|Slot1LateWAD | |Slot1LateWBD) &
                    ~(Slot1LateADQ & |Slot1Rs1D) & ~(Slot1LateBDQ & |Slot1Rs2D);   // x0 is never a real dependency
  flopenrc #(1) LateBr1EReg(clk, reset, FlushE, ~StallE, LateBr1D, LateBr1E);
  assign Slot1GoLateD = Slot1LateOKD | LateBr1D;

  // Late store data: Memory takes a store's data from Writeback when:
  //   - it is a store (opcode 0100011),
  //   - its data (rs2, the B operand, Slot0LateWBD) is slow from the bundle ahead,
  //   - its address (rs1, the A operand, Slot0LateWAD) is not.
  // On a capture stall (execute is stalled, mem not) the forwarded data is copied into R2E instead because the producer would have left the pipeline, so memory uses this copy
  assign Slot0StDataLateD = P.LATE_ALU_SUPPORTED & (Slot0InstrD[6:0] == 7'b0100011) & |Slot0LateWBD & ~|Slot0LateWAD;
  assign Slot1StDataLateD = P.LATE_ALU_SUPPORTED & Slot1IssueD & (Slot1InstrD[6:0] == 7'b0100011) & |Slot1LateWBD & ~|Slot1LateWAD;
  assign StDataLateD = Slot0StDataLateD ? Slot0LateWBD : Slot1StDataLateD ? Slot1LateWBD : 2'b00;
  flopenrc #(2) StDataLateEReg(clk, reset, FlushE | CaptureE, ~StallE | CaptureE, StDataLateD, StDataLateE);
  flopenrc #(2) StDataLateMReg(clk, reset, FlushM, ~StallM, StDataLateE, StDataLateM);

  // Late slot 0: an operand still loading in the bundle ahead doesn't stall slot 0 in Decode, it pushes it to the next bundle and runs late
  // Slot0LateOKD checks whether slot 0 can issue late (lateok0 on Slot0InstrD: an op the late ALU runs).
  if (P.LATE_ALU_SUPPORTED) begin : late0ok
    lateok #(P) lateok0(.Instr(Slot0InstrD), .MemRW(2'b00), .IsBranch(1'b0), .Recognized(1'b1), .LateOK(Slot0LateOKD));
  end else begin : nolate0ok
    assign Slot0LateOKD = 1'b0;
  end
  // Slot 0 goes late (Slot0LateD) when it is a late-ALU op with a slow operand and no slot 1 conflict.
  // A fused slot 0 is refused: slot 1's rs1 is its rd (Slot1LateADQ), and the LSU reads slot 0's Execute sum
  // as the address, which a late slot 0 wouldn't have in Execute.
  assign Slot0LateD = P.LATE_ALU_SUPPORTED & Slot0LateOKD & (|Slot0LateWAD | |Slot0LateWBD) &
                  ~(Slot1IssueD & (Slot1LateADQ | Slot1LateBDQ | |Slot1LateWAD | |Slot1LateWBD));
  flopenrc #(1) Slot0LateEReg(clk, reset, FlushE, ~StallE, Slot0LateD, Slot0LateRawE);

  // The late ALU's Writeback operand selects: slot 0's for a late branch or late slot 0 operation, else slot 1's.
  flopenrc #(4) Slot1LateWEReg(clk, reset, FlushE | (~Slot1IssueD & ~LateBrD & ~Slot0LateD) | CaptureE, ~StallE | CaptureE,
                           (LateBrD | Slot0LateD) ? {Slot0LateWAD, Slot0LateWBD} : ({Slot1LateWAD, Slot1LateWBD} & {4{Slot1GoLateD}}),
                           {LateWA1RawE, LateWB1RawE});

  // Picks each late ALU operand in Memory. Priority: late branch, then late slot 0, then slot 1.
  // 00: keep the Execute-stage operand (also for a PC, immediate, or lui).
  // 01: slot 0's result from this bundle, in Memory (Slot0IEUResultM), when slot 1 reads slot 0 here (Slot1LateARawE).
  // 10: slot 0's result from the bundle ahead, in Writeback (Slot0ResultW).
  // 11: slot 1's result from the bundle ahead, in Writeback (Slot1ResultW).
  assign Slot1LateSelAE = ~P.LATE_ALU_SUPPORTED ? 2'b00 :
                      (LateBrE | LateBr1E) ? LateWA1RawE :
                      Slot0LateRawE ? ((Slot0ALUSrcAE | Slot0ALUResultSrcE) ? 2'b00 : LateWA1RawE) :
                      (Slot1ALUSrcAE | Slot1ALUResultSrcE) ? 2'b00 : Slot1LateARawE ? 2'b01 : LateWA1RawE;
  assign Slot1LateSelBE = ~P.LATE_ALU_SUPPORTED ? 2'b00 :
                      (LateBrE | LateBr1E) ? LateWB1RawE :
                      Slot0LateRawE ? ((Slot0ALUSrcBE | Slot0ALUResultSrcE) ? 2'b00 : LateWB1RawE) :
                      (Slot1ALUSrcBE | Slot1ALUResultSrcE) ? 2'b00 : Slot1LateBRawE ? 2'b01 : LateWB1RawE;

  // The late ALU is really used only if an operand select is non-zero (Slot0LateE / Slot1LateE).
  assign Slot0LateE    = Slot0LateRawE & (|Slot1LateSelAE | |Slot1LateSelBE);              // slot 0 is late
  assign Slot1LateE     = ~LateBrE & ~LateBr1E & ~Slot0LateRawE & (|Slot1LateSelAE | |Slot1LateSelBE);  // slot 1 is late

  // A late slot 1 branch is dropped when slot 0 redirects, since it's on the wrong path (LateBr1KeptE).
  // LateBrMReg sends the surviving late branch to Memory with the direction fetch predicted (AssumedTakenM).
  assign LateBr1KeptE = LateBr1E & ~Slot0PCSrcE;
  flopenrc #(3) LateBrMReg(clk, reset, FlushM, ~StallM, {LateBrE | LateBr1KeptE, LateBr1KeptE, LateBr1E ? Slot1PCSrcE : Slot0PCSrcE}, {LateBrM, LateBr1M, AssumedTakenM});
  assign LateBrFunct3M = LateBr1M ? Slot1Funct3M : Funct3M;
  always_comb
    case (LateBrFunct3M)
      3'b000:  LateBrTakenM =  LateFlagsM[2];   // beq
      3'b001:  LateBrTakenM = ~LateFlagsM[2];   // bne
      3'b100:  LateBrTakenM =  LateFlagsM[1];   // blt
      3'b101:  LateBrTakenM = ~LateFlagsM[1];   // bge
      3'b110:  LateBrTakenM =  LateFlagsM[0];   // bltu
      3'b111:  LateBrTakenM = ~LateFlagsM[0];   // bgeu
      default: LateBrTakenM = 1'b0;
    endcase
  // The late branch resolved the other way from the direction fetch predicted, so fetch redirects from Memory.
  assign LateBrWrongM = LateBrM & (LateBrTakenM != AssumedTakenM);

  // The bundle's MDU op is slot 1's when Slot1MDUActiveE is set. Its funct3, W64, and divide flag replace slot 0's - Slot1MduM wins
  assign Slot1MduE = Slot1MDUActiveE;
  assign MDUActiveE = Slot0MDUActiveE | Slot1MDUActiveE;
  if (P.SUPERSCALAR_SUPPORTED) begin : mduslot
    flopenrc #(1) Slot1MduMReg(clk, reset, FlushM, ~StallM, Slot1MduE, Slot1MduM);
    mux2 #(3) mdufunct3emux(Funct3E, Slot1Funct3E, Slot1MduE, MDUFunct3E);
    mux2 #(3) mdufunct3mmux(Funct3M, Slot1Funct3M, Slot1MduM, MDUFunct3M);
    mux2 #(1) mduw64emux(W64E, W64_1E, Slot1MduE, MDUW64E);
    mux2 #(1) mduintdivemux(Slot0IntDivE, Slot1IntDivE, Slot1MduE, MDUIntDivE);
  end

  // these are checks from the previous bundle

  // Stall Decode for one cycle if it needs a slow result from slot 1 in Execute and cannot take it late
  // In the example below the adder for the address 8 + a5 is in Execute, so we need to address in execute (hence the stall)
  //   lw a5, 0(a0)     <- slot 1 of bundle A, a load, in Execute while bundle B is in Decode
  //   lw a6, 8(a5)     <- slot 0 of bundle B, needs a5 as its address, so it stalls
  assign Slot1SlowStallD = Slot1SlowE & (Slot1RdE != 5'b0) &
                       (~(LateBrD | Slot0LateD | Slot0StDataLateD) & ((Slot0Rs1D == Slot1RdE) | (Slot0Rs2D == Slot1RdE)) |
                        (Slot1IssueD & ~(Slot1GoLateD | Slot1StDataLateD) & ((Slot1Rs1D == Slot1RdE) | (Slot1Rs2D == Slot1RdE))));

  // Stall one cycle if Decode needs a late slot 0 result it cannot take late (load/store address, jalr, mul).
  // In the example below the adder for the address 12 + a4 is in Execute, so we need to address in execute (hence the stall)
  //   add a4, a4, a5   <- slot 0 of bundle A, late
  //   lw  a6, 12(a4)    <- slot 0 of bundle B, needs a4 as its address, so it stalls
  assign Slot0LateStallD = Slot0LateE & (Slot0RdE != 5'b0) &
                       (~(LateBrD | Slot0LateD | Slot0StDataLateD) & ((Slot0Rs1D == Slot0RdE) | (Slot0Rs2D == Slot0RdE)) |
                        (Slot1IssueD & ~(Slot1GoLateD | Slot1StDataLateD) & ((Slot1Rs1D == Slot0RdE) | (Slot1Rs2D == Slot0RdE))));

  // Store-then-load: a store in Execute writes memory in Memory, the cycle a load in Decode reads it in
  // Execute.  Both need the one memory port then, so the load stalls a cycle. (come back to this), timing issue?
  assign BundleStoreStallD = (Slot0MemRWD[1] | (Slot1IssueD & Slot1MemRWD[1]))   // the bundle in Decode has a load
                           & (MemRWE[0]  | Slot1MemRWE[0]);              // the bundle in Execute has a store

  // Stall one cycle when the bundle in Decode needs a result from the previous bundle that is late, and
  // the instruction that needs it (consumer) can't use the late ALU (load/store address, jalr, mul/div).
  // Slot 1 counts only if it is paired (Slot1IssueD) and not late.
  assign StructuralStall0GD = (LateBrD | Slot0LateD | Slot0StDataLateD) ? StoreStallD : Slot0StructuralStallD;
  assign StructuralStallD = StructuralStall0GD | (Slot1IssueD & ~(Slot1GoLateD | Slot1StDataLateD) & Slot1StructuralStallD) | Slot1SlowStallD | Slot0LateStallD | BundleStoreStallD;

  datapathsuperscalar #(P) dp(
    .clk, .reset, .Slot0ImmSrcD, .Slot0InstrD, .Slot0Rs1D, .Slot0Rs2D, .Slot0Rs2E, .StallE, .FlushE, .Slot0ForwardAE, .Slot0ForwardBE, .W64E, .UW64E, .Slot0SubArithE,
    .Slot1ImmSrcD, .Slot1InstrD, .Slot1Rs1D, .Slot1Rs2D, .Slot1Rs2E, .Slot1ForwardAE, .Slot1ForwardBE,                       // slot 1
    .Slot1ALUSrcAE, .Slot1ALUSrcBE, .Slot1ALUResultSrcE, .Slot1ALUSelectE, .Slot1Funct3E, .Slot1Funct7E,                  // slot 1
    .W64_1E, .UW64_1E, .Slot1SubArithE, .Slot1BSelectE, .Slot1ZBBSelectE, .Slot1BALUControlE, .Slot1BMUActiveE, .Slot1CZeroE, // slot 1
    .Slot1BranchSignedE, .Slot1FlagsE, .Slot1IEUAdrE, .Slot1JumpE, .Slot1PCLinkE, // slot 1 branch / jal
    .Slot1RegWriteW, .Slot1RdW,                                                                             // slot 1 write port
    .Slot1MemE, .Slot1FuseAdrE, .Slot1FuseStE, .Slot1ResultSrcW,                                                                         // slot 1 memory steering
    .Slot1MduE, .MDUSrcAE, .MDUSrcBE,                                                                   // slot 1 multiply steering
    .Slot1LateSelAE, .Slot1LateSelBE, .LateBrE(LateBrE | LateBr1E), .LateBr1E, .Slot0LateRawE, .LateFlagsM,                                                // late ALU
    .Funct3E, .Funct7E, .Slot0ALUSrcAE, .Slot0ALUSrcBE, .Slot0ALUResultSrcE, .Slot0ALUSelectE, .Slot0JumpE, .Slot0BranchSignedE,
    .PCE, .Slot0PCLinkE, .Slot0FlagsE, .Slot0IEUAdrE, .LSUAdrE, .Slot0ForwardedSrcAE, .Slot0ForwardedSrcBE, .Slot0BSelectE, .Slot0ZBBSelectE, .Slot0BALUControlE, .Slot0BMUActiveE, .Slot0CZeroE,
    .StallM, .FlushM, .FWriteIntM, .FIntResM, .Slot0SrcAM, .WriteDataM, .StDataLateM, .FCvtIntW,
    .StallW, .FlushW, .Slot0RegWriteW, .IntDivW, .SquashSCW, .ResultSrcW, .ReadDataW, .FCvtIntResW,
    .CSRReadValW, .MDUResultW, .FIntDivResultW, .Slot0RdW);
endmodule
