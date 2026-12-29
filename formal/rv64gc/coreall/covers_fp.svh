// covers_fp.svh: runs from reset that must exist: floating point
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

  logic       LastCvt;                                              // the last instruction was a conversion to an integer
  logic [5:0] LastF;                                                // the FP register that it wrote; [5] is 1 if it wrote none
  always_ff @(posedge clk)
    if (reset)       {LastCvt, LastF} <= 7'b0100000;
    else if (Commit) {LastCvt, LastF} <= {FpM & to_int(SInstrM) & ~TrapM, ~FpDM.WritesF, RdM};
  logic       LastFence, LastFlag;                                 // the last instruction was SFENCE.VMA; it was an FP instruction that raised a flag
  always_ff @(posedge clk)
    if (reset)       {LastFence, LastFlag} <= '0;
    else if (Commit) {LastFence, LastFlag} <= {SysM & ~FaultM & ~IllegalM & ~TrapM & SInstrM[31:25] == 7'b0001001, FpM & ~TrapM & FpFlagsM != 0};
  always_comb begin
    cov_ffwd:   cover (Commit & FpM & ~TrapM & FpDM.F1 & FpDM.F2 & FpDM.WritesF & LastF == {1'b0, SInstrM[19:15]} & SpecF1M != 0);  // both operands from the instruction before
    cov_fflag:  cover (Commit & CsrM & ~TrapM & SInstrM[31:20] == 12'h001 & CsrValM[4:0] != 0 & Commits == 4'd4);                   // it reads flags that the instruction before raised
    cov_fload:  cover (Commit & FpDM.Load & ~TrapM & AtLoM & StoredA & ~SplitM & StoredVal != 0 & FpValM == StoredVal);
    cov_fsplit: cover (Commit & FpDM.Load & ~TrapM & SplitM & StoredA & AtHiM & StoredVal[31:0] != 0 & FpValM[63:32] == StoredVal[31:0]);
    cov_fbox:   cover (Commit & FpDM.Load & ~TrapM & MemSizeM == 2'd1 & FpValM[63:16] == '1 & ~FpValM[15] & FpValM[14:0] != 0);     // FLH
    cov_fcvt:   cover (Commit & LastCvt & ~FpM & RdWriteM & Rs1M != 0 & Rs1M == Rs2M);                                              // it waits for the conversion
    cov_fdiv:   cover (Commit & FpM & ~TrapM & divide(SInstrM) & Commits == 4'd4 & SpecF1M != 0 & LastF == {1'b0, SInstrM[19:15]}); // a divide that needs the one before
    cov_flfault: cover (Commit & FpDM.Load & TrapM & DataFaultM & ~DataPageM & ~IntNow);
    cov_frm:    cover (Commit & FpM & ~TrapM & SInstrM[14:12] == 3'b111 & DutCSR.Frm == 3'd3);
    cov_frmill: cover (Commit & TrapM & IllegalM & ~FaultM & FpOp(SInstrM[6:0]) & DutCSR.FS != 2'b00 & DutCSR.Frm == 3'd5 & ~IntNow);
    cov_fdirty: cover (Commit & FpM & ~TrapM & ~FpDM.WritesF & DutCSR.FS == 2'b01 & NextCSRM.FS == 2'b11);                          // by a flag alone
    cov_fma:    cover (Commit & fma(SInstrM) & FpM & ~TrapM & SpecF1M != 0 & LastF == {1'b0, SInstrM[31:27]});                      // all operands from the load before
    cov_fint:   cover (Commit & IntNow & FpM & FpFlagsM != 0 & FpDM.WritesF);                                                       // an interrupt stops it: no flag, no register
    cov_ftrap:  cover (Commit & TrapM & SInstrM == 32'h00000073 & ~FaultM & ~IntNow & `FPU.OnE);                                    // an FP instruction behind ECALL is discarded
    cov_fdev:   cover (Commit & FpDM.Load & ~TrapM & ~CachedM & FpValM[30:0] != 0 & Commits == 4'd4);
    // with translation
    cov_fwalk:  cover (Commit & (FpDM.Load | FpDM.Store) & ~TrapM & DataOn & WalkedD & AtLoM);                                    // guides 54 and 55: it misses in the data TLB
    cov_fpage:  cover (Commit & (FpDM.Load | FpDM.Store) & TrapM & DataFaultM & DataPageM & WalkedD & ~IntNow);                   // guides 56 and 57
    cov_fcross: cover (Commit & (FpDM.Load | FpDM.Store) & ~TrapM & DataOn & SplitM & MemPA2M[55:12] != MemPA1M[55:12] + 44'd1);  // guides 58 and 59: two translations
    cov_fdivw:  cover (~reset & Walking & DataWalk & `FPU.OnE & divide(InstrE));                                                   // a divide waits in E for a walk of the access in M
    cov_fdivwalk: cover (~reset & Walking & FetchWalk & DivState == 2'd1 & `FPU.OnE & divide(InstrE));                             // a divide runs while the walker works for the next fetch
    cov_fflagwalk: cover (~reset & Walking & FetchWalk & ValidM & FpM & FpFlagsM != 0 & DutCSR.Fflags == 0);                      // likewise, with flags that are not yet written
    cov_fflagheld: cover (~reset & HeldF & ValidM & FpM & FpFlagsM != 0 & DutCSR.Fflags == 0);                                    // the walk behind them has ended with a fault
    cov_fflagfault: cover (Commit & TrapM & FaultM & FetchPageM & ~IntNow & LastFlag & DutCSR.Fflags != 0);                       // and then its trap finds the flags written
    cov_fsfence: cover (Commit & FpDM.Load & ~TrapM & DataOn & WalkedD & LastFence);                                              // it walks again behind SFENCE.VMA
    cov_fsfflush: cover (Commit & SysM & ~TrapM & SInstrM[31:25] == 7'b0001001 & `FPU.OnE);                                       // an FP instruction behind SFENCE.VMA is fetched again
  end
