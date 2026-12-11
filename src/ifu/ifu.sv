///////////////////////////////////////////
// ifu.sv
//
// Written:  David Harris David_Harris@hmc.edu 9 January 2021
// Modified: Rose Thompson, Thomas Fleming, Jarred Allen, Kip Macsai-Goren, Shreya Sanghai, Ben Bracker, Jordan Carlin
//
// Purpose: Instruction fetch unit.
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwfoundation/cvw
//
// Copyright (C) 2021-26 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

module ifu import cvw::*; #(parameter cvw_t P) (
  input  logic                     clk, reset,
  input  logic                     StallF, StallD, StallE, StallM, StallW,
  input  logic                     FlushD, FlushE, FlushM, FlushW,
  output logic                     IFUStallF,                                // IFU stalls pipeline during a multicycle operation
  // Command from CPU
  input  logic                     InvalidateICacheM,                        // Clears all instruction cache valid bits
  input  logic                     CSRWriteFenceM,                           // CSR write or fence instruction, PCNextF = the next valid PC (typically PCE)
  input  logic                     InstrValidD, InstrValidE,
  input  logic                     BranchD, BranchE,
  input  logic                     JumpD, JumpE,
  // Bus interface
  output logic [P.PA_BITS-1:0]     IFUHADDR,                                 // Bus address from IFU to EBU
  input  logic [P.XLEN-1:0]        HRDATA,                                   // Bus read data from EBU to IFU
  input  logic                     IFUHREADY,                                // Bus ready from EBU to IFU
  output logic                     IFUHWRITE,                                // Bus write operation from IFU to EBU
  output logic [2:0]               IFUHSIZE,                                 // Bus operation size from IFU to EBU
  output logic [2:0]               IFUHBURST,                                // Bus burst from IFU to EBU
  output logic [1:0]               IFUHTRANS,                                // Bus transaction type from IFU to EBU

  output logic [P.XLEN-1:0]        PCSpillF,                                 // PCF with possible + 2 to handle spill to HPTW
  // Execute
  output logic [P.XLEN-1:0]        PCLinkE,                                  // The address following the branch instruction. (AKA Fall through address)
  input  logic                     PCSrcE,                                   // Execution stage branch is taken
  input  logic [P.XLEN-1:0]        IEUAdrE,                                  // The branch/jump target address
  input  logic [P.XLEN-1:0]        IEUAdrM,                                  // The branch/jump target address
  input  logic                     Branch1D, Branch1E,                       // Slot 1 is a conditional branch (Branch1D before the issue decision)
  input  logic                     Jump1D, Jump1E,                           // ... or a jal
  input  logic                     PCSrc1E,                                  // ... that resolved taken (always, for a jal)
  input  logic [P.XLEN-1:0]        IEUAdr1E,                                 // ... to this target
  output logic [P.XLEN-1:0]        PCLink1E,                                 // The address following slot 1: a slot 1 jal's link value
  output logic [P.XLEN-1:0]        PCE,                                      // Execution stage instruction address
  output logic                     BPWrongE,                                 // Prediction is wrong
  output logic                     BPRedirectD,                              // Decode-stage predictor redirects fetch; flush the instruction in Fetch
  output logic                     BPWrongM,                                 // Prediction is wrong
  // Mem
  output logic                     CommittedF,                               // I$ or bus memory operation started, delay interrupts
  input  logic [P.XLEN-1:0]        EPCM,                                     // Exception Program counter from privileged unit
  input  logic [P.XLEN-1:0]        TrapVectorM,                              // Trap vector, from privileged unit
  input  logic                     RetM, TrapM,                              // return instruction, or trap
  output logic [31:0]              InstrD,                                   // The decoded instruction in Decode stage
  output logic [31:0]              Instr1D,                                  // Second decoded instruction in Decode stage (superscalar slot 1)
  output logic                     Issue1D, Issue1E,                         // Slot 1 issues alongside slot 0 in Decode / Execute
  output logic                     LateA1D, LateB1D,                         // Slot 1's rs1 / rs2 is slot 0's rd (late ALU bypass)
  output logic                     LateOK1D,                                 // Slot 1 is an operation the late ALU implements
  output logic                     Fuse1D,                                   // The pair is fused into one indexed load (issue.sv)
  output logic                     FuseAdr1D,                                // The pair is fused into one add + load/store at the sum (issue.sv)
  output logic                     FuseSt1D,                                 // The pair is fused into one ALU op + store of its result (issue.sv)
  output logic                     Issue1M, Issue1W,                         // ... and in Memory / Writeback, where it commits
  input  logic                     Replay1M,                                 // Slot 1's memory operation faulted; refetch it alone
  output logic                     PredTakenE,                               // Fetch went to slot 0's predicted target
  input  logic                     LateBrM, LateBrTakenM,                    // Slot 0's branch was checked in Memory, and its direction
  input  logic                     LateBrWrongM,                             // ... which is not the way fetch went
  input  logic                     LateBr1M,                                 // ... and the branch is slot 1's
  output logic                     IllegalComp1M,                            // Slot 1 is an illegal compressed instruction; replay it
  output logic [31:0]              InstrM,                                   // The decoded instruction in Memory stage
  output logic [31:0]              InstrOrigM,                               // Original compressed or uncompressed instruction in Memory stage for Illegal Instruction XTVAL
  output logic [P.XLEN-1:0]        PCM,                                      // Memory stage instruction address
  output logic [P.XLEN-1:0]        PCSpillM,                                 // PCM, plus 2 if the instruction spilled across two fetches
  // branch predictor
  output logic [3:0]               IClassM,                                  // The valid instruction class. 1-hot encoded as {call, return, jump, branch}
  output logic                     BPDirWrongM,                              // Prediction direction is wrong
  output logic                     BTAWrongM,                                // Prediction target wrong
  output logic                     RASPredPCWrongM,                          // RAS prediction is wrong
  output logic                     IClassWrongM,                             // Class prediction is wrong
  output logic                     ICacheStallF,                             // I$ busy with multicycle operation
  // Faults
  input  logic                     IllegalBaseInstrD,                        // Illegal non-compressed instruction
  input  logic                     IllegalFPUInstrD,                         // Illegal FP instruction
  output logic                     InstrPageFaultF,                          // Instruction page fault
  output logic                     IllegalIEUFPUInstrD,                      // Illegal instruction including compressed & FP
  output logic                     InstrMisalignedFaultM,                    // Branch target not aligned to 4 bytes if no compressed allowed (2 bytes if allowed)
  // mmu management
  input  logic [1:0]               PrivilegeModeW,                           // Privilege mode in Writeback stage
  input  logic [P.XLEN-1:0]        PTE,                                      // Hardware page table walker (HPTW) writes Page table entry (PTE) to ITLB
  input  logic [2:0]               PageType,                                 // Hardware page table walker (HPTW) writes PageType to ITLB
  input  logic                     ITLBWriteF,                               // Writes PTE and PageType to ITLB
  input  logic [P.XLEN-1:0]        SATP_REGW,                                // Location of the root page table and page table configuration
  input  logic                     STATUS_MXR,                               // Status CSR: make executable page readable
  input  logic                     STATUS_SUM,                               // Status CSR: Supervisor access to user memory
  input  logic                     STATUS_MPRV,                              // Status CSR: modify machine privilege
  input  logic [1:0]               STATUS_MPP,                               // Status CSR: previous machine privilege level
  input  logic                     ENVCFG_PBMTE,                             // Page-based memory types enabled
  input  logic                     ENVCFG_ADUE,                              // HPTW A/D Update enable
  input  logic                     sfencevmaM,                               // Virtual memory address fence, invalidate TLB entries
  input  logic                     sfencevmaAllM,                            // sfence.vma with rs2=x0: flush all TLB entries including global
  output logic                     ITLBMissOrUpdateAF,                       // ITLB miss causes HPTW (hardware pagetable walker) walk or update access bit (masked while a walk fault is held)
  input  logic                     HPTWInstrAccessFaultF,                    // HPTW access fault while walking for the fetch (one-cycle pulse from the walker)
  input  logic                     HPTWInstrPageFaultF,                      // HPTW page fault while walking for the fetch (one-cycle pulse from the walker)
  output logic                     HPTWInstrAccessFaultHeldF,                // HPTW access fault for the current fetch, held until the fetch advances
  output logic                     HPTWInstrPageFaultHeldF,                  // HPTW page fault for the current fetch, held until the fetch advances
  input  var logic [7:0]           PMPCFG_ARRAY_REGW[P.PMP_ENTRIES-1:0],     // PMP configuration from privileged unit
  input  var logic [P.PA_BITS-3:0] PMPADDR_ARRAY_REGW[P.PMP_ENTRIES-1:0], // PMP address from privileged unit
  output logic                     InstrAccessFaultF,                        // Instruction access fault
  output logic                     ICacheAccess,                             // Report I$ read to performance counters
  output logic                     ICacheMiss                                // Report I$ miss to performance counters
);

  localparam [31:0]            nop = 32'h00000013;                       // instruction for NOP
  localparam                   LINELEN = P.ICACHE_SUPPORTED ? P.ICACHE_LINELENINBITS : P.XLEN;

  logic [P.XLEN-1:0]           PCNextF;                                  // Next PCF, selected from Branch predictor, Privilege, or PC+2/4
  logic [P.XLEN-1:0]           PC1NextF;                                 // Branch predictor next PCF
  logic [P.XLEN-1:0]           PC2NextF;                                 // Selected PC between branch prediction and next valid PC if CSRWriteFence
  logic [P.XLEN-1:0]           UnalignedPCNextF;                         // The next PCF, but not aligned to 2 bytes.
  logic                        InstrMisalignedFaultE;                    // Branch/jump target not aligned to 4 bytes if no compressed allowed (2 bytes if allowed)
  logic [P.XLEN-1:0]           PCPlus2or4F;                              // PCF + 2 (CompressedF) or PCF + 4 (Non-compressed)
  logic [P.XLEN-1:0]           PCSpillNextF;                             // Next PCF after possible + 2 to handle spill
  logic [P.XLEN-1:2]           PCPlus4F;                                 // PCPlus4F is always PCF + 4.  Fancy way to compute PCPlus2or4F
  logic [P.XLEN-1:0]           PCD;                                      // Decode stage instruction address
  logic [P.XLEN-1:0]           NextValidPCE;                             // The PC of the next valid instruction in the pipeline after csr write or fence
  logic [P.XLEN-1:0]           PCF;                                      // Fetch stage instruction address
  logic [P.PA_BITS-1:0]        PCPF;                                     // Physical address after address translation
  logic [P.XLEN+1:0]           PCFExt;

  localparam                   FETCHWIDTH = P.SUPERSCALAR_SUPPORTED ? 64 : 32; // Two 32-bit instruction slots per cycle for superscalar, else one
  logic [FETCHWIDTH-1:0]       IROMInstrF;                               // Instruction from the IROM (a 64-bit window when superscalar)
  logic [FETCHWIDTH-1:0]       ICacheInstrF;                             // Instruction from the I$ (two slots when superscalar)
  logic [31:0]                 InstrRawF;                                // Instruction from the IROM, I$, or bus
  logic                        CompressedF, CompressedE;                 // The fetched instruction is compressed
  logic [31:0]                 PostSpillInstrRawF;                       // Fetch instruction after merge two halves of spill
  logic [31:0]                 InstrRawD;                                // Non-decompressed instruction in the Decode stage
  logic                        IllegalIEUInstrD;                         // IEU Instruction (regular or compressed) is not good

  logic [1:0]                  IFURWF;                                   // IFU always reads: IFURWF = 10
  logic [31:0]                 InstrE;                                   // Instruction in the Execution stage
  logic [31:0]                 NextInstrD, NextInstrE;                   // Instruction into the next stage after possible stage flush

  logic                        CacheableF;                               // PMA indicates instruction address is cacheable
  logic                        SelSpillNextF;                            // In a spill, stall pipeline and gate local stallF
  logic                        SelSpillF;                                // Fetching the second half of an instruction that spills across a line
  logic                        Compressed1F;                             // Slot 1 is a 16-bit instruction
  logic [31:0]                 Instr1RawF;                               // Slot 1 raw instruction, aligned to start at bit 0
  logic                        Instr1ValidF;                             // Slot 1 holds a complete instruction from the I$ or IROM
  logic                        Issue1F;                                  // Both slots may issue together
  logic                        LateA1F, LateB1F;                         // ... and which of slot 1's operands are slot 0's result
  logic                        LateOK1F;                                 // ... and whether slot 1 could run on the late ALU
  logic                        Fuse1F, FuseAdr1F, FuseSt1F;              // ... and which fusion, if any, the pair takes
  logic                        BPPCSrcF;                                 // Branch predictor says this fetch is a taken branch or jump
  logic [31:0]                 Instr1RawD;                               // Slot 1 raw instruction in the Decode stage
  logic [P.XLEN-1:0]           Instr1PCD;                                // Slot 1 instruction address in the Decode stage
  logic                        Instr1ValidD;                             // Slot 1 in Decode holds a complete instruction
  logic                        PredTakenD;                               // Fetch went to slot 0's predicted target, in Decode
  logic                        Kill1E;                                   // Slot 1 issued but must not commit
  logic                        Commit1E;                                 // Slot 1 issued and will commit
  logic [P.XLEN-1:0]           PCNextSeqF;                               // Fall-through PC: the first instruction not executed this cycle (PCPlus2or4F, or PCF + 8 when both slots issue)
  logic [P.XLEN-1:0]           PCBundleEndF;                             // Address just past both slots of the bundle
  logic [3:0]                  RedirectSeqIncM;                          // Bytes from PCM to the Memory-stage fall-through
  logic [P.XLEN-1:0]           RedirectSeqPCM;                           // Memory-stage fall-through PC, for a late branch that goes the other way
  logic [P.XLEN-1:0]           RedirectPCM;                              // Memory stage redirect target: csr write / fence, or a slot 1 replay
  logic                        CompressedM;                              // The Memory-stage instruction is compressed
  logic                        Compressed1E, Compressed1M;               // Slot 1 is a 16-bit instruction in Execute / Memory
  logic                        IllegalCompInstr1D;                       // Slot 1 in Decode is an illegal compressed instruction
  logic              BranchBD, BranchBE, JumpBD, JumpBE, PCSrcBE;        // The bundle's control transfer, from either slot, in Decode / Execute
  logic [31:0]       InstrBD;                                            // Instruction the predictor sees for the bundle's control transfer
  logic [P.XLEN-1:0] IEUAdrBE, IEUAdrBM;                                 // Target of the bundle's control transfer, in Execute / Memory
  logic                        BusStall;                                 // Bus interface busy with multicycle operation
  logic                        IFUCacheBusStallF;                        // Either I$ or bus busy with multicycle operation
  logic                        GatedStallD;                              // StallD gated by selected next spill
  logic                        BusCommittedF;                            // Bus memory operation in flight, delay interrupts
  logic                        CacheCommittedF;                          // I$ memory operation started, delay interrupts
  logic                        SelIROM;                                  // PMA indicates instruction address is in the IROM
  logic [LINELEN-1:0]          FetchBuffer;
  logic [31:0]                 ShiftUncachedInstr;                       // Uncached fetch: one 32-bit instruction at PCSpillF (slot 1 is never valid from the bus)
  logic [FETCHWIDTH-1:0]       FetchDataF;                               // Fetch window from the IROM, I$, or bus: [31:0] is the instruction at PCSpillF
  logic                        ITLBMissF;
  logic                        InstrUpdateAF;                            // ITLB hit needs to update dirty or access bits
  logic                        IFUFaultF;                                // Fetch failed the PMA or PMP check, so it must not access the cache or bus
  logic                        ITLBMissOrUpdateRawF;                     // ITLB miss or A update needed, before masking by a held walk fault
  logic                        ITLBWalkFaultF;                           // The walk for the current fetch faulted (held or this cycle)
  logic                        InstrPageFaultRawF, InstrAccessFaultRawF; // Faults on the half of the fetch currently being translated

  assign PCFExt = {2'b00, PCSpillF};

  /////////////////////////////////////////////////////////////////////////////////////////////
  // Spill Support
  /////////////////////////////////////////////////////////////////////////////////////////////

  if (P.ZCA_SUPPORTED) begin : Spill
    logic [P.XLEN-1:0] PCIncrM;
    logic              SelSpillD, SelSpillE, SelSpillM;
    spill #(P) spill(.clk, .reset, .StallF, .FlushD, .PCF, .PCPlus4F, .PCNextF, .InstrRawF, .CacheableF,
      .SelIROMF(SelIROM | ~P.BUS_SUPPORTED), // without a bus, every fetch is from the IROM
      .InstrPageFaultF(InstrPageFaultRawF), .InstrAccessFaultF(InstrAccessFaultRawF),
      .IFUCacheBusStallF, .ITLBMissOrUpdateRawF, .PCSpillNextF, .PCSpillF, .SelSpillNextF, .SelSpillF,
      .PostSpillInstrRawF, .CompressedF);
    // A spill is taken only when the first half fetches cleanly, so a fault during a spill belongs to the
    // second half and is reported at PCM+2.
    assign InstrPageFaultF = InstrPageFaultRawF;
    assign InstrAccessFaultF = InstrAccessFaultRawF;
    flopenr #(1) SpillDReg(clk, reset, ~StallD, SelSpillF, SelSpillD);
    flopenr #(1) SpillEReg(clk, reset, ~StallE, SelSpillD, SelSpillE);
    flopenr #(1) SpillMReg(clk, reset, ~StallM, SelSpillE, SelSpillM);
    assign PCIncrM = PCM + 'd2;
    mux2 #(P.XLEN) pcspillmmux(PCM, PCIncrM, SelSpillM, PCSpillM);

  end else begin : NoSpill
    assign PCSpillNextF = PCNextF;
    assign PCSpillF = PCF;
    assign PostSpillInstrRawF = InstrRawF;
    assign {SelSpillNextF, SelSpillF, CompressedF} = '0;
    assign PCSpillM = PCM;
    assign InstrPageFaultF = InstrPageFaultRawF;
    assign InstrAccessFaultF = InstrAccessFaultRawF;
  end

  ////////////////////////////////////////////////////////////////////////////////////////////////
  // Memory management
  ////////////////////////////////////////////////////////////////////////////////////////////////

  if (P.ZICSR_SUPPORTED == 1) begin : immu
    ///////////////////////////////////////////
    // sfence.vma causes TLB flushes
    ///////////////////////////////////////////
    // sets ITLBFlush to pulse for one cycle of the sfence.vma instruction
    // In this instr we want to flush the tlb and then do a pagetable walk to update the itlb and continue the program.
    // But we're still in the stalled sfence instruction, so if itlbflushf == sfencevmaM, tlbflush would never drop and
    // the tlbwrite would never take place after the pagetable walk. by adding in ~StallMQ, we are able to drop itlbflush
    // after a cycle AND pulse it for another cycle on any further back-to-back sfences.
    logic StallMQ, TLBFlush, TLBFlushAll;
    flopr #(1) StallMReg(.clk, .reset, .d(StallM), .q(StallMQ));
    assign TLBFlush = sfencevmaM & ~StallMQ;
    assign TLBFlushAll = sfencevmaAllM & ~StallMQ;

    mmu #(.P(P), .TLB_ENTRIES(P.ITLB_ENTRIES), .IMMU(1))
    immu(.clk, .reset, .SATP_REGW, .STATUS_MXR, .STATUS_SUM, .STATUS_MPRV, .STATUS_MPP, .ENVCFG_PBMTE, .ENVCFG_ADUE,
         .PrivilegeModeW, .DisableTranslation(1'b0),
         .VAdr(PCFExt),
         .Size(3'b010),
         .PTE(PTE),
         .PageTypeWriteVal(PageType),
         .TLBWrite(ITLBWriteF),
         .TLBFlush, .TLBFlushAll,
         .PhysicalAddress(PCPF),
         .TLBMiss(ITLBMissF),
         .Cacheable(CacheableF), .Idempotent(), .SelTIM(SelIROM),
         .InstrAccessFaultF(InstrAccessFaultRawF), .LoadAccessFaultM(), .StoreAmoAccessFaultM(),
         .InstrPageFaultF(InstrPageFaultRawF), .LoadPageFaultM(), .StoreAmoPageFaultM(),
         .LoadMisalignedFaultM(), .StoreAmoMisalignedFaultM(),
         .UpdateDA(InstrUpdateAF), .CMOpM(4'b0),
         .AtomicAccessM(1'b0), .ExecuteAccessF(1'b1), .WriteAccessM(1'b0), .ReadAccessM(1'b0),
         .PMPCFG_ARRAY_REGW, .PMPADDR_ARRAY_REGW);

    assign ITLBMissOrUpdateRawF = ITLBMissF | (P.SVADU_SUPPORTED & InstrUpdateAF);

    // Hold a page table walk fault for the current fetch (issues #1538, #1766).
    // A walk that faults (access fault on a page table entry address, reserved bits in a non-leaf PTE, or an invalid PTE) writes
    // nothing into the ITLB, so the miss would re-request a walk every cycle.  The walker reports the fault as a
    // one-cycle pulse; remember it until the fetch advances (PCF changes), present it to the pipeline as a level,
    // suppress further walk requests, and do not fetch.
    logic [1:0] ITLBWalkFaultHeldF; // {access fault, page fault}
    always_ff @(posedge clk)
      if (reset | ~StallF) ITLBWalkFaultHeldF <= 2'b00;
      else                 ITLBWalkFaultHeldF <= ITLBWalkFaultHeldF | {HPTWInstrAccessFaultF, HPTWInstrPageFaultF};
    assign HPTWInstrAccessFaultHeldF = ITLBWalkFaultHeldF[1] | HPTWInstrAccessFaultF;
    assign HPTWInstrPageFaultHeldF   = ITLBWalkFaultHeldF[0] | HPTWInstrPageFaultF;
    assign ITLBWalkFaultF = HPTWInstrAccessFaultHeldF | HPTWInstrPageFaultHeldF;
    assign ITLBMissOrUpdateAF = ITLBMissOrUpdateRawF & ~ITLBWalkFaultF;
  end else begin
    assign {ITLBMissF, InstrAccessFaultRawF, InstrPageFaultRawF, InstrUpdateAF} = '0;
    assign PCPF = PCFExt[P.PA_BITS-1:0];
    assign CacheableF = 1'b1;
    assign SelIROM = '0;
    assign {ITLBMissOrUpdateRawF, ITLBMissOrUpdateAF, ITLBWalkFaultF} = '0;
    assign {HPTWInstrAccessFaultHeldF, HPTWInstrPageFaultHeldF} = {HPTWInstrAccessFaultF, HPTWInstrPageFaultF};
  end

  // A fetch that has already failed the PMA or PMP check traps in the Memory stage, so it must not
  // start a bus transfer or a cache line fill.  Gating the cache as well as the bus keeps a line
  // that the hart may not execute from being filled into the I$.
  assign IFUFaultF = InstrAccessFaultF | InstrPageFaultF | ITLBWalkFaultF;

  ////////////////////////////////////////////////////////////////////////////////////////////////
  // Memory
  ////////////////////////////////////////////////////////////////////////////////////////////////

  // CommittedF tells the privileged unit that an I$ or bus operation is in flight.
  // Partially completed memory operations must not be interrupted because there is no clean way
  // to restore a partially executed operation.  CommittedF delays the interrupt until the IFU is in a clean state.
  assign CommittedF = CacheCommittedF | BusCommittedF;

  // The IROM uses untranslated addresses, so it is not compatible with virtual memory.
  if (P.IROM_SUPPORTED) begin : irom
    logic IROMce;
    assign IROMce = ~GatedStallD | reset; // exclusion-tag: ifu-irom-ce
    assign IFURWF = 2'b10;
    irom #(P) irom(.clk, .ce(IROMce), .Adr(PCSpillNextF[P.XLEN-1:0]), .IROMInstrF);
  end else begin
    assign IFURWF = 2'b10;
    assign IROMInstrF = '0;
  end
  if (P.BUS_SUPPORTED) begin : bus
    localparam   BEATSPERLINE = P.ICACHE_SUPPORTED ? P.ICACHE_LINELENINBITS/P.AHBW : 1;
    localparam   AHBWLOGBWPL = P.ICACHE_SUPPORTED ? $clog2(BEATSPERLINE) : 1;
    localparam   AHBWBYTES = $clog2(P.AHBW/8);
    // An uncached fetch reads the whole bus word containing PCPF; UncachedShiftInstrMux selects the instruction.
    // HADDR must be aligned to HSIZE, and a word at PCPF is misaligned whenever PCPF[1] = 1 with compressed instructions.
    localparam logic [2:0] AHBWSIZE = 3'(AHBWBYTES);
    logic [P.PA_BITS-1:0] PCPFBusWord;
    assign PCPFBusWord = {PCPF[P.PA_BITS-1:AHBWBYTES], {AHBWBYTES{1'b0}}};

    if (P.ICACHE_SUPPORTED) begin : icache
      localparam            LLENPOVERAHBW = P.LLEN / P.AHBW; // Number of AHB beats in a LLEN word. AHBW cannot be larger than LLEN. (implementation limitation)
      localparam            LINEBYTELEN = P.ICACHE_LINELENINBITS/8;              // Line length in bytes
      localparam            OFFSETLEN = $clog2(LINEBYTELEN);                     // Number of bits in offset field
      localparam            SETLEN = $clog2(P.ICACHE_WAYSIZEINBYTES*8/LINELEN);  // Number of set bits
      logic [P.PA_BITS-1:0] ICacheBusAdr;
      logic                 ICacheBusAck;
      logic [1:0]           CacheBusRW, BusRW, CacheRWF;

      // Wait for an ITLB walk (miss or A update) before fetching: a fill from the old PA would be tagged with the new PA
      assign BusRW = ~ITLBMissOrUpdateRawF & ~CacheableF & ~SelIROM & ~IFUFaultF ? IFURWF : '0;
      assign CacheRWF = ~ITLBMissOrUpdateRawF & CacheableF & ~SelIROM & ~IFUFaultF ? IFURWF : '0;
      cache #(.P(P), .PA_BITS(P.PA_BITS), .LINELEN(P.ICACHE_LINELENINBITS),
              .NUMSETS(P.ICACHE_WAYSIZEINBYTES*8/P.ICACHE_LINELENINBITS),
              .OFFSETLEN(OFFSETLEN), .SETLEN(SETLEN),
              .NUMWAYS(P.ICACHE_NUMWAYS), .LOGBWPL(AHBWLOGBWPL), .WORDLEN(FETCHWIDTH), .MUXINTERVAL(16), .READ_ONLY_CACHE(1))
      icache(.clk, .reset, .FlushStage(FlushD), .Stall(GatedStallD),
             .FetchBuffer, .CacheBusAck(ICacheBusAck),
             .CacheBusAdr(ICacheBusAdr), .CacheStall(ICacheStallF),
             .CacheBusRW,
             .ReadDataWord(ICacheInstrF),
             .SelHPTW('0),
             .CacheMiss(ICacheMiss), .CacheAccess(ICacheAccess),
             .ByteMask('0), .BeatCount('0), .SelBusBeat('0),
             .WriteData('0),
             .CacheRW(CacheRWF),
             .FlushCache('0),
             .NextSet(PCSpillNextF[OFFSETLEN+SETLEN-1:0]),
             .PAdr(PCPF),
             .CacheCommitted(CacheCommittedF), .InvalidateCache(InvalidateICacheM), .InvalidateFlushStage(FlushW), .CMOpM('0));

      ahbcacheinterface #(P, BEATSPERLINE, AHBWLOGBWPL, LINELEN, LLENPOVERAHBW, 1)
      ahbcacheinterface(.HCLK(clk), .HRESETn(~reset),
            .HRDATA,
            .Flush(FlushD), .CacheBusRW, .BusCMOZero(1'b0), .HSIZE(IFUHSIZE), .HBURST(IFUHBURST), .HTRANS(IFUHTRANS), .HWSTRB(),
            .Size(AHBWSIZE), .HADDR(IFUHADDR), .HREADY(IFUHREADY), .HWRITE(IFUHWRITE), .CacheBusAdr(ICacheBusAdr),
            .BeatCount(), .Cacheable(CacheableF), .SelBusBeat(), .WriteDataM('0), .BusAtomic('0),
            .CacheBusAck(ICacheBusAck), .HWDATA(), .CacheableOrFlushCacheM(1'b0), .CacheReadDataWordM('0),
            .FetchBuffer, .PAdr(PCPFBusWord),
            .BusRW, .Stall(GatedStallD),
            .BusStall, .BusCommitted(BusCommittedF));

      mux3 #(FETCHWIDTH) UnCachedDataMux(.d0(ICacheInstrF), .d1(FETCHWIDTH'(ShiftUncachedInstr)), .d2(IROMInstrF),
                                         .s({SelIROM, ~CacheableF}), .y(FetchDataF));
    end else begin : passthrough
      assign IFUHADDR = PCPFBusWord;
      logic [1:0] BusRW;
      assign BusRW = ~ITLBMissOrUpdateRawF & ~SelIROM & ~IFUFaultF ? IFURWF : 0;
      assign IFUHSIZE = AHBWSIZE;

      ahbinterface #(P.XLEN, 1'b0) ahbinterface(.HCLK(clk), .Flush(FlushD), .HRESETn(~reset), .HREADY(IFUHREADY),
        .HRDATA(HRDATA), .HTRANS(IFUHTRANS), .HWRITE(IFUHWRITE), .HWDATA(),
        .HWSTRB(), .BusRW, .BusAtomic('0), .ByteMask(), .WriteData('0),
        .Stall(GatedStallD), .BusStall, .BusCommitted(BusCommittedF), .FetchBuffer(FetchBuffer));

      assign CacheCommittedF = '0;
      if (P.IROM_SUPPORTED) mux2 #(FETCHWIDTH) UnCachedDataMux2(FETCHWIDTH'(ShiftUncachedInstr), IROMInstrF, SelIROM, FetchDataF);
      else assign FetchDataF = FETCHWIDTH'(ShiftUncachedInstr);
      assign IFUHBURST = 3'b0;
      assign {ICacheMiss, ICacheAccess, ICacheStallF} = '0;
    end

    // mux between the alignments of uncached reads.
    if (P.XLEN == 64) mux4 #(32) UncachedShiftInstrMux(FetchBuffer[32-1:0], FetchBuffer[48-1:16],
                                                       FetchBuffer[64-1:32], {16'b0, FetchBuffer[64-1:48]},
                                                       PCSpillF[2:1], ShiftUncachedInstr);
    else mux2 #(32) UncachedShiftInstrMux(FetchBuffer[32-1:0], {16'b0, FetchBuffer[32-1:16]}, PCSpillF[1], ShiftUncachedInstr);
  end else begin : nobus // block: bus
    assign {IFUHADDR, IFUHWRITE, IFUHSIZE, IFUHBURST, IFUHTRANS,
            BusStall, CacheCommittedF, BusCommittedF, FetchBuffer} = '0;
    assign {ICacheStallF, ICacheMiss, ICacheAccess} = '0;
    assign FetchDataF = FETCHWIDTH'(IROMInstrF);
  end

  assign InstrRawF = FetchDataF[31:0];

  // Split the fetch window into its two instruction slots.
  // Slot 1 follows slot 0: it starts at bit 16 if slot 0 is compressed, else at bit 32.
  // Each slot is then expanded by its own decompressor in the Decode stage.
  assign Compressed1F = P.SUPERSCALAR_SUPPORTED & P.ZCA_SUPPORTED & ~&Instr1RawF[1:0];
  if (P.SUPERSCALAR_SUPPORTED) begin : instr1
    mux2 #(32) instr1mux(FetchDataF[63:32], FetchDataF[47:16], CompressedF, Instr1RawF);
  end else begin : noinstr1
    assign Instr1RawF = '0;
  end

  // Slot 0 is always complete (the spill logic fetches a second line when it straddles one).
  // Slot 1 has no spill yet, so it is only valid when it comes from the I$ and lies entirely within
  // the current cache line, or from the IROM (irom.sv) and lies entirely below the top of the IROM.
  // Uncached and spill fetches deliver a single instruction.
  logic Instr1ValidICacheF, Instr1ValidIROMF;
  if (P.ICACHE_SUPPORTED & P.SUPERSCALAR_SUPPORTED) begin : instr1validicache
    localparam LINEBYTES = P.ICACHE_LINELENINBITS/8;
    localparam OFFSETLEN = $clog2(LINEBYTES);
    logic [OFFSETLEN:0] Instr1OffsetF;                                    // Byte offset of slot 1 within the line
    logic [OFFSETLEN:0] Instr1EndF;                                       // Byte offset just past the end of slot 1
    // Slot 1 starts right after slot 0: at slot 0's line offset plus 2 (compressed) or 4 bytes.
    // The extra top bit lets the sum reach LINEBYTES without wrapping.
    assign Instr1OffsetF = {1'b0, PCF[OFFSETLEN-1:0]} + (CompressedF ? 'd2 : 'd4);
    assign Instr1EndF    = Instr1OffsetF + (Compressed1F ? 'd2 : 'd4);
    assign Instr1ValidICacheF = CacheableF & ~SelIROM & ~SelSpillF & (Instr1EndF <= LINEBYTES[OFFSETLEN:0]);
  end else assign Instr1ValidICacheF = 1'b0;
  if (P.IROM_SUPPORTED & P.SUPERSCALAR_SUPPORTED) begin : instr1validirom
    // Don't pair in the last 8 bytes of the IROM, where slot 1 could run past the top
    localparam IROMBITS = $clog2(P.IROM_RANGE[P.PA_BITS-1:0] + 1);
    // Slot 1 is valid only if this fetch is not the second half of a spill and PCF is below the
    // top 8 bytes of the IROM (PCF[IROMBITS-1:3] all ones means the top 8-byte block).
    assign Instr1ValidIROMF = SelIROM & ~SelSpillF & ~(&PCF[IROMBITS-1:3]);
  end else assign Instr1ValidIROMF = 1'b0;
  assign Instr1ValidF = Instr1ValidICacheF | Instr1ValidIROMF;
  // Decide in Fetch whether both slots may issue together.  This has to happen here rather than in
  // Decode because the PC advance below depends on it: a bundle of two advances the PC by both
  // lengths at once.  When Issue1F is low the core behaves exactly as single-issue Wally.
  if (P.SUPERSCALAR_SUPPORTED) begin : dualissue
    // The slow producer in the bundle now in Decode, if any: an integer load or an M-extension op,
    // whose result is not ready for the next bundle.  If the bundle holds one of each, slot 0's is
    // reported.  issue.sv uses it only to decline pairs, so a stale, flushed or missed value costs
    // nothing but performance.
    // Decoded from the raw opcode here, not in the decoder, for timing: LoadRdD feeds the pairing decision in Fetch.
    logic       Slow0D, Slow1D;
    logic [4:0] LoadRdD;
    assign Slow0D = (InstrD[6:0]  == 7'b0000011) | (InstrD[6:0]  == 7'b0110011) & (InstrD[31:25]  == 7'b0000001);
    assign Slow1D = (Instr1D[6:0] == 7'b0000011) | (Instr1D[6:0] == 7'b0110011) & (Instr1D[31:25] == 7'b0000001);
    always_comb
      if (Slow0D)                LoadRdD = InstrD[11:7];
      else if (Issue1D & Slow1D) LoadRdD = Instr1D[11:7];
      else                       LoadRdD = 5'b0;
    // Pairing decision for the bundle now in Fetch (raw bits InstrRawF / Instr1RawF).  LoadRdD is the slow
    // producer in the bundle ahead (in Decode), and whether that bundle is going late also affects whether the bundle in Fetch can issue both slots together.
    issue #(P) issue(.Slot0InstrF(InstrRawF), .Slot1InstrF(Instr1RawF), .Instr1ValidF, .BPPCSrcF, .LoadRdD, .Slot1IssueF(Issue1F), .Slot1LateAF(LateA1F), .Slot1LateBF(LateB1F), .LateOK1F, .Slot1FuseF(Fuse1F), .Slot1FuseAdrF(FuseAdr1F), .Slot1FuseStF(FuseSt1F));
  end else begin : singleissue
    assign {Issue1F, LateA1F, LateB1F, LateOK1F, Fuse1F, FuseAdr1F, FuseSt1F} = '0;
  end

  assign IFUCacheBusStallF = ICacheStallF | BusStall;
  // The fetch side owns the stall for an unresolved ITLB miss / A update: the pipeline holds until the walker
  // has filled the ITLB (the walker may defer the request while the LSU has a memory access in flight).  A
  // fetch whose walk faulted does not stall; it proceeds carrying the held fault.
  assign IFUStallF = IFUCacheBusStallF | SelSpillNextF | ITLBMissOrUpdateAF;
  assign GatedStallD = StallD & ~SelSpillNextF;

  flopenl #(32) AlignedInstrRawDFlop(clk, reset | FlushD, ~StallD, PostSpillInstrRawF, nop, InstrRawD);

  // Slot 1 Fetch -> Decode registers, mirroring slot 0's (instruction, PC) plus a valid bit.
  // Slot 1's PC is PCPlus2or4F: the address right after slot 0.
  if (P.SUPERSCALAR_SUPPORTED) begin : slot1fd
    flopenl  #(32)     AlignedInstr1RawDFlop(clk, reset | FlushD, ~StallD, Instr1RawF, nop, Instr1RawD);
    flopenrc #(P.XLEN) Instr1PCDReg(clk, reset, FlushD, ~StallD, PCPlus2or4F, Instr1PCD);
    flopenrc #(1)      Instr1ValidDReg(clk, reset, FlushD, ~StallD, Instr1ValidF, Instr1ValidD);
    flopenrc #(1)      Issue1DReg(clk, reset, FlushD, ~StallD, Issue1F, Issue1D);
    flopenrc #(6)      Late1DReg(clk, reset, FlushD, ~StallD, {LateA1F, LateB1F, LateOK1F, Fuse1F, FuseAdr1F, FuseSt1F}, {LateA1D, LateB1D, LateOK1D, Fuse1D, FuseAdr1D, FuseSt1D});
  end else begin : noslot1fd
    assign Instr1RawD = '0;
    assign Instr1PCD  = '0;
    assign {Instr1ValidD, Issue1D, LateA1D, LateB1D, LateOK1D, Fuse1D, FuseAdr1D, FuseSt1D} = '0;
  end

  // Which way fetch went after slot 0: a late branch (ieu.sv) keeps that direction until Memory checks it.
  if (P.LATE_ALU_SUPPORTED) begin : predtaken
    flopenrc #(1)      PredTakenDReg(clk, reset, FlushD, ~StallD, BPPCSrcF, PredTakenD);
    flopenrc #(1)      PredTakenEReg(clk, reset, FlushE, ~StallE, PredTakenD, PredTakenE);
  end else begin : nopredtaken
    assign {PredTakenD, PredTakenE} = '0;
  end

  ////////////////////////////////////////////////////////////////////////////////////////////////
  // PCNextF logic
  ////////////////////////////////////////////////////////////////////////////////////////////////

  // All redirects here come from the Memory stage.  A replay sends fetch back to slot 1's own PC,
  // which is PCM advanced by slot 0's length -- 2 when slot 0 was compressed, 4 otherwise.  A late
  // branch (ieu.sv) found to go the other way goes to its target, or to that same address when it
  // turned out not taken: fetch only assumed taken when slot 0 was predicted taken, which never pairs,
  // so nothing issued beside it.  At most one select is high: CSRWriteFenceM means slot 0 is a CSR
  // write or a fence, which neither pairs nor is a branch, and core.sv suppresses Replay1M under a
  // late branch misprediction, since slot 1 was on the wrong path.
  if ((P.ZICSR_SUPPORTED | P.ZIFENCEI_SUPPORTED) & ~P.SUPERSCALAR_SUPPORTED & ~P.LATE_ALU_SUPPORTED) begin
    // Single issue, no late ALU: only CSR writes and fences redirect from Memory, as in single-issue Wally.
    mux2 #(P.XLEN) pcmux2(.d0(PC1NextF), .d1(NextValidPCE), .s(CSRWriteFenceM), .y(PC2NextF));
  end else if (P.ZICSR_SUPPORTED | P.ZIFENCEI_SUPPORTED) begin
    // A late slot 1 branch that falls through continues after slot 1: PCM + slot 0's length + slot 1's.
    // A late slot 0 branch continues after slot 0, as before.
    always_comb
      case ({LateBr1M, CompressedM, Compressed1M})
        3'b100:  RedirectSeqIncM = 4'd8;           // slot 1 branch: 4 + 4
        3'b101,
        3'b110:  RedirectSeqIncM = 4'd6;           //                4 + 2 or 2 + 4
        3'b111:  RedirectSeqIncM = 4'd4;           //                2 + 2
        3'b010,
        3'b011:  RedirectSeqIncM = 4'd2;           // slot 0 branch: 2
        default: RedirectSeqIncM = 4'd4;           //                4
      endcase
    // Late branch signals (Memory): LateBrWrongM = the late branch resolved the wrong way, LateBrTakenM = its
    // real direction, LateBr1M = the late branch is instr1 (slot 1) rather than instr0 (slot 0).
    // PC2NextF = the fetch PC after Memory-stage redirects, before trap/return handling.
    // Fall-through PC after the bundle: PCM plus the retired length, or NextValidPCE if no late branch or replay.
    mux2 #(P.XLEN) pcredirectmux(NextValidPCE, PCM + {{(P.XLEN-4){1'b0}}, RedirectSeqIncM}, Replay1M | LateBrWrongM, RedirectSeqPCM);
    // A taken late branch goes to its own target: slot 0's is in IEUAdrM, slot 1's in IEUAdrBM.
    // (A slot 1 branch's target cannot use IEUAdrM, which holds slot 0's address if slot 0 is a load or store;
    // a slot 0 branch's cannot use IEUAdrBM, which holds slot 1's target when both slots are branches.)
    logic [P.XLEN-1:0] LateBrAdrM;
    // Target of the late branch in Memory: slot 1's when LateBr1M, else slot 0's.
    mux2 #(P.XLEN) latebradrmux(IEUAdrM, IEUAdrBM, LateBr1M, LateBrAdrM);
    // Redirect target: the late branch's target if it was taken and wrong, else the fall-through PC.
    mux2 #(P.XLEN) latebrtargetmux(RedirectSeqPCM, LateBrAdrM, LateBrWrongM & LateBrTakenM, RedirectPCM);
    // Use the redirect target on a late-branch misprediction, replay, or CSR write/fence; else PC1NextF.
    mux2 #(P.XLEN) pcmux2(.d0(PC1NextF), .d1(RedirectPCM), .s(CSRWriteFenceM | Replay1M | LateBrWrongM), .y(PC2NextF));
  end else assign PC2NextF = PC1NextF;   // ieu.sv makes no late branches without this path

  mux3 #(P.XLEN) pcmux3(PC2NextF, EPCM, TrapVectorM, {TrapM, RetM}, UnalignedPCNextF);
  mux2 #(P.XLEN) pcresetmux({UnalignedPCNextF[P.XLEN-1:1], 1'b0}, P.RESET_VECTOR[P.XLEN-1:0], reset, PCNextF);
  flopen #(P.XLEN) pcreg(clk, ~StallF | reset, PCNextF, PCF); // exclusion-tag: ifu-pc-enable

  // pcadder
  // add 2 or 4 to the PC, based on whether the instruction is 16 bits or 32
  assign PCPlus4F = PCF[P.XLEN-1:2] + 1; // add 4 to PC

  if (P.ZCA_SUPPORTED) begin : pcadd
    // choose PC+2 or PC+4 based on CompressedF, which arrives later.
    // Speeds up critical path as compared to selecting adder input based on CompressedF
    always_comb
      if (CompressedF) // add 2
        if (PCF[1]) PCPlus2or4F = {PCPlus4F, 2'b00};
        else        PCPlus2or4F = {PCF[P.XLEN-1:2], 2'b10};
      else          PCPlus2or4F = {PCPlus4F, PCF[1:0]}; // add 4
  end else begin : pcadd
    assign PCPlus2or4F = {PCPlus4F, PCF[1:0]}; // always add 4 if compressed instructions are not supported
  end

  // When both slots issue, fetch continues after the pair rather than after slot 0.  A bundle is 4, 6
  // or 8 bytes depending on each slot's length, so the end is slot 1's own address advanced by slot
  // 1's length.  PCPlus2or4F stays the address of slot 1 itself, which is what the Decode-stage slot 1
  // PC register needs.
  if (P.SUPERSCALAR_SUPPORTED) begin : bundleend
    assign PCBundleEndF = PCPlus2or4F + (Compressed1F ? 'd2 : 'd4);
    mux2 #(P.XLEN) pcnextseqmux(PCBundleEndF, PCPlus2or4F, ~Issue1F, PCNextSeqF);
  end else begin : nobundleend
    assign PCBundleEndF = PCPlus2or4F;
    assign PCNextSeqF   = PCPlus2or4F;
  end

  ////////////////////////////////////////////////////////////////////////////////////////////////
  // Branch and Jump Predictor
  ////////////////////////////////////////////////////////////////////////////////////////////////
  // The bundle's control transfer.  issue.sv admits at most one jal per bundle, and two conditional
  // branches only as one fetch block with one exit (slot 0's taken branch wins), so the predictor sees
  // one control transfer per bundle whichever slot holds it.  It keeps slot 0's PCs: a slot 1 branch
  // or jal is predicted and trained at the bundle's address, which is where fetch looks it up, so the
  // BTB and the direction predictor need no slot field.  Kill1E stays on slot 0's PCSrcE -- a taken
  // slot 1 branch or jal does not kill itself.
  //
  // IEUAdrBM is the target the BTB is written with in Memory.  It has its own register rather than
  // reusing the load/store unit's IEUAdrM, because the bundle's memory operation may be in the other
  // slot and then IEUAdrM holds its address, not the target.
  if (P.SUPERSCALAR_SUPPORTED) begin : bundlebr
    assign BranchBD = BranchD | Branch1D & Issue1D;
    assign BranchBE = BranchE | Branch1E;
    assign JumpBD   = JumpD | Jump1D & Issue1D;
    assign JumpBE   = JumpE | Jump1E;
    assign PCSrcBE  = PCSrcE | PCSrc1E;
    mux2 #(32)     instrbdmux(InstrD, Instr1D, Jump1D & Issue1D, InstrBD);
    // A taken slot 0 branch wins: slot 1 is then the killed fall-through (two branches may pair).
    mux2 #(P.XLEN) ieuadrbemux(IEUAdrE, IEUAdr1E, (Branch1E | Jump1E) & ~PCSrcE, IEUAdrBE);
    flopenrc #(P.XLEN) IEUAdrBMReg(clk, reset, FlushM, ~StallM, IEUAdrBE, IEUAdrBM);
  end else begin : slot0br
    assign BranchBD = BranchD;
    assign BranchBE = BranchE;
    assign JumpBD   = JumpD;
    assign JumpBE   = JumpE;
    assign PCSrcBE  = PCSrcE;
    assign InstrBD  = InstrD;
    assign IEUAdrBE = IEUAdrE;
    assign IEUAdrBM = IEUAdrM;   // the LSU's address register holds slot 0's target, since slot 0 owns the LSU
  end

  if (P.BPRED_SUPPORTED & ~P.SUPERSCALAR_SUPPORTED) begin : bpred
    bpred #(P) bpred(.clk, .reset,
                .StallF, .StallD, .StallE, .StallM, .StallW,
                .FlushD, .FlushE, .FlushM, .FlushW, .InstrValidD, .InstrValidE,
                .BranchD, .BranchE, .JumpD, .JumpE,
                .InstrD, .PCNextF, .PCPlus2or4F, .PC1NextF, .PCE, .PCM, .PCSrcE, .IEUAdrE, .IEUAdrM, .PCF, .NextValidPCE,
                .PCD, .PCLinkE, .IClassM, .BPWrongE, .BPRedirectD, .PostSpillInstrRawF, .BPWrongM,
                .BPDirWrongM, .BTAWrongM, .RASPredPCWrongM, .IClassWrongM,
                // Scalar: no slot 1 or late branches, so the superscalar-only inputs are tied to 0.  PCNextSeqF = sequential next PC; BPPCSrcF = predictor redirects fetch.
                .PCNextSeqF, .BPPCSrcF, .Commit1E(1'b0), .PCLink1E('0), .LateBrM(1'b0), .LateBrTakenM(1'b0));

  end else if (P.BPRED_SUPPORTED) begin : bpred
    bpred #(P) bpred(.clk, .reset,
                .StallF, .StallD, .StallE, .StallM, .StallW,
                .FlushD, .FlushE, .FlushM, .FlushW, .InstrValidD, .InstrValidE, .Commit1E, .PCLink1E,
                .BranchD(BranchBD), .BranchE(BranchBE), .JumpD(JumpBD), .JumpE(JumpBE),
                .InstrD(InstrBD), .PCNextF, .PCPlus2or4F, .PCNextSeqF, .PC1NextF, .BPPCSrcF, .PCE, .PCM, .PCSrcE(PCSrcBE),
                .IEUAdrE(IEUAdrBE), .IEUAdrM(IEUAdrBM), .PCF, .NextValidPCE,
                .PCD, .PCLinkE, .IClassM, .BPWrongE, .BPRedirectD, .PostSpillInstrRawF, .BPWrongM,
                .BPDirWrongM, .BTAWrongM, .RASPredPCWrongM, .IClassWrongM, .LateBrM, .LateBrTakenM);

  end else if (~P.SUPERSCALAR_SUPPORTED) begin : bpred
    mux2 #(P.XLEN) pcmux1(.d0(PCPlus2or4F), .d1(IEUAdrE), .s(PCSrcE), .y(PC1NextF));
    assign BPPCSrcF = 1'b0;
    logic BranchM, JumpM, BranchW, JumpW;
    logic CallD, CallE, CallM, CallW;
    logic ReturnD, ReturnE, ReturnM, ReturnW;
    assign BPWrongE = PCSrcE;
    assign BPRedirectD = 1'b0;
    icpred #(P, 0) icpred(.clk, .reset, .StallD, .StallE, .StallM, .StallW, .FlushD, .FlushE, .FlushM,
      .PostSpillInstrRawF, .InstrD, .BranchD, .BranchE, .JumpD, .JumpE, .BranchM, .BranchW, .JumpM, .JumpW,
      .CallD, .CallE, .CallM, .CallW, .ReturnD, .ReturnE, .ReturnM, .ReturnW,
      .BTBCallF(1'b0), .BTBReturnF(1'b0), .BTBJumpF(1'b0),
      .BTBBranchF(1'b0), .BPCallF(), .BPReturnF(), .BPJumpF(), .BPBranchF(), .IClassWrongM,
      .BPReturnWrongD(), .BPReturnD(), .BPCallD());
    flopenrc #(1) PCSrcMReg(clk, reset, FlushM, ~StallM, PCSrcE, BPWrongM);
    assign RASPredPCWrongM = 1'b0;
    assign BPDirWrongM = BPWrongM;
    assign BTAWrongM = BPWrongM;
    assign IClassM = {CallM, ReturnM, JumpM, BranchM};
    assign NextValidPCE = PCE;

  end else begin : bpred
    mux2 #(P.XLEN) pcmux1(.d0(PCNextSeqF), .d1(IEUAdrBE), .s(PCSrcBE), .y(PC1NextF));
    // No predictor: the next PC is sequential until a branch resolves taken in Execute, which is the
    // same behaviour as predicting not-taken.  So branches may pair here too, and Kill1E catches the
    // taken case.  BPPCSrcF still needs a driver in this branch because bpred is not instantiated.
    assign BPPCSrcF = 1'b0;
    logic BranchM, JumpM, BranchW, JumpW;
    logic CallD, CallE, CallM, CallW;
    logic ReturnD, ReturnE, ReturnM, ReturnW;
    assign BPWrongE = PCSrcBE;
    assign BPRedirectD = 1'b0;
    icpred #(P, 0) icpred(.clk, .reset, .StallD, .StallE, .StallM, .StallW, .FlushD, .FlushE, .FlushM,
      .PostSpillInstrRawF, .InstrD(InstrBD), .BranchD(BranchBD), .BranchE(BranchBE), .JumpD(JumpBD), .JumpE(JumpBE), .BranchM, .BranchW, .JumpM, .JumpW,
      .CallD, .CallE, .CallM, .CallW, .ReturnD, .ReturnE, .ReturnM, .ReturnW,
      .BTBCallF(1'b0), .BTBReturnF(1'b0), .BTBJumpF(1'b0),
      .BTBBranchF(1'b0), .BPCallF(), .BPReturnF(), .BPJumpF(), .BPBranchF(), .IClassWrongM,
      .BPReturnWrongD(), .BPReturnD(), .BPCallD());
    flopenrc #(1) PCSrcMReg(clk, reset, FlushM, ~StallM, PCSrcE, BPWrongM);
    assign RASPredPCWrongM = 1'b0;
    assign BPDirWrongM = BPWrongM;
    assign BTAWrongM = BPWrongM;
    assign IClassM = {CallM, ReturnM, JumpM, BranchM};
    assign NextValidPCE = PCE;
  end

  ////////////////////////////////////////////////////////////////////////////////////////////////
  // Decode stage pipeline register and compressed instruction decoding.
  ////////////////////////////////////////////////////////////////////////////////////////////////

  // Decode stage pipeline register and logic
  flopenrc #(P.XLEN) PCDReg(clk, reset, FlushD, ~StallD, PCF, PCD);

  // expand 16-bit compressed instructions to 32 bits
  if (P.ZCA_SUPPORTED) begin : decomp
    logic IllegalCompInstrD;
    decompress #(P) decomp(.InstrRawD, .InstrD, .IllegalCompInstrD);
    assign IllegalIEUInstrD = IllegalBaseInstrD | IllegalCompInstrD; // illegal if bad 32 or 16-bit instr
    // Slot 1 gets its own decompressor.  Slot 0's illegal flag joins IllegalIEUInstrD above, but
    // slot 1 has no such path -- the privileged unit describes only slot 0 -- so an illegal
    // compressed instruction in slot 1 is sent down the replay route instead, exactly as an illegal
    // 32-bit one is.  Carried to Memory so it reaches Replay1M, with the Execute register flushed
    // for an unpaired slot 1 (mirroring controller c1) and the result qualified by Issue1M, so a
    // slot 1 abandoned in Execute never triggers a replay.
    // An illegal compressed slot 1 is flagged here and replayed from its own PC (squashed in Memory).
    // Not in the controller: the controller sees the expanded 32-bit word, which can look legal for a reserved 16-bit encoding.
    if (P.SUPERSCALAR_SUPPORTED) begin : decomp1
      logic IllegalCompInstr1E, IllegalCompInstr1M;
      decompress #(P) decomp1(.InstrRawD(Instr1RawD), .InstrD(Instr1D), .IllegalCompInstrD(IllegalCompInstr1D));
      flopenrc #(1) IllegalComp1EReg(clk, reset, FlushE | ~Issue1D, ~StallE, IllegalCompInstr1D, IllegalCompInstr1E);
      flopenrc #(1) IllegalComp1MReg(clk, reset, FlushM, ~StallM, IllegalCompInstr1E, IllegalCompInstr1M);
      // This is what is used for squash and replay in Memory for instr1 (slot 1).
      assign IllegalComp1M = IllegalCompInstr1M & Issue1M;
    end else begin : nodecomp1
      assign Instr1D = '0;
      assign {IllegalCompInstr1D, IllegalComp1M} = '0;
    end
  end else begin : decomp
    assign InstrD = InstrRawD;
    assign IllegalIEUInstrD = IllegalBaseInstrD;
    assign Instr1D = Instr1RawD;
    assign IllegalComp1M = 1'b0;
    assign IllegalCompInstr1D = 1'b0;
  end
  // Illegal only if the IEU decoder rejects it and the FPU decoder also rejects it (or there is no FPU)
  assign IllegalIEUFPUInstrD = IllegalIEUInstrD & (IllegalFPUInstrD | !P.F_SUPPORTED);

  // Misaligned PC logic
  // Instruction address misalignment only from br/jal(r) instructions.
  // instruction address misalignment is generated by the target of control flow instructions, not
  // the fetch itself.
  // xret and Traps both cannot produce instruction misaligned.
  // xret: mepc is an MXLEN-bit read/write register formatted as shown in Figure 3.21.
  // The low bit of mepc (mepc[0]) is always zero. On implementations that support
  // only IALIGN=32, the two low bits (mepc[1:0]) are always zero.
  // Spec 3.1.14
  // Traps: Can't happen.  The bottom two bits of MTVEC are ignored so the trap always is to a multiple of 4.  See 3.1.7 of the privileged spec.
  assign InstrMisalignedFaultE = (IEUAdrE[1] & ~P.ZCA_SUPPORTED) & PCSrcE;
  flopenrc #(1) InstrMisalignedReg(clk, reset, FlushM, ~StallM, InstrMisalignedFaultE, InstrMisalignedFaultM);

  // Instruction and PC pipeline registers flush to NOP, not zero
  mux2    #(32)     FlushInstrEMux(InstrD, nop, FlushE, NextInstrD);
  flopenr #(32)     InstrEReg(clk, reset, ~StallE, NextInstrD, InstrE);
  // Issue1E is a validity bit, not data: on a flush slot 1 must not issue, so it is cleared
  // (unlike PCE, which may safely go stale because InstrValidE tracks validity separately).
  flopenrc #(1)     Issue1EReg(clk, reset, FlushE, ~StallE, Issue1D, Issue1E);
  // Slot 1 may have to be abandoned after it has already issued: slot 0 can be a conditional branch,
  // and if it resolves taken then slot 1, the fall-through, is on the wrong path.  PCSrcE is that
  // resolved outcome (JumpE | BranchE & BranchTakenE), so it is exactly the kill condition.
  // This gates the register's *input*.  FlushE would be the wrong mechanism: it stops the Decode
  // instruction from entering Execute and does nothing to an instruction already in Execute.
  assign Kill1E   = PCSrcE;
  assign Commit1E = Issue1E & ~Kill1E;
  // Carrying Issue1 to Writeback is what gates slot 1's register write.  Because these clear on
  // flush, a trap or a misprediction that flushes the bundle also stops slot 1 from committing.
  // Replay1M is the Memory-stage equivalent of Kill1E: slot 1's memory operation faulted, so it is
  // abandoned here and refetched to run alone.  It cannot use FlushW, which would also discard slot 0.
  flopenrc #(1)     Issue1MReg(clk, reset, FlushM, ~StallM, Commit1E, Issue1M);
  // A late branch found taken in Memory abandons the slot 1 beside it, the fall-through, as Kill1E
  // does for a branch resolved in Execute.  A late slot 1 branch is slot 1 itself, so it commits.
  flopenrc #(1)     Issue1WReg(clk, reset, FlushW, ~StallW, Issue1M & ~Replay1M & ~(LateBrWrongM & ~LateBr1M), Issue1W);
  flopenr #(P.XLEN) PCEReg(clk, reset, ~StallE, PCD, PCE);

  // InstrM is only needed with CSRs or atomic operations
  if (P.ZICSR_SUPPORTED | P.ZAAMO_SUPPORTED | P.ZALRSC_SUPPORTED) begin
    mux2    #(32)     FlushInstrMMux(InstrE, nop, FlushM, NextInstrE);
    flopenr #(32)     InstrMReg(clk, reset, ~StallM, NextInstrE, InstrM);
  end else assign InstrM = '0;
  // PCM is only needed with CSRs or branch prediction
  if (P.ZICSR_SUPPORTED | P.BPRED_SUPPORTED)
    flopenr #(P.XLEN) PCMReg(clk, reset, ~StallM, PCE, PCM);
  else assign PCM = '0;

  // If compressed instructions are supported, increment PCLink by 2 or 4 for a jal.  Otherwise, just by 4
  if (P.ZCA_SUPPORTED) begin
    logic CompressedD;  // instruction is compressed
    flopenrc #(1) CompressedDReg(clk, reset, FlushD, ~StallD, CompressedF, CompressedD);
    flopenrc #(1) CompressedEReg(clk, reset, FlushE, ~StallE, CompressedD, CompressedE);
    assign PCLinkE = PCE + (CompressedE ? 'd2 : 'd4); // 'd4 means 4 but stops Design Compiler complaining about signed to unsigned conversion
    // Slot 1's length, carried alongside slot 0's, gives the address just past slot 1.  Slot 1 starts
    // at PCLinkE, so PCLink1E is PCLinkE plus slot 1's length.  It is a slot 1 jal's link value
    // (datapath.sv) and, whenever slot 1 commits, the bundle's fall-through address (bpred.sv).
    if (P.SUPERSCALAR_SUPPORTED) begin : link1
      logic Compressed1D;
      flopenrc #(1) Compressed1DReg(clk, reset, FlushD, ~StallD, Compressed1F, Compressed1D);
      flopenrc #(1) Compressed1EReg(clk, reset, FlushE, ~StallE, Compressed1D, Compressed1E);
      assign PCLink1E = PCLinkE + (Compressed1E ? 'd2 : 'd4);
    end else begin : nolink1
      assign Compressed1E = 1'b0;
      assign PCLink1E = '0;
    end
  end else begin
    assign CompressedE = 1'b0;
    assign PCLinkE = PCE + 'd4;
    assign Compressed1E = 1'b0;
    // Without compressed instructions, slot 1 is always 4 bytes: PCLink1E = PCLinkE + 4 (superscalar only).
    assign PCLink1E = P.SUPERSCALAR_SUPPORTED ? PCLinkE + 'd4 : '0;
  end

  // pipeline original compressed instruction in case it is needed for XTVAL on an illegal instruction exception
  // Only csr reads InstrOrigM, and it differs from InstrM only for compressed instructions
  if (P.ZICSR_SUPPORTED & P.ZCA_SUPPORTED) begin
    logic [15:0] InstrRawE, InstrRawM;
    flopenrc #(16) InstrRawEReg(clk, reset, FlushE, ~StallE, InstrRawD[15:0], InstrRawE);
    flopenrc #(16) InstrRawMReg(clk, reset, FlushM, ~StallM, InstrRawE, InstrRawM);
    flopenrc #(1)  CompressedMReg(clk, reset, FlushM, ~StallM, CompressedE, CompressedM);
    mux2     #(32) InstrOrigMux(InstrM, {16'b0, InstrRawM}, CompressedM, InstrOrigM);
  end else
    assign InstrOrigM = InstrM;

  // Slot 1's length in Memory, for the redirect that continues after a late slot 1 branch (PC2NextF).
  if (P.ZCA_SUPPORTED) begin : mem1len
    flopenrc #(1) Compressed1MReg(clk, reset, FlushM, ~StallM, Compressed1E, Compressed1M);
  end else begin : nomem1len
    assign Compressed1M = 1'b0;
  end

endmodule
