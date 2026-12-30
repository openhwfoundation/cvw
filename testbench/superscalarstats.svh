// superscalarstats.svh: superscalar slot 1 checks and issue statistics.
// Included from testbench.sv only when SUPERSCALAR_SUPPORTED.

  // fieldscheck: instrfields reads slot 1's register fields in Fetch from raw bytes, duplicating knowledge that
  // decompress.sv also holds.  Duplication is only acceptable if a divergence is detected rather
  // than silent -- a wrong Rd would let issue.sv permit a dependent pair, which corrupts data with
  // no fault to catch it.  So compare the Fetch-stage fields against the Decode-stage decompressed
  // instruction, which is the authority, every time slot 1 actually issues.
  begin : fieldscheck
    logic [4:0] Slot1RdF, Slot1Rs1F, Slot1Rs2F;
    logic [1:0] Slot1MemRWF;
    logic       Slot1RecognizedF;
    integer     FieldChecks = 0;
    // These must mirror Slot1InstrRawD's register exactly, which is a flopenl whose load ignores en:
    // on a simultaneous flush and stall the instruction becomes a nop while Slot1IssueD, a flopenrc
    // whose clear requires en, keeps its old value.  Clearing Slot1RecognizedF on flush suppresses the check for
    // a slot that Fetch never examined.
    always_ff @(posedge clk)
      if (reset | dut.core.ifu.FlushD) Slot1RecognizedF <= 1'b0;
      else if (~dut.core.ifu.StallD) begin
        Slot1RdF  <= dut.core.ifu.dualissue.issue.Slot1RdF;
        Slot1Rs1F <= dut.core.ifu.dualissue.issue.Slot1Rs1F;
        Slot1Rs2F   <= dut.core.ifu.dualissue.issue.Slot1Rs2F;
        Slot1MemRWF <= dut.core.ifu.dualissue.issue.Slot1MemRWF;
        Slot1RecognizedF   <= dut.core.ifu.dualissue.issue.Slot1RecognizedF;
      end
    always_ff @(posedge clk)
      // Only compare when the decompressor actually recognised the instruction.  For a reserved or
      // HINT encoding -- c.slli with a zero shift amount, c.lwsp with rd = x0 -- it emits a default
      // rather than a decode, so there is nothing meaningful to compare against.  Those encodings
      // are handled instead by Slot1IllegalCompM, which replays slot 1 so it traps as an unpaired
      // instruction; instrfields deliberately does not try to enumerate the HINT rules.
      if (~reset & dut.core.ifu.Issue1D & Slot1RecognizedF & ~dut.core.ifu.IllegalCompInstr1D) begin
        FieldChecks <= FieldChecks + 1;
        // The property that matters is one-sided.  Naming a register the instruction does not touch
        // only makes issue.sv's dependency check refuse a pair it could have taken -- harmless.  *Missing* one
        // permits a dependent pair, which corrupts data silently.  So a nonzero register in the
        // decompressed form must be reported exactly; x0 means no dependency and anything is safe.
        // This also accommodates the HINT encodings, which decompress.sv turns into a nop (see its
        // line 156): instrfields names their registers, the nop touches none.
        // A branch's or store's [11:7] are immediate bits: c.beqz and c.sw report no rd, while their expansions put offset bits there.
        if (~(dut.core.ifu.Instr1D[6:0] inside {7'b1100011, 7'b0100011}) & (dut.core.ifu.Instr1D[11:7] !== 5'b0) & (Slot1RdF !== dut.core.ifu.Instr1D[11:7]))
          $fatal(1, "fieldscheck: Rd under-reported at PC %h: Fetch said x%0d, decompressed writes x%0d (raw %h)",
                 dut.core.ifu.Instr1PCD, Slot1RdF, dut.core.ifu.Instr1D[11:7], dut.core.ifu.Instr1RawD);
        // Only compare rs1 for formats that have one.  LUI, AUIPC and JAL are U- and J-type, so
        // their [19:15] bits are immediate, not a register number -- c.lui decompresses to lui and
        // those bits can be any value.  Likewise [24:20] is rs2 only for R-type, already gated below.
        if (~(dut.core.ifu.Instr1D[6:0] inside {7'b0110111, 7'b0010111, 7'b1101111})
            & (dut.core.ifu.Instr1D[19:15] !== 5'b0) & (Slot1Rs1F !== dut.core.ifu.Instr1D[19:15]))
          $fatal(1, "fieldscheck: Rs1 under-reported at PC %h: Fetch said x%0d, decompressed reads x%0d (raw %h)",
                 dut.core.ifu.Instr1PCD, Slot1Rs1F, dut.core.ifu.Instr1D[19:15], dut.core.ifu.Instr1RawD);
        // Rs2 only exists as a register in the R-type, branch and store expansions; for an OP-IMM
        // expansion those bits are immediate, so comparing them would be meaningless.
        if ((dut.core.ifu.Instr1D[6:0] inside {7'b0110011, 7'b1100011, 7'b0100011}) & (dut.core.ifu.Instr1D[24:20] !== 5'b0)
            & (Slot1Rs2F !== dut.core.ifu.Instr1D[24:20]))
          $fatal(1, "fieldscheck: Rs2 under-reported at PC %h: Fetch said x%0d, decompressed reads x%0d (raw %h)",
                 dut.core.ifu.Instr1PCD, Slot1Rs2F, dut.core.ifu.Instr1D[24:20], dut.core.ifu.Instr1RawD);
        // Memory-ness matters as much as the registers: OneMemOpF is the only thing keeping two
        // accesses off the single load/store unit, so a compressed load that Fetch failed to
        // recognise as memory would let a pair through that the LSU cannot serve.
        if (Slot1MemRWF !== {dut.core.ifu.Instr1D[6:0] == 7'b0000011, dut.core.ifu.Instr1D[6:0] == 7'b0100011})
          $fatal(1, "fieldscheck: MemRW mismatch at PC %h: Fetch said %b, decompressed opcode %h (raw %h)",
                 dut.core.ifu.Instr1PCD, Slot1MemRWF, dut.core.ifu.Instr1D[6:0], dut.core.ifu.Instr1RawD);
      end
    final $display("fieldscheck: %0d slot-1 field extractions verified against the decompressor", FieldChecks);
  end

  // decode1check: when slot 1 does not issue, it comes back as the next slot 0.  Its decode then must
  // match slot 1's: same PC, raw and decompressed bits, source registers, immediate, register reads,
  // and branch/jump/illegal flags.
  begin : decode1check
    logic              AdvanceD;              // Decode is loading a new instruction this cycle
    logic              CheckPending;          // Decode advanced last cycle, so compare now
    logic              Instr1ValidPrev;
    logic [P.XLEN-1:0] Instr1PCPrev, ImmExt1Prev, Slot1R1Prev, Slot1R2Prev;
    logic [31:0]       Instr1RawPrev, Instr1Prev;
    logic [4:0]        Slot1Rs1Prev, Slot1Rs2Prev;
    logic [2:0]        ImmSrc1Prev;
    logic              Branch1Prev, Jump1Prev, Illegal1Prev;
    logic              CompressedNow, Slot0Squashed, Slot1R1Written, R2Written;
    integer            ChecksDone = 0;

    assign AdvanceD = ~reset & ~dut.core.ifu.StallD & ~dut.core.ifu.FlushD;
    always_ff @(posedge clk) begin
      if (AdvanceD) begin                                       // remember slot 1 as Decode is replaced
        Instr1ValidPrev <= dut.core.ifu.Instr1ValidD;
        Instr1PCPrev    <= dut.core.ifu.Instr1PCD;
        Instr1RawPrev   <= dut.core.ifu.Instr1RawD;
        Instr1Prev      <= dut.core.ifu.Instr1D;
        Slot1Rs1Prev       <= dut.core.ieusuper.ieu.Slot1Rs1D;
        Slot1Rs2Prev       <= dut.core.ieusuper.ieu.Slot1Rs2D;
        ImmSrc1Prev     <= dut.core.ieusuper.ieu.Slot1ImmSrcD;
        ImmExt1Prev     <= dut.core.ieusuper.ieu.dp.Slot1ImmExtD;
        Slot1R1Prev        <= dut.core.ieusuper.ieu.dp.Slot1R1D;
        Slot1R2Prev        <= dut.core.ieusuper.ieu.dp.Slot1R2D;
        Branch1Prev     <= dut.core.ieusuper.ieu.Slot1BranchD;
        Jump1Prev       <= dut.core.ieusuper.ieu.Slot1JumpD;
        Illegal1Prev    <= dut.core.ieusuper.ieu.Slot1IllegalBaseInstrD;
        CheckPending    <= 1'b1;
      end else CheckPending <= 1'b0;
      // fence.i / I$ invalidate: memory may have changed, so the remembered slot 1 is stale
      if (dut.core.ifu.CSRWriteFenceM | dut.core.ifu.InvalidateICacheM) Instr1ValidPrev <= 1'b0;
    end

    assign CompressedNow = ~&dut.core.ifu.InstrRawD[1:0];
    assign Slot0Squashed = dut.core.ifu.IllegalIEUFPUInstrD;    // slot 0's controls are zeroed for an illegal instruction; slot 1's are not
    // a writeback in between the two reads changes the register file, so skip that operand
    assign Slot1R1Written = ((dut.core.ieusuper.ieu.Slot0RegWriteW  & (dut.core.ieusuper.ieu.Slot0RdW  == Slot1Rs1Prev)) |
                        (dut.core.ieusuper.ieu.Slot1RegWriteW & (dut.core.ieusuper.ieu.Slot1RdW == Slot1Rs1Prev))) & (Slot1Rs1Prev != 0);
    assign R2Written = ((dut.core.ieusuper.ieu.Slot0RegWriteW  & (dut.core.ieusuper.ieu.Slot0RdW  == Slot1Rs2Prev)) |
                        (dut.core.ieusuper.ieu.Slot1RegWriteW & (dut.core.ieusuper.ieu.Slot1RdW == Slot1Rs2Prev))) & (Slot1Rs2Prev != 0);

    always_ff @(posedge clk)
      if (CheckPending & Instr1ValidPrev & (dut.core.ifu.PCD == Instr1PCPrev)) begin
        ChecksDone <= ChecksDone + 1;
        if (CompressedNow ? (Instr1RawPrev[15:0] != dut.core.ifu.InstrRawD[15:0]) : (Instr1RawPrev != dut.core.ifu.InstrRawD))
          $fatal(1, "decode1check: raw mismatch at PC %h: slot 1 %h, slot 0 %h", dut.core.ifu.PCD, Instr1RawPrev, dut.core.ifu.InstrRawD);
        if (Instr1Prev != dut.core.ifu.InstrD)
          $fatal(1, "decode1check: decompressed mismatch at PC %h: slot 1 %h, slot 0 %h", dut.core.ifu.PCD, Instr1Prev, dut.core.ifu.InstrD);
        if ({Slot1Rs1Prev, Slot1Rs2Prev} != {dut.core.ieusuper.ieu.Slot0Rs1D, dut.core.ieusuper.ieu.Slot0Rs2D})
          $fatal(1, "decode1check: Rs1/Rs2 mismatch at PC %h: slot 1 x%0d/x%0d, slot 0 x%0d/x%0d", dut.core.ifu.PCD, Slot1Rs1Prev, Slot1Rs2Prev, dut.core.ieusuper.ieu.Slot0Rs1D, dut.core.ieusuper.ieu.Slot0Rs2D);
        if ({Branch1Prev, Jump1Prev, Illegal1Prev} != {dut.core.ieusuper.ieu.Slot0BranchD, dut.core.ieusuper.ieu.Slot0JumpD, dut.core.ieusuper.ieu.Slot0IllegalBaseInstrD})
          $fatal(1, "decode1check: branch/jump/illegal mismatch at PC %h: slot 1 %b, slot 0 %b", dut.core.ifu.PCD, {Branch1Prev, Jump1Prev, Illegal1Prev}, {dut.core.ieusuper.ieu.Slot0BranchD, dut.core.ieusuper.ieu.Slot0JumpD, dut.core.ieusuper.ieu.Slot0IllegalBaseInstrD});
        if (~Slot0Squashed & ({ImmSrc1Prev, ImmExt1Prev} != {dut.core.ieusuper.ieu.Slot0ImmSrcD, dut.core.ieusuper.ieu.dp.Slot0ImmExtD}))
          $fatal(1, "decode1check: immediate mismatch at PC %h: slot 1 src %b ext %h, slot 0 src %b ext %h", dut.core.ifu.PCD, ImmSrc1Prev, ImmExt1Prev, dut.core.ieusuper.ieu.Slot0ImmSrcD, dut.core.ieusuper.ieu.dp.Slot0ImmExtD);
        if (~Slot1R1Written & (Slot1R1Prev != dut.core.ieusuper.ieu.dp.Slot0R1D))
          $fatal(1, "decode1check: R1 mismatch at PC %h (x%0d): slot 1 %h, slot 0 %h", dut.core.ifu.PCD, Slot1Rs1Prev, Slot1R1Prev, dut.core.ieusuper.ieu.dp.Slot0R1D);
        if (~R2Written & (Slot1R2Prev != dut.core.ieusuper.ieu.dp.R2D))
          $fatal(1, "decode1check: R2 mismatch at PC %h (x%0d): slot 1 %h, slot 0 %h", dut.core.ifu.PCD, Slot1Rs2Prev, Slot1R2Prev, dut.core.ieusuper.ieu.dp.R2D);
      end

    final $display("decode1check: %0d slot-1 decodes verified against slot 0", ChecksDone);
  end

  // Report how often the two slots actually issue together.  This is the headline number for the
  // superscalar work: it bounds the speedup the issue rules currently allow.
  begin : issuerate
    integer Retired = 0, RetiredPaired = 0;
    always_ff @(posedge clk)
      if (~reset & dut.core.InstrValidM & ~dut.core.ifu.StallW & ~dut.core.ifu.FlushW) begin
        Retired <= Retired + 1;
        // Not Slot1IssueM alone: a replayed slot 1 is still in Memory but has not retired, and will be
        // counted when it runs again on its own.
        if (dut.core.ifu.Issue1M & ~dut.core.Slot1ReplayM) RetiredPaired <= RetiredPaired + 1;
      end
    final
      if (Retired > 0)
        $display("issuerate: %0d instructions retired, %0d of them paired (%0d%% of cycles dual-issued)",
                 Retired + RetiredPaired, RetiredPaired, (100 * RetiredPaired) / Retired);
  end

  // Cycles that issue nothing are either stalls or flushes.  Attribute them to a cause so a change
  // that pairs more instructions but runs slower can be diagnosed rather than guessed at.
  begin : overhead
    integer Cycles = 0, Slot0StallCount = 0, Slot1StallCount = 0, StallOther = 0, FlushMispredict = 0, Kills = 0;
    integer Replays = 0, Slot1Mem = 0;   // slot 1 memory operations, and how many had to be replayed
    integer Slot1LoadUse = 0, BundleStore = 0;  // the two bundle-level memory hazards, to confirm they fire
    integer Replay1Ld = 0, Replay1St = 0;   // which kind of slot 1 memory operation had to be replayed
    integer BrWithMem1 = 0;                 // taken branch in slot 0 alongside a memory operation in slot 1
    integer ReplayStoreLeak = 0;            // a replayed slot 1 store that the LSU was not told to cancel

    // Why a pair was refused.  Each counter records cycles where one term of Slot1IssueF was the ONLY
    // thing holding the pair back, so it reads as the marginal headroom of fixing that term alone
    // rather than as a raw tally of a term that was one blocker among several.
    integer PairOpportunity = 0;            // slot 1 held a complete instruction but the pair was refused
    integer Slot1BlockBranch = 0;               // ... solely because slot 1 was a branch or jump
    integer BlockBranch1Aligned = 0;        // ... and the bundle was 8-byte aligned, so a block-indexed BTB would see it
    integer BlockCompressed = 0;            // ... solely because either slot was compressed
    integer BlockDep = 0;                   // ... solely because slot 1 depended on slot 0
    integer Slot0Block = 0;                 // ... solely because of slot 0 (predicted taken, jump, SYSTEM, fence)
    integer BlockOneMem = 0;                // ... solely because both slots wanted the load/store unit
    integer AnyCompressed = 0;              // ... compressed was A blocker, not necessarily the only one
    integer AnyDep = 0;                     // ... likewise for the dependency check
    integer Slot1BlockJump = 0;                 // ... solely because slot 1 was a jal/jalr (out of scope: the RAS)
    integer Slot1BlockMDU = 0;                  // ... solely because slot 1 was a divide (slot 1 has no divider)
    integer BlockOneMdu = 0;                // ... solely because both slots wanted the multiply/divide unit
    integer Slot1Mul = 0;                       // slot 1 multiplies that committed
    integer Slot1Div = 0;                       // slot 1 divides that committed
    integer Slot1KilledDiv = 0;                 // slot 1 divides in Execute beside a taken branch (must be 0)
    integer Slot1MulUse = 0;                    // cycles stalled because a slot 1 multiply's product was not ready
    integer DepSlot1Load = 0, DepSameRdOnly = 0, DepSameRd = 0, DepSlot0Late = 0, DepSlot1Op = 0; // dependency blocks: same rd, slot 0 result late, slot 1 not a late-ALU op
    integer LateBr = 0, LateBrWrong = 0;   // branches resolved in Memory, and how many fetch got wrong
    integer Slot1Late = 0;                      // bundles whose slot 1 executed on the late ALU
    integer Fused = 0, Unfused = 0;         // indexed-load fusions retired / replayed unfused after a fault
    integer Slot1LateUse = 0;                   // cycles stalled because a late slot 1's result was not ready
    integer Slot0BlockUnrec = 0;                // ... solely because SLOT 0's encoding is not in instrfields
    integer Slot1BlockUnrec = 0;                // ... solely because SLOT 1's is
    logic Slot1CfiF, Slot1BrF, Slot1JmpF, Refused;
    assign Slot1BrF    = (dut.core.ifu.dualissue.issue.Slot1OpF == 7'b1100011);   // branch
    assign Slot1JmpF   = (dut.core.ifu.dualissue.issue.Slot1OpF == 7'b1101111)    // jal
                   | (dut.core.ifu.dualissue.issue.Slot1OpF == 7'b1100111);   // jalr
    assign Slot1CfiF   = Slot1BrF | Slot1JmpF;
    assign Refused = dut.core.ifu.dualissue.issue.Instr1ValidF & ~dut.core.ifu.Issue1F;

    logic Slot1Stall;
    // The slot 1 hazard only costs anything when slot 0 was not already stalling for its own reasons
    assign Slot1Stall = dut.core.ieusuper.ieu.Slot1IssueD & dut.core.ieusuper.ieu.Slot1StructuralStallD
                        & ~dut.core.ieusuper.ieu.Slot0StructuralStallD;
    always_ff @(posedge clk)
      if (~reset) begin
        Cycles <= Cycles + 1;
        if (dut.core.StallD) begin
          if (dut.core.ieusuper.ieu.Slot0StructuralStallD) Slot0StallCount <= Slot0StallCount + 1;
          else if (Slot1Stall)                Slot1StallCount <= Slot1StallCount + 1;
          else                                StallOther <= StallOther + 1;
        end
        // "Solely" means every other term of Slot1IssueF was satisfied, so this one term is what cost
        // the pair.  A cycle blocked by two terms is counted in neither, which is the point: fixing
        // one of them would not have paired it.
        if (Refused) begin
          PairOpportunity <= PairOpportunity + 1;
          if (~dut.core.ifu.dualissue.issue.Slot1CanPairF & Slot1CfiF
              & dut.core.ifu.dualissue.issue.BothRecognizedF & dut.core.ifu.dualissue.issue.Slot0CanPairF
              & dut.core.ifu.dualissue.issue.DependencyOKF    & dut.core.ifu.dualissue.issue.OneMemOpF & dut.core.ifu.dualissue.issue.OneMduOpF) begin
            if (Slot1BrF) begin
              Slot1BlockBranch <= Slot1BlockBranch + 1;
              if (~dut.core.ifu.PCF[2]) BlockBranch1Aligned <= BlockBranch1Aligned + 1;
            end else Slot1BlockJump <= Slot1BlockJump + 1;
          end
          // A slot 1 divide is refused by ~MExtF inside Slot1CanPairF, so it needs its own attribution:
          // it is not a branch, a jump, compressed, a dependency or a memory clash.  Multiplies pair, so
          // since slot 1 multiplies were admitted this counts divides only.
          if (~dut.core.ifu.dualissue.issue.Slot1CanPairF & dut.core.ifu.dualissue.issue.MExtF & ~Slot1CfiF
              & dut.core.ifu.dualissue.issue.BothRecognizedF & dut.core.ifu.dualissue.issue.Slot0CanPairF
              & dut.core.ifu.dualissue.issue.DependencyOKF   & dut.core.ifu.dualissue.issue.OneMemOpF & dut.core.ifu.dualissue.issue.OneMduOpF)
            Slot1BlockMDU <= Slot1BlockMDU + 1;
          if (~dut.core.ifu.dualissue.issue.OneMduOpF
              & dut.core.ifu.dualissue.issue.BothRecognizedF & dut.core.ifu.dualissue.issue.Slot0CanPairF
              & dut.core.ifu.dualissue.issue.Slot1CanPairF     & dut.core.ifu.dualissue.issue.DependencyOKF & dut.core.ifu.dualissue.issue.OneMemOpF)
            BlockOneMdu <= BlockOneMdu + 1;
          if (~dut.core.ifu.dualissue.issue.BothRecognizedF) AnyCompressed <= AnyCompressed + 1;
          if (~dut.core.ifu.dualissue.issue.DependencyOKF)      AnyDep        <= AnyDep + 1;
          if (~dut.core.ifu.dualissue.issue.BothRecognizedF
              & dut.core.ifu.dualissue.issue.Slot0CanPairF & dut.core.ifu.dualissue.issue.Slot1CanPairF
              & dut.core.ifu.dualissue.issue.DependencyOKF & dut.core.ifu.dualissue.issue.OneMemOpF & dut.core.ifu.dualissue.issue.OneMduOpF) begin
            BlockCompressed <= BlockCompressed + 1;
            // Which slot's encoding instrfields failed to recognise.  A gap in slot 0 is pure
            // conservatism -- slot 0 executes everything it always did -- so it bounds what the
            // class-split change would recover without any datapath work.
            if (~dut.core.ifu.dualissue.issue.Slot0RecognizedF) Slot0BlockUnrec <= Slot0BlockUnrec + 1;
            if (~dut.core.ifu.dualissue.issue.Slot1RecognizedF) Slot1BlockUnrec <= Slot1BlockUnrec + 1;
          end
          if (~dut.core.ifu.dualissue.issue.DependencyOKF
              & dut.core.ifu.dualissue.issue.BothRecognizedF & dut.core.ifu.dualissue.issue.Slot0CanPairF
              & dut.core.ifu.dualissue.issue.Slot1CanPairF    & dut.core.ifu.dualissue.issue.OneMemOpF & dut.core.ifu.dualissue.issue.OneMduOpF)
          begin
            BlockDep <= BlockDep + 1;
            // Why the late ALU could not take it.  Not exclusive: a pair can fail several ways.
            if (dut.core.ifu.dualissue.issue.SameRdF)                                  DepSameRd   <= DepSameRd + 1;
            // ... and how many of those were refused only for the shared destination
            if (dut.core.ifu.dualissue.issue.SameRdF & (~dut.core.ifu.dualissue.issue.SrcDepF |
                (dut.core.ifu.dualissue.issue.Slot0EarlyF & dut.core.ifu.dualissue.issue.Slot1LateOKF))) DepSameRdOnly <= DepSameRdOnly + 1;
            if (dut.core.ifu.dualissue.issue.SrcDepF & ~dut.core.ifu.dualissue.issue.Slot0EarlyF)  DepSlot0Late <= DepSlot0Late + 1;
            if (dut.core.ifu.dualissue.issue.SrcDepF & ~dut.core.ifu.dualissue.issue.Slot1LateOKF) DepSlot1Op  <= DepSlot1Op + 1;
            // ... of which a slot 1 load whose address comes from a slot 0 ALU result: what a late
            // address into the LSU could take
            if (dut.core.ifu.dualissue.issue.SrcDepF & ~dut.core.ifu.dualissue.issue.SameRdF & dut.core.ifu.dualissue.issue.Slot0EarlyF
                & dut.core.ifu.dualissue.issue.Slot1MemRWF[1])                                DepSlot1Load <= DepSlot1Load + 1;
          end
          if (~dut.core.ifu.dualissue.issue.Slot0CanPairF
              & dut.core.ifu.dualissue.issue.BothRecognizedF & dut.core.ifu.dualissue.issue.Slot1CanPairF
              & dut.core.ifu.dualissue.issue.DependencyOKF     & dut.core.ifu.dualissue.issue.OneMemOpF & dut.core.ifu.dualissue.issue.OneMduOpF)
            Slot0Block <= Slot0Block + 1;
          if (~dut.core.ifu.dualissue.issue.OneMemOpF
              & dut.core.ifu.dualissue.issue.BothRecognizedF & dut.core.ifu.dualissue.issue.Slot0CanPairF
              & dut.core.ifu.dualissue.issue.Slot1CanPairF     & dut.core.ifu.dualissue.issue.DependencyOKF & dut.core.ifu.dualissue.issue.OneMduOpF)
            BlockOneMem <= BlockOneMem + 1;
        end
        if (dut.core.ifu.BPWrongE)                             FlushMispredict <= FlushMispredict + 1;
        if (dut.core.ifu.Kill1E & dut.core.ifu.Issue1E)         Kills <= Kills + 1;
        if (dut.core.Slot1MemM & ~dut.core.StallM)                  Slot1Mem <= Slot1Mem + 1;
        if (dut.core.Slot1ReplayM & ~dut.core.StallM)               Replays <= Replays + 1;
        if (dut.core.ieusuper.ieu.Slot1SlowStallD & dut.core.ieusuper.ieu.Slot1MemRWE[1] & ~dut.core.StallE)  Slot1LoadUse    <= Slot1LoadUse + 1;
        if (dut.core.ieusuper.ieu.Slot1SlowStallD & dut.core.ieusuper.ieu.Slot1MDUActiveE & ~dut.core.StallE)  Slot1MulUse     <= Slot1MulUse + 1;
        if (dut.core.ieusuper.ieu.Slot1SlowStallD & dut.core.ieusuper.ieu.Slot1LateE & ~dut.core.StallE)  Slot1LateUse    <= Slot1LateUse + 1;
        if (dut.core.LateBrM & ~dut.core.StallM & ~dut.core.FlushW) begin
          LateBr <= LateBr + 1;
          if (dut.core.LateBrWrongM) LateBrWrong <= LateBrWrong + 1;
        end
        if (dut.core.ieusuper.ieu.dp.Slot1LateM & dut.core.ifu.Issue1M & ~dut.core.StallM & ~dut.core.FlushM) Slot1Late <= Slot1Late + 1;
        // A replay flushes Memory itself, so it is counted without the ~FlushM qualifier.
        if (dut.core.FuseM & ~dut.core.StallM & dut.core.Slot1ReplayM)              Unfused <= Unfused + 1;
        else if (dut.core.FuseM & ~dut.core.StallM & ~dut.core.FlushM)          Fused   <= Fused + 1;
        if (dut.core.ieusuper.ieu.Slot1MduM & dut.core.ifu.Issue1M & ~dut.core.StallM & ~dut.core.FlushM) begin
          if (dut.core.ieusuper.ieu.MDUFunct3M[2]) Slot1Div <= Slot1Div + 1;
          else                            Slot1Mul <= Slot1Mul + 1;
        end
        // The divider acts as soon as it starts, so a slot 1 divide must never share Execute with a
        // slot 0 branch that resolves taken: the divide would run for an instruction that is then
        // squashed.  issue.sv refuses that pair; this catches anyone relaxing the rule.
        if (dut.core.ieusuper.ieu.Slot1MduE & dut.core.ieusuper.ieu.Slot1IntDivE & dut.core.PCSrcE) begin
          Slot1KilledDiv <= Slot1KilledDiv + 1;
          $error("slot 1 divide in Execute beside a taken slot 0 branch");
        end
        if (dut.core.ieusuper.ieu.BundleStoreStallD & ~dut.core.StallE)  BundleStore <= BundleStore + 1;
        if (dut.core.Slot1ReplayM & ~dut.core.StallM & dut.core.ieusuper.ieu.Slot1MemRWM[1]) Replay1Ld <= Replay1Ld + 1;
        if (dut.core.Slot1ReplayM & ~dut.core.StallM & dut.core.ieusuper.ieu.Slot1MemRWM[0]) Replay1St <= Replay1St + 1;
        if (dut.core.PCSrcE & (|dut.core.ieusuper.ieu.Slot1MemRWE) & ~dut.core.StallE)   BrWithMem1 <= BrWithMem1 + 1;
        // A replayed slot 1 store must never reach memory: it is refetched and traps, so the handler has to
        // find state unmodified.  A replay withholds FlushW so slot 0 can commit.  A TLB fault cancels the
        // write through LSUFlushW (SelfFaultM in lsu.sv).  A walker-reported fault never presents the store,
        // since SelHPTW gives the walker the LSU's request.  This must never fire.
        if (dut.core.Slot1ReplayM & dut.core.Slot1MemM & dut.core.ieusuper.ieu.Slot1MemRWM[0] & ~dut.core.lsu.LSUFlushW & ~dut.core.lsu.SelHPTW) begin
          ReplayStoreLeak <= ReplayStoreLeak + 1;
          $error("replayed slot 1 store was not cancelled at the LSU: the write will reach memory");
        end
      end
    // Brainstorming breakdowns (measurement only).
    integer Slot0Jump = 0, Slot0PredTaken = 0, Slot0System = 0, Slot0Fence = 0;   // why slot 0 could not carry a partner
    integer Slot1DepMul = 0, DepSlot1Other = 0;                              // dependent slot 1 the late ALU lacks
    integer Slot0LateUse = 0, LateUseSlot1Only = 0, LateUseSlot1OnlyAlu = 0;    // late-use stall: who consumed
    integer Slot0LoadUse = 0, LoadUseSlot1Only = 0, LoadUseSlot1OnlyAlu = 0;    // load-use stall: who consumed
    logic [6:0] Slot1OpD; logic [6:0] F7_1D; logic Slot1BaseAluD;
    logic Slot0LoadUseD, Slot1LoadUseD, Slot0LateUseD, Slot1LateUseD;
    assign Slot1OpD  = dut.core.ieusuper.ieu.Slot1InstrD[6:0];
    assign F7_1D = dut.core.ieusuper.ieu.Slot1InstrD[31:25];
    // Slot 1 in Decode is an operation a late ALU could do (approximate: base OP/OP-IMM forms)
    assign Slot1BaseAluD = (Slot1OpD == 7'b0010011) | (Slot1OpD == 7'b0011011) |
                        (((Slot1OpD == 7'b0110011) | (Slot1OpD == 7'b0111011)) & ((F7_1D == 7'b0) | (F7_1D == 7'b0100000)));
    assign Slot0LoadUseD = (dut.core.ieusuper.ieu.c.MemReadE & (dut.core.ieusuper.ieu.Slot0RdE != 0) &
                         ((dut.core.ieusuper.ieu.Slot0Rs1D == dut.core.ieusuper.ieu.Slot0RdE) | (dut.core.ieusuper.ieu.Slot0Rs2D == dut.core.ieusuper.ieu.Slot0RdE))) |
                        (dut.core.ieusuper.ieu.Slot1MemRWE[1] & (dut.core.ieusuper.ieu.Slot1RdE != 0) &
                         ((dut.core.ieusuper.ieu.Slot0Rs1D == dut.core.ieusuper.ieu.Slot1RdE) | (dut.core.ieusuper.ieu.Slot0Rs2D == dut.core.ieusuper.ieu.Slot1RdE)));
    assign Slot1LoadUseD = dut.core.ieusuper.ieu.Slot1IssueD &
                        ((dut.core.ieusuper.ieu.c.MemReadE & (dut.core.ieusuper.ieu.Slot0RdE != 0) &
                          ((dut.core.ieusuper.ieu.Slot1Rs1D == dut.core.ieusuper.ieu.Slot0RdE) | (dut.core.ieusuper.ieu.Slot1Rs2D == dut.core.ieusuper.ieu.Slot0RdE))) |
                         (dut.core.ieusuper.ieu.Slot1MemRWE[1] & (dut.core.ieusuper.ieu.Slot1RdE != 0) &
                          ((dut.core.ieusuper.ieu.Slot1Rs1D == dut.core.ieusuper.ieu.Slot1RdE) | (dut.core.ieusuper.ieu.Slot1Rs2D == dut.core.ieusuper.ieu.Slot1RdE))));
    assign Slot0LateUseD = dut.core.ieusuper.ieu.Slot1LateE & (dut.core.ieusuper.ieu.Slot1RdE != 0) &
                        ((dut.core.ieusuper.ieu.Slot0Rs1D == dut.core.ieusuper.ieu.Slot1RdE) | (dut.core.ieusuper.ieu.Slot0Rs2D == dut.core.ieusuper.ieu.Slot1RdE));
    assign Slot1LateUseD = dut.core.ieusuper.ieu.Slot1LateE & dut.core.ieusuper.ieu.Slot1IssueD & (dut.core.ieusuper.ieu.Slot1RdE != 0) &
                        ((dut.core.ieusuper.ieu.Slot1Rs1D == dut.core.ieusuper.ieu.Slot1RdE) | (dut.core.ieusuper.ieu.Slot1Rs2D == dut.core.ieusuper.ieu.Slot1RdE));
    always_ff @(posedge clk)
      if (~reset) begin
        if (Refused & ~dut.core.ifu.dualissue.issue.Slot0CanPairF
            & dut.core.ifu.dualissue.issue.BothRecognizedF & dut.core.ifu.dualissue.issue.Slot1CanPairF
            & dut.core.ifu.dualissue.issue.DependencyOKF & dut.core.ifu.dualissue.issue.OneMemOpF & dut.core.ifu.dualissue.issue.OneMduOpF) begin
          if ((dut.core.ifu.dualissue.issue.Slot0OpF == 7'b1101111) | (dut.core.ifu.dualissue.issue.Slot0OpF == 7'b1100111)) Slot0Jump <= Slot0Jump + 1;
          else if (dut.core.ifu.dualissue.issue.BPPCSrcF)                                                  Slot0PredTaken <= Slot0PredTaken + 1;
          else if (dut.core.ifu.dualissue.issue.Slot0OpF == 7'b1110011)                                         Slot0System <= Slot0System + 1;
          else                                                                                    Slot0Fence <= Slot0Fence + 1;
        end
        if (Refused & ~dut.core.ifu.dualissue.issue.DependencyOKF & dut.core.ifu.dualissue.issue.BothRecognizedF
            & dut.core.ifu.dualissue.issue.Slot0CanPairF & dut.core.ifu.dualissue.issue.Slot1CanPairF
            & dut.core.ifu.dualissue.issue.OneMemOpF & dut.core.ifu.dualissue.issue.OneMduOpF
            & dut.core.ifu.dualissue.issue.SrcDepF & ~dut.core.ifu.dualissue.issue.SameRdF & dut.core.ifu.dualissue.issue.Slot0EarlyF
            & ~dut.core.ifu.dualissue.issue.Slot1LateOKF & ~dut.core.ifu.dualissue.issue.Slot1MemRWF[1]) begin
          if (dut.core.ifu.dualissue.issue.MExtF) Slot1DepMul <= Slot1DepMul + 1;
          else                          DepSlot1Other <= DepSlot1Other + 1;
        end
        if (dut.core.StallD & ~dut.core.StallE & ~dut.core.FlushD) begin
          if (Slot0LoadUseD) Slot0LoadUse <= Slot0LoadUse + 1;
          else if (Slot1LoadUseD) begin
            LoadUseSlot1Only <= LoadUseSlot1Only + 1;
            if (Slot1BaseAluD) LoadUseSlot1OnlyAlu <= LoadUseSlot1OnlyAlu + 1;
          end
          if (Slot0LateUseD) Slot0LateUse <= Slot0LateUse + 1;
          else if (Slot1LateUseD) begin
            LateUseSlot1Only <= LateUseSlot1Only + 1;
            if (Slot1BaseAluD) LateUseSlot1OnlyAlu <= LateUseSlot1OnlyAlu + 1;
          end
        end
      end
    final
      $display("brainstorm: slot0-unpairable jump=%0d predtaken=%0d system=%0d fence=%0d | dep slot1 not late: mul=%0d other(bitmanip)=%0d | loaduse consumer slot0=%0d slot1only=%0d (base ALU %0d) | lateuse consumer slot0=%0d slot1only=%0d (base ALU %0d)",
               Slot0Jump, Slot0PredTaken, Slot0System, Slot0Fence, Slot1DepMul, DepSlot1Other, Slot0LoadUse, LoadUseSlot1Only, LoadUseSlot1OnlyAlu, Slot0LateUse, LateUseSlot1Only, LateUseSlot1OnlyAlu);

    // Could slot 0's load-use consumer have used a shared late ALU?  Upper bounds, per stall cycle.
    integer Slot0LU_Alu = 0, Slot0LU_AluConflict = 0, Slot0LU_StoreData = 0, Slot0LU_Branch = 0, Slot0LU_Other = 0;
    logic [6:0] Slot0OpD; logic [6:0] F7_0D; logic Slot0BaseAluD, Slot0LdRs1, LdRs2, Slot1WantsLate;
    logic [4:0] Rs1_0D, Rs2_0D;
    assign Slot0OpD  = dut.core.ieusuper.ieu.Slot0InstrD[6:0];
    assign F7_0D = dut.core.ieusuper.ieu.Slot0InstrD[31:25];
    assign Rs1_0D = dut.core.ieusuper.ieu.Slot0Rs1D;
    assign Rs2_0D = dut.core.ieusuper.ieu.Slot0Rs2D;
    assign Slot0BaseAluD = (Slot0OpD == 7'b0010011) | (Slot0OpD == 7'b0011011) |
                        (((Slot0OpD == 7'b0110011) | (Slot0OpD == 7'b0111011)) & ((F7_0D == 7'b0) | (F7_0D == 7'b0100000)));
    // Which of slot 0's sources are a load's destination in Execute (either slot)
    assign Slot0LdRs1 = (dut.core.ieusuper.ieu.c.MemReadE & (dut.core.ieusuper.ieu.Slot0RdE != 0) & (Rs1_0D == dut.core.ieusuper.ieu.Slot0RdE)) |
                   (dut.core.ieusuper.ieu.Slot1MemRWE[1] & (dut.core.ieusuper.ieu.Slot1RdE != 0) & (Rs1_0D == dut.core.ieusuper.ieu.Slot1RdE));
    assign LdRs2 = (dut.core.ieusuper.ieu.c.MemReadE & (dut.core.ieusuper.ieu.Slot0RdE != 0) & (Rs2_0D == dut.core.ieusuper.ieu.Slot0RdE)) |
                   (dut.core.ieusuper.ieu.Slot1MemRWE[1] & (dut.core.ieusuper.ieu.Slot1RdE != 0) & (Rs2_0D == dut.core.ieusuper.ieu.Slot1RdE));
    // Slot 1 of the same bundle also needs the one late ALU: it reads slot 0, or it is a load-use consumer itself
    assign Slot1WantsLate = dut.core.ieusuper.ieu.Slot1IssueD & (dut.core.ieusuper.ieu.Slot1LateAD | dut.core.ieusuper.ieu.Slot1LateBD | Slot1LoadUseD);
    always_ff @(posedge clk)
      if (~reset & dut.core.StallD & ~dut.core.StallE & ~dut.core.FlushD & Slot0LoadUseD) begin
        if (Slot0BaseAluD) begin
          if (Slot1WantsLate) Slot0LU_AluConflict <= Slot0LU_AluConflict + 1;
          else             Slot0LU_Alu <= Slot0LU_Alu + 1;
        end
        else if ((Slot0OpD == 7'b0100011) & LdRs2 & ~Slot0LdRs1) Slot0LU_StoreData <= Slot0LU_StoreData + 1;
        else if (Slot0OpD == 7'b1100011)                    Slot0LU_Branch <= Slot0LU_Branch + 1;
        else                                            Slot0LU_Other <= Slot0LU_Other + 1;
      end
    // Of those, how often the next bundle reads the ALU op's result: a shared late ALU would only move
    // that stall one bundle later.
    integer Slot0LU_NextDep = 0, Slot0LU_Seen = 0;
    logic Cand, CandLeft; logic [4:0] CandRd;
    always_ff @(posedge clk)
      if (reset) begin Cand <= 0; CandLeft <= 0; end
      else begin
        if (dut.core.StallD & ~dut.core.StallE & ~dut.core.FlushD & Slot0LoadUseD & Slot0BaseAluD & ~Slot1WantsLate) begin
          Cand <= 1; CandRd <= dut.core.ieusuper.ieu.Slot0InstrD[11:7];
        end else if (Cand & ~dut.core.StallD) begin Cand <= 0; CandLeft <= 1; end
        if (CandLeft & ~dut.core.FlushD & dut.core.ifu.InstrValidD) begin
          CandLeft <= 0; Slot0LU_Seen <= Slot0LU_Seen + 1;
          if ((CandRd != 0) & ((dut.core.ieusuper.ieu.Slot0Rs1D == CandRd) | (dut.core.ieusuper.ieu.Slot0Rs2D == CandRd) |
              (dut.core.ieusuper.ieu.Slot1IssueD & ((dut.core.ieusuper.ieu.Slot1Rs1D == CandRd) | (dut.core.ieusuper.ieu.Slot1Rs2D == CandRd)))))
            Slot0LU_NextDep <= Slot0LU_NextDep + 1;
        end else if (CandLeft & dut.core.FlushD) CandLeft <= 0;
      end
    // Load-dependent branches: how many were mispredicted anyway.  Resolving these in Memory from the
    // load data would remove the stall for the rest, at one extra cycle on each of these.
    integer LdBrSeen = 0, LdBrWrong = 0;
    logic BrCand, BrInE;
    always_ff @(posedge clk)
      if (reset) begin BrCand <= 0; BrInE <= 0; end
      else begin
        BrInE <= 0;
        if (dut.core.StallD & ~dut.core.StallE & ~dut.core.FlushD & Slot0LoadUseD & (Slot0OpD == 7'b1100011)) BrCand <= 1;
        else if (BrCand & ~dut.core.StallD) begin BrCand <= 0; BrInE <= ~dut.core.FlushD; end
        if (BrInE & ~dut.core.StallE) begin
          LdBrSeen <= LdBrSeen + 1;
          if (dut.core.ifu.BPWrongE) LdBrWrong <= LdBrWrong + 1;
        end
      end
    final $display("load-dependent branches: %0d reached Execute, %0d mispredicted", LdBrSeen, LdBrWrong);
    final $display("slot0 load-use ALU candidates: next bundle reads its result in %0d of %0d", Slot0LU_NextDep, Slot0LU_Seen);
    final
      $display("slot0 load-use: base ALU=%0d (+%0d where slot 1 also needs the late ALU) | store data only=%0d | branch=%0d | other (load/store address, jalr, ...)=%0d",
               Slot0LU_Alu, Slot0LU_AluConflict, Slot0LU_StoreData, Slot0LU_Branch, Slot0LU_Other);

    // minstret must equal the number of instructions actually committed.  Both count from reset and
    // use the same condition, so any difference is the counter being wrong -- which matters because
    // a slot 1 abandoned in Execute must not be counted as retired.
    integer Committed = 0;
    always_ff @(posedge clk)
      if (~reset & dut.core.InstrValidM & ~dut.core.StallW & ~dut.core.FlushW)
        Committed <= Committed + 1 + ((dut.core.ifu.Issue1M & ~dut.core.Slot1ReplayM & ~(dut.core.LateBrWrongM & ~dut.core.LateBr1M)) ? 1 : 0);

    final begin
      $display("overhead: %0d cycles | stall slot0=%0d slot1=%0d other=%0d | mispredict=%0d | slot1 kills=%0d | slot1 mem=%0d replays=%0d | slot1 mul=%0d div=%0d | hazards: loaduse1=%0d muluse1=%0d bundlestore=%0d | replay ld=%0d st=%0d | branch+slot1mem=%0d | replay store leaks=%0d (must be 0) | killed slot1 divs=%0d (must be 0)",
               Cycles, Slot0StallCount, Slot1StallCount, StallOther, FlushMispredict, Kills, Slot1Mem, Replays, Slot1Mul, Slot1Div, Slot1LoadUse, Slot1MulUse, BundleStore, Replay1Ld, Replay1St, BrWithMem1, ReplayStoreLeak, Slot1KilledDiv);
      $display("pairing refused: %0d opportunities | sole cause: branch in slot1=%0d (8B-aligned=%0d) jump in slot1=%0d div in slot1=%0d compressed=%0d dependency=%0d slot0=%0d onemem=%0d onemdu=%0d (unrec slot0=%0d slot1=%0d) | any-cause: compressed=%0d dependency=%0d",
               PairOpportunity, Slot1BlockBranch, BlockBranch1Aligned, Slot1BlockJump, Slot1BlockMDU, BlockCompressed, BlockDep, Slot0Block, BlockOneMem, BlockOneMdu, Slot0BlockUnrec, Slot1BlockUnrec, AnyCompressed, AnyDep);
      $display("late branch: resolved in Memory=%0d, of which fetch went the wrong way=%0d", LateBr, LateBrWrong);
      $display("late ALU: slot1 late=%0d | lateuse1 stalls=%0d | dependency still refused: same rd=%0d (only cause %0d) slot0 not ALU=%0d slot1 not late op=%0d (dependent load after ALU op=%0d)",
               Slot1Late, Slot1LateUse, DepSameRd, DepSameRdOnly, DepSlot0Late, DepSlot1Op, DepSlot1Load);
      $display("fusion: indexed loads fused=%0d, replayed unfused after a fault=%0d", Fused, Unfused);
      if (P.ZICSR_SUPPORTED)
        $display("minstret check: committed=%0d minstret=%0d %s", Committed,
                 dut.core.priv.priv.csr.counters.HPMCOUNTER_REGW[2],
                 (Committed == dut.core.priv.priv.csr.counters.HPMCOUNTER_REGW[2]) ? "MATCH" : "*** MISMATCH ***");
    end
  end
