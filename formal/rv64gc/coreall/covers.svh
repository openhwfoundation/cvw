// covers.svh: runs from reset that must exist, so that the theorem of rv64gc_refine.sv is not vacuous
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

  logic         Good, StoredA, Refilled, WroteBack, DivRan, WasLoad, WasFence, HadCopy, Fenced, Dropped;
  logic [63:0]  OldMem;                                            // doubleword A before the first store
  logic [3:0]   Commits;
  logic         IntNow;
  assign IntNow = dut.priv.priv.InterruptM;
  logic [63:0]  LastPCF;
  always_ff @(posedge clk) LastPCF <= dut.PCSpillF;
  logic         WalkedF, WalkedD, Updated;                         // the walker has worked for a fetch, for a data access, and has written an entry
  always_ff @(posedge clk) begin
    WalkedF <= ~reset & (WalkedF | Walking & FetchWalk);
    WalkedD <= ~reset & ~Commit & (WalkedD | Walking & DataWalk);  // in this instruction
    Updated <= ~reset & ~Commit & (Updated | WalkWrite);
  end
  logic         Walked39;                                          // a load has used the data TLB in mode Sv39
  always_ff @(posedge clk) Walked39 <= ~reset & (Walked39 | Commit & LoadM & ~TrapM & WalkedD & DataOn & DutCSR.Satp[63:60] == 4'd8);
  logic         FiveF, FiveD, BothQ;                               // since the last instruction retired, a walk for the fetch or for the access in M read its fifth level
  always_ff @(posedge clk) begin
    FiveF <= ~reset & ~Commit & (FiveF | FetchWalk & ~DataWalk & Walker == 4'd1 & `WLK.InitialWalkerState == 4'd8);
    FiveD <= ~reset & ~Commit & (FiveD | DataWalk & Walker == 4'd1 & `WLK.InitialWalkerState == 4'd8);
    BothQ <= ~reset & (BothQ | Commit & Commits == 4'd12 & LoadM & ~TrapM & FiveF & FiveD);
  end
  logic         DivWalked, LastFWalk;                              // the FP divide in E ran in a counted cycle while the walker worked for the next fetch; the last instruction was an FP load that walked
  always_ff @(posedge clk) begin
    DivWalked <= ~reset & ~(Commit & FpM & divide(SInstrM)) & (DivWalked | Go & Walking & FetchWalk & DivState == 2'd1 & `FPU.OnE & divide(InstrE));
    if (reset | Commit) LastFWalk <= ~reset & FpDM.Load & ~TrapM & DataOn & WalkedD;
  end
  logic [4:0]   LastRd;
  logic [63:0]  StoredVal;
  assign Good = Commit & ~SpecStale & SpecPC[55:3] == A;           // the theorem says what this instruction is
  always_ff @(posedge clk)
    if (reset) {Commits, StoredA, Refilled, WroteBack, DivRan, LastRd, WasLoad, WasFence, HadCopy, Fenced, Dropped} <= '0;
    else begin
      if (Commit) begin
        Commits <= Commits + {3'b0, ~&Commits};
        LastRd  <= RdWriteM ? RdM : 5'd0;
        WasLoad <= LoadM;
        WasFence <= FenceM;
        if (StoreAM) StoredA <= 1'b1;
        if (StoreAM & ~StoredA) begin
          OldMem  <= SpecMem;
          HadCopy <= dut.ifu.bus.icache.icache.Present;            // the instruction cache holds the old value
        end
        if (FenceIM & ~TrapM & HadCopy) Fenced <= 1'b1;
        if (DiscardM & StoredA & SpecMemNext != SpecMem) Dropped <= 1'b1;
        if (StoreAM) StoredVal <= SpecMemNext;
      end
      Refilled  <= ~Commit & (Refilled | DState == FETCH);         // in this instruction
      WroteBack <= ~Commit & (WroteBack | DState == WRITEBACK);
      if (~dut.StallM) DivRan <= DivState != 0 & dut.IntDivE;
    end
  always_comb begin
    cov_first:  cover (Good & Commits == 4'd0);
    cov_lui:    cover (Good & SInstrM[6:0] == 7'b0110111 & RdWriteM);
    cov_five:   cover (~reset & Commits == 4'd5);
    cov_comp:   cover (Good & CompM & RdWriteM);
    cov_spill:  cover (Commit & ~SpecStale & ~CompM & (&SpecPC[5:1]) & SpecPC[55:3] + 53'd1 == A);        // its second half is in A
    cov_jump:   cover (Commit & TakenM & ~BPWrongM);                                                    // predicted right
    cov_wrong:  cover (Commit & TakenM & BPWrongM);
    cov_nobr:   cover (Commit & ~TakenM & BPWrongM & SInstrM[6:0] == 7'b0110011);                       // taken for a branch, but is none
    cov_after:  cover (Commit & Commits == 4'd2 & SpecPC[63:12] != 52'h80000 & RdWriteM);              // runs on at a target
    cov_fence:  cover (Commit & Commits == 4'd1 & FenceM);
    cov_afterf: cover (Commit & Commits == 4'd1 & WasFence);
    cov_mul:    cover (Commit & UnitM == U_MUL & RdWriteM & Rs1M != Rs2M);
    cov_div:    cover (Commit & UnitM == U_DIV & RdWriteM & DivRan);
    cov_divbp:  cover (Commit & UnitM == U_DIV & RdWriteM & BPWrongM);                                  // divide taken for a jump
    cov_clmul:  cover (Commit & UnitM == U_CLMUL & RdWriteM);
    cov_xperm:  cover (Commit & UnitM == U_XPERM & RdWriteM);
    cov_aes:    cover (Commit & UnitM == U_AES & RdWriteM);
    cov_sha:    cover (Commit & UnitM == U_SHA & RdWriteM);
    cov_fwd:    cover (Commit & Commits != 0 & LastRd != 0 & UsesRs1M & SInstrM[19:15] == LastRd & Rs1M != 0);
    cov_load:   cover (Commit & LoadM & AtLoM & ~SplitM & RdWriteM & RdValM != 0 & Refilled);          // from a miss
    cov_loaduse: cover (Commit & WasLoad & LastRd != 0 & UsesRs2M & SInstrM[24:20] == LastRd & Rs2M != 0);
    cov_stmiss: cover (Commit & StoreAM & Refilled);
    cov_wb:     cover (Commit & StoreAM & WroteBack);
    cov_splits: cover (Commit & StoreAM & SplitM & AtHiM);
    cov_splitl: cover (Commit & LoadM & SplitM & StoredA & AtHiM & RdWriteM & StoredVal[31:0] != 0 & RdValM[63:32] == StoredVal[31:0]);
    cov_splitf: cover (Commit & LoadM & SplitM & StoredA & AtLoM & RdWriteM & StoredVal[63:32] != 0 & RdValM[31:0] == StoredVal[63:32]);
    // traps, interrupts and privilege modes
    cov_illegal: cover (Good & TrapM & IllegalM & ~FaultM);
    cov_ecall:  cover (Good & TrapM & SInstrM == 32'h00000073 & ~IntNow);
    cov_ebreak: cover (Good & TrapM & SInstrM == 32'h00100073 & ~IntNow);
    cov_fpoff:  cover (Good & TrapM & IllegalM & FpOp(SInstrM[6:0]) & DutCSR.FS == 2'b00 & ~IntNow);
    cov_csr:    cover (Good & CsrM & ~TrapM & RdWriteM & CsrValM != 0);
    cov_lfault: cover (Commit & TrapM & LoadM & DataFaultM & ~IntNow);
    cov_ffault: cover (Commit & TrapM & FaultM & ~IntNow & Commits != 0);
    cov_int:    cover (Commit & IntNow & Commits == 4'd2);
    cov_partf:  cover (Commit & TrapM & ~IntNow & PartialM & StoreAM & SpecMemNext != SpecMem);             // the second half faults
    cov_parti:  cover (Commit & TrapM & IntNow & PartialM & StoreAM & SpecMemNext != SpecMem);              // an interrupt between the halves
    cov_wfi:    cover (Commit & WfiM & ~TrapM & HasWaited);
    cov_wfint:  cover (Commit & IntNow & Commits == 4'd3 & SpecPC[4:0] == 5'd12);                           // and then the interrupt is taken
    cov_stip:   cover (Commit & CsrM & RdWriteM & Commits == 4'd3 & CsrValM[5] & ~DutCSR.IPsw[5]);           // the timer compare is seen in mip
    cov_mprv:   cover (Commit & LoadM & CachedM & DataFaultM & TrapM & DutCSR.MPRV & DutCSR.Priv == 2'b11 & ~IntNow);
    cov_lock:   cover (Commit & LoadM & CachedM & DataFaultM & TrapM & ~DutCSR.MPRV & DutCSR.Priv == 2'b11 & ~IntNow);
    cov_ufault: cover (Commit & FaultM & TrapM & DutCSR.Priv == 2'b00 & ~IntNow);
    cov_deleg:  cover (Commit & TrapM & DutCSR.Priv == 2'b00 & NextCSRM.Priv == 2'b01 & ~IntNow);
    cov_sret:   cover (Commit & RetM & DutCSR.Priv == 2'b01 & NextCSRM.Priv == 2'b00);
    cov_user:   cover (Commit & ~TrapM & DutCSR.Priv == 2'b00 & RdWriteM);
    cov_sint:   cover (Commit & IntNow & DutCSR.Priv == 2'b00 & NextCSRM.Priv == 2'b01);
    // stage 4.  A program changes its own code, and after FENCE.I the new instruction runs although the cache held the old one.
    cov_fencei: cover (Good & Fenced & ~TrapM & RawM[1:0] == 2'b11 & PCM[2:0] == 3'd0 & RawM != OldMem[31:0]);
    cov_sc:     cover (Commit & ScM & ~ScFailM & ~TrapM & AtLoM & SpecMemNext != SpecMem);
    cov_scfail: cover (Commit & ScM & ScFailM & ~TrapM & RdWriteM & Commits != 0);
    cov_amo:    cover (Commit & RmwM & ~TrapM & AtLoM & RdWriteM & RdValM != 0 & SpecMemNext != SpecMem & Refilled);
    cov_amohit: cover (Commit & RmwM & ~TrapM & AtLoM & RdWriteM & RdValM != 0 & SpecMemNext != SpecMem & ~Refilled);
    cov_amomis: cover (Commit & RmwM & TrapM & DataFaultM & ~IntNow & InstrM[14:12] == 3'b010 & MemAdrM[1:0] != 0);
    cov_zero:   cover (Commit & ZeroM & ~TrapM & LineAM & SpecMem != 0);
    cov_inval:  cover (Commit & LoadM & AtLoM & Dropped & RdWriteM & RdValM != StoredVal);     // the stored value is gone
    cov_cbflush: cover (Commit & CmoM & ~TrapM & SInstrM[22:20] == 3'd2 & StoredA & LineAM & WroteBack);
    cov_cbill:  cover (Commit & CmoM & TrapM & ~CmoOKM & ~IntNow & DutCSR.Priv != 2'b11);
    // translation
    cov_walkf:  cover (Good & FetchOn & ~TrapM & WalkedF);                                             // runs from a page that was walked
    cov_walkfp: cover (Commit & FetchOn & FaultM & TrapM & ~IntNow & WalkedF);                         // its fetch faults
    cov_walkg:  cover (Commit & DataOn & (LoadM | StoreM) & ~TrapM & WalkedD & AtLoM);                    // guides 37 and 38
    cov_walkl:  cover (Commit & DataOn & LoadM & ~TrapM & WalkedD & AtLoM & RdWriteM & RdValM != 0 & MemPA1M[55:12] != MemAdrM[55:12]);
    cov_walkp:  cover (Commit & DataOn & LoadM & TrapM & ~IntNow & WalkedD);
    cov_walku:  cover (Commit & DataOn & StoreAM & ~TrapM & WalkedD & Updated);                        // the walk sets D, then the store is done
    cov_modes:  cover (Commit & Commits == 4'd12 & LoadM & ~TrapM & WalkedD & Walked39 & DutCSR.Satp[63:60] == 4'd9);    // from Sv39 to Sv48 with the right fence
    cov_pcmoves: cover (~reset & Walking & DataWalk & ~FetchWalk & StallFQ & dut.PCSpillF != LastPCF & Walker != `WLK.InitialWalkerState);     // the fetch goes to its second half in a walk for data alone
    // progress with translation: guide 62.  The load at 12 is fetched through a walk of five levels, and reads through another one; then the program goes on
    cov_both:   cover (Commit & Commits == 4'd12 & LoadM & ~TrapM & FiveF & FiveD & DutCSR.Satp[63:60] == 4'd10);
    cov_goeson: cover (Commit & Commits == 4'd13 & BothQ & ~TrapM);
    // progress with translation and FP: the program goes on after a divide that ran during a walk (guide 60), and after an FP load that walked (guide 54)
    cov_fdivgo:  cover (Commit & FpM & ~TrapM & divide(SInstrM) & DivWalked);
    cov_fwalkgo: cover (Commit & ~TrapM & LastFWalk);
    cov_waited: cover (Commit & ~TrapM & Waited >= 14'd24 & Commits != 0);                              // progress: the counter counts, here past a miss
    cov_devl:   cover (Commit & LoadM & ~CachedM & RdWriteM & RdValM != 0);
    cov_devs:   cover (Commit & StoreM & ~CachedM & StoreDataM[63:0] != 0);
  end

`include "covers_fp.svh"

`ifdef GUIDE
  ///////////////////////////////////////////
  // Not part of the proof.  A guide narrows a search from reset to one kind of run, and every such run is one of the real core.
  ///////////////////////////////////////////
  localparam int GUIDE = `GUIDE;
  localparam logic [31:0] ANY = 32'd0;
  logic [1:0]       Age = 2'd0;
  logic [6:0]       Steps = 7'd0;
  logic [15:0][31:0] Program;                                      // instructions in the order they retire
  logic [55:0]      Where;                                         // the tracked doubleword
  always_comb begin
    Program = {16{ANY}};
    Where   = 56'h80000000;
    case (GUIDE)
      2: begin                                                     // auipc x1, 1; addi x2, x0, -1; sd x2, 60(x1); ld x3, 60(x1)
        Program = {{4{ANY}}, 32'h03c0b183, 32'h0220be23, 32'hfff00113, 32'h00001097};
        Where   = 56'h80001040;
      end
      3: Program = {{4{ANY}}, 32'h0000b183, 32'h0020b023, 32'hfff00113, 32'h020000b7};       // lui x1, 0x2000; addi x2, x0, -1; sd x2, 0(x1); ld x3, 0(x1)
      4: begin                                                     // auipc x1, 1; sd x1, 0(x1); ld x3, 0(x1); add x4, x3, x3
        Program = {{4{ANY}}, 32'h00318233, 32'h0000b183, 32'h0010b023, 32'h00001097};
        Where   = 56'h80001000;
      end
      5: begin                                                     // jal x0, 62; any
        Program = {{7{ANY}}, 32'h03e0006f};
        Where   = 56'h80000040;
      end
      6: Program = {{7{ANY}}, 32'h0ff0000f};                       // fence; any
      7: Program = {{7{ANY}}, 32'h023140b3};                       // div x1, x2, x3
      8: Program = {{7{ANY}}, 32'h0000106f};                       // jal x0, 0x1000; any
      9: begin                                                     // split access again, with the first half tracked
        Program = {{4{ANY}}, 32'h03c0b183, 32'h0220be23, 32'hfff00113, 32'h00001097};
        Where   = 56'h80001038;
      end
      10: begin                                                    // auipc x1, 1; ld x3, 0(x1); add x4, x3, x3
        Program = {{5{ANY}}, 32'h00318233, 32'h0000b183, 32'h00001097};
        Where   = 56'h80001000;
      end
      11: begin // csrsi mie, 8; csrsi mstatus, 8; auipc x1, 1; sd x1, 60(x1)
        Program = {32'h0210be23, 32'h00001097, 32'h30046073, 32'h30446073};
        Where   = 56'h80001038;
      end
      12: begin // auipc x1, 0x8000; sd x1, -4(x1): the second half is behind the end of the RAM
        Program = {32'hfe10be23, 32'h08000097};
        Where   = 56'h87fffff8;
      end
      13: begin // csrsi mie, 8; wfi; csrsi mstatus, 8; any
        Program = {32'h30046073, 32'h10500073, 32'h30446073};
      end
      14: begin // addi x1, x0, -1; csrw menvcfg, x1; csrw stimecmp, x0; csrr x2, mip
        Program = {32'h34402173, 32'h14d01073, 32'h30a09073, 32'hfff00093};
      end
      15: begin // lui x1, 0x20; csrs mstatus, x1; auipc x3, 0; ld x2, 0(x3): MPRV with MPP = U, and no PMP entry
        Program = {32'h0001b103, 32'h00000197, 32'h3000a073, 32'h000200b7};
      end
      16: begin // auipc x3, 1; srli x4, x3, 2; csrw pmpaddr0, x4; addi x1, x0, 0x98; csrw pmpcfg0, x1; ld x2, 0(x3): a locked entry stops machine mode
        Program = {32'h0001b103, 32'h3a009073, 32'h09800093, 32'h3b021073, 32'h0021d213, 32'h00001197};
      end
      17: begin // auipc x3, 1; csrw mepc, x3; mret; any: user mode without a PMP entry
        Program = {32'h30200073, 32'h34119073, 32'h00001197};
      end
      18: begin // open the PMP, delegate all exceptions, mepc = x3, stvec = x3 + 64; mret; ecall in U; sret in S; any in U
        Program = {32'h10200073, 32'h00000073, 32'h30200073, 32'h10519073, 32'h04018193, 32'h34119073, 32'h00001197, 32'h30209073, 32'h3a011073, 32'h01f00113, 32'h3b009073, 32'hfff00093};
      end
      19: begin // open the PMP, delegate and enable all interrupts; mret; any in U
        Program = {32'h30200073, 32'h34119073, 32'h00001197, 32'h30409073, 32'h30309073, 32'h3a011073, 32'h01f00113, 32'h3b009073, 32'hfff00093};
      end
      20: begin // auipc x1, 0; addi x2, x0, 0x13; sw x2, 16(x1); fence.i; and then the instruction at 16, which was fetched before it was stored
        Program = {32'h0000100f, 32'h0020a823, 32'h01300113, 32'h00000097};
        Where   = 56'h80000010;
      end
      21: begin // auipc x1, 1; lr.d x2, (x1); sc.d x3, x1, (x1); sc.d x4, x1, (x1): the first succeeds and the second fails
        Program = {32'h1810b22f, 32'h1810b1af, 32'h1000b12f, 32'h00001097};
        Where   = 56'h80001000;
      end
      22: begin // auipc x1, 1; addi x2, x0, 1; amoadd.d x3, x2, (x1); amoadd.d x4, x2, (x1)
        Program = {32'h0020b22f, 32'h0020b1af, 32'h00100113, 32'h00001097};
        Where   = 56'h80001000;
      end
      23: begin // auipc x1, 1; addi x1, x1, 2; amoadd.w x3, x2, (x1)
        Program = {32'h0020a1af, 32'h00208093, 32'h00001097};
      end
      24: begin // auipc x1, 1; sd x1, 0(x1); cbo.zero (x1)
        Program = {32'h0040a00f, 32'h0010b023, 32'h00001097};
        Where   = 56'h80001000;
      end
      25: begin // auipc x1, 1; sd x1, 0(x1); cbo.inval (x1); ld x3, 0(x1)
        Program = {32'h0000b183, 32'h0000a00f, 32'h0010b023, 32'h00001097};
        Where   = 56'h80001000;
      end
      26: begin // auipc x1, 1; sd x1, 0(x1); cbo.flush (x1)
        Program = {32'h0020a00f, 32'h0010b023, 32'h00001097};
        Where   = 56'h80001000;
      end
      27: begin // open the PMP; senvcfg = -1; auipc x3, 0; addi x3, x3, 32; csrw mepc, x3; mret; cbo.zero (x3) in user mode, which menvcfg does not allow
        Program = {32'h0041a00f, 32'h30200073, 32'h34119073, 32'h02018193, 32'h00000197, 32'h3a011073, 32'h01f00113, 32'h10a09073, 32'h3b009073, 32'hfff00093};
      end
      28: begin // mstatus.TSR = 1 and MPP = S; open the PMP; mepc; mret; sret in supervisor mode, which is illegal
        Program = {32'h10200073, 32'h30200073, 32'h34119073, 32'h00001197, 32'h3a011073, 32'h01f00113, 32'h3b009073, 32'hfff00093,
                   32'h30009073, 32'h80008093, 32'h004010b7};
      end
      29: Program = {32'h3a001073, 32'h3a009073, 32'h09800093};        // addi x1, x0, 0x98; csrw pmpcfg0, x1; csrw pmpcfg0, x0: the entry is locked
      30: begin // open the PMP; csrwi mcounteren, 7; mepc; mret; rdcycle x1 in user mode, which scounteren does not allow
        Program = {32'hc00020f3, 32'h30200073, 32'h34119073, 32'h00001197, 32'h3063d073, 32'h3a011073, 32'h01f00113, 32'h3b009073, 32'hfff00093};
      end
      31: Program = {32'h00023283, 32'h00001217, 32'h0000b183, 32'h020000b7};        // lui x1, 0x2000; ld x3, 0(x1); auipc x4, 1; ld x5, 0(x4)
      32: begin // open the PMP; satp = Sv39 with a table at 0x80001000; mepc; mret; any in user mode, fetched through a walk
        Program = {32'h30200073, 32'h34119073, 32'h00001197, 32'h18029073, 32'h2bf29293, 32'h00c2d293, 32'h00001297, 32'h3a011073, 32'h01f00113, 32'h3b009073, 32'hfff00093};
      end
      33: begin // open the PMP; the same satp; MPRV with MPP = U; auipc x3, 1; ld x2, 0(x3), which walks
        Program = {32'h0001b103, 32'h00001197, 32'h3000a073, 32'h000200b7, 32'h18029073, 32'h2bf29293, 32'h00c2d293, 32'h00001297, 32'h3a011073, 32'h01f00113, 32'h3b009073, 32'hfff00093};
      end
      34: begin // open the PMP; the same satp; menvcfg.ADUE = 1; MPRV with MPP = U; auipc x3, 1; sd x2, 0(x3), whose walk sets the D bit
        Program = {32'h0021b023, 32'h00001197, 32'h3000a073, 32'h000200b7, 32'h30a31073, 32'h2bd01313, 32'h18029073, 32'h2bf29293, 32'h00c2d293, 32'h00001297, 32'h3a011073, 32'h01f00113, 32'h3b009073, 32'hfff00093};
      end
      35: begin // open the PMP; satp = Sv39 with a table at 0x81000000; MPRV with MPP = U; ld x2, 0(x0); sfence.vma; satp = Sv48; ld x2, 0(x0)
        Program = {32'h00003103, 32'h18029073, 32'h2bc29293, 32'h12000073, 32'h00003103, 32'h3000a073, 32'h000200b7, 32'h18029073, 32'h2bf29293, 32'h000812b7, 32'h3a0fd073, 32'h3b009073, 32'hfff00093};
      end
      36: begin // as 32, with mepc = 0x8000103e: an instruction of 32 bits there crosses a line
        Program = {32'h30200073, 32'h34119073, 32'h01e18193, 32'h00001197, 32'h18029073, 32'h2bf29293, 32'h00c2d293, 32'h00001297, 32'h3a011073, 32'h01f00113, 32'h3b009073, 32'hfff00093};
      end
      37, 38, 72: begin // as 33, with one gigapage: ld x2, 0(x3) in 37 and sd x2, 0(x3) in 38, through a walk, at the tracked doubleword; in 72 the page may not be written
        Program = {GUIDE == 37 ? 32'h0001b103 : 32'h0021b023, 32'h00001197, 32'h3000a073, 32'h000200b7, 32'h18029073, 32'h2bf29293, 32'h00c2d293, 32'h00001297, 32'h3a011073, 32'h01f00113, 32'h3b009073, 32'hfff00093};
        Where   = 56'h80001028;
      end
      70: begin // open the PMP; CBIE = 01 in menvcfg and senvcfg; mret; in user mode auipc x1, 1; sd x1, 0(x1); cbo.inval (x1), which must write the line back
        Program = {32'h0000a00f, 32'h0010b023, 32'h00001097, 32'h30200073, 32'h34119073, 32'h01418193, 32'h00000197, 32'h10a21073, 32'h30a21073, 32'h01000213, 32'h3a011073, 32'h01f00113, 32'h3b009073, 32'hfff00093};
        Where   = 56'h80001030;
      end
      71: begin // as 32, with x4 = 0x2000000 and ld x3, 0(x4) as the first instruction in user mode: a device load, and the walk of a later fetch can fault while it waits in M
        Program = {32'h00023183, 32'h30200073, 32'h34119073, 32'h00001197, 32'h18029073, 32'h2bf29293, 32'h00c2d293, 32'h00001297, 32'h3a011073, 32'h01f00113, 32'h3b009073, 32'hfff00093, 32'h02000237};
      end
      74: begin // as 32, with mtvec = mepc: the first fetch in user mode takes a page fault, and the trap handler then runs in machine mode, where no fetch does
        Program = {32'h30200073, 32'h30519073, 32'h34119073, 32'h00001197, 32'h18029073, 32'h2bf29293, 32'h00c2d293, 32'h00001297, 32'h3a011073, 32'h01f00113, 32'h3b009073, 32'hfff00093};
      end
      73: begin // addi x4, x0, 1; auipc x1, 1; sd x1, 0(x1); cbo.zero (x1), which has 4 in the field of rs2
        Program = {32'h0040a00f, 32'h0010b023, 32'h00001097, 32'h00100213};
        Where   = 56'h80001000;
      end
      39: Program = {32'h3a009073, 32'h09800093, 32'h3b009073, 32'hfff00093};      // csrw pmpaddr0, -1; csrw pmpcfg0, 0x98: no instruction after it may run
      // FP: each program begins with lui x1, 2; csrs mstatus, x1, which sets mstatus.FS to Initial
      40: begin // FS on; fmv.d.x f1, x1; fadd.d f2, f1, f1; csrr x3, fflags
        Program = {32'h001021f3, 32'h0210f153, 32'hf20080d3, 32'h3000a073, 32'h000020b7};
      end
      41: begin // FS on; auipc x3, 1; fmv.d.x f1, x3; fsd f1, -8(x3); fld f2, -8(x3)
        Program = {32'hff81b107, 32'hfe11bc27, 32'hf20180d3, 32'h00001197, 32'h3000a073, 32'h000020b7};
        Where   = 56'h80001000;
      end
      42: begin // FS on; auipc x3, 1; addi x2, x0, -1; fmv.d.x f1, x2; fsd f1, 52(x3); fld f2, 52(x3)
        Program = {32'h0341b107, 32'h0211ba27, 32'hf20100d3, 32'hfff00113, 32'h00001197, 32'h3000a073, 32'h000020b7};
        Where   = 56'h80001040;
      end
      43: begin // FS on; auipc x3, 1; flh f3, 2(x3)
        Program = {32'h00219187, 32'h00001197, 32'h3000a073, 32'h000020b7};
        Where   = 56'h80001008;
      end
      44: begin // FS on; fmv.d.x f1, x1; fcvt.w.d x4, f1; add x5, x4, x4
        Program = {32'h004202b3, 32'hc200f253, 32'hf20080d3, 32'h3000a073, 32'h000020b7};
      end
      45: begin // FS on; fmv.d.x f1, x1; fdiv.d f2, f1, f1; fdiv.d f3, f2, f1
        Program = {32'h1a1171d3, 32'h1a10f153, 32'hf20080d3, 32'h3000a073, 32'h000020b7};
      end
      46: begin // FS on; fld f2, 0(x0)
        Program = {32'h00003107, 32'h3000a073, 32'h000020b7};
      end
      47: begin // FS on; csrwi frm, 3; fadd.d f2, f1, f1
        Program = {32'h0210f153, 32'h0021d073, 32'h3000a073, 32'h000020b7};
      end
      48: begin // FS on; csrwi frm, 5; fadd.d f2, f1, f1, which is illegal now
        Program = {32'h0210f153, 32'h0022d073, 32'h3000a073, 32'h000020b7};
      end
      49: begin // FS on; auipc x3, 1; fld f3, 0(x3); fmadd.d f4, f3, f3, f3
        Program = {32'h1a31f243, 32'h0001b187, 32'h00001197, 32'h3000a073, 32'h000020b7};
        Where   = 56'h80001008;
      end
      50: begin // FS on; csrsi mie, 8; csrsi mstatus, 8; fadd.d f2, f1, f1
        Program = {32'h0210f153, 32'h30046073, 32'h30446073, 32'h3000a073, 32'h000020b7};
      end
      51: begin // FS on; ecall
        Program = {32'h00000073, 32'h3000a073, 32'h000020b7};
      end
      52: begin // FS on; lui x2, 0x2000; fsw f1, 0(x2); flw f2, 0(x2)
        Program = {32'h00012107, 32'h00112027, 32'h02000137, 32'h3000a073, 32'h000020b7};
      end
      53: begin // FS on; flt.d x4, f0, f1
        Program = {32'ha2101253, 32'h3000a073, 32'h000020b7};
      end
      // FP with translation.  54 to 59 and 61: open the PMP; satp = Sv39 with a table at 0x80001000; FS on, and MPRV with MPP = U; then x3
      54, 56: begin // auipc x3, 1; fld f2, 0(x3); fdiv.d f3, f1, f1
        Program = {32'h1a10f1d3, 32'h0001b107, 32'h00001197, 32'h3000a073, 32'h000220b7, 32'h18029073, 32'h2bf29293, 32'h00c2d293, 32'h00001297, 32'h3a011073, 32'h01f00113, 32'h3b009073, 32'hfff00093};
        Where   = 56'h80001028;
      end
      55, 57: begin // auipc x3, 1; fsd f2, 0(x3)
        Program = {32'h0021b027, 32'h00001197, 32'h3000a073, 32'h000220b7, 32'h18029073, 32'h2bf29293, 32'h00c2d293, 32'h00001297, 32'h3a011073, 32'h01f00113, 32'h3b009073, 32'hfff00093};
        Where   = 56'h80001028;
      end
      58, 59: begin // auipc x3, 0x200; fld f2, -44(x3) in 58 and fsd f2, -44(x3) in 59: at 0x801ffffc, so the access crosses a page of any size up to 2 MiB
        Program = {GUIDE == 58 ? 32'hfd41b107 : 32'hfc21ba27, 32'h00200197, 32'h3000a073, 32'h000220b7, 32'h18029073, 32'h2bf29293, 32'h00c2d293, 32'h00001297, 32'h3a011073, 32'h01f00113, 32'h3b009073, 32'hfff00093};
        Where   = 56'h80200000;
      end
      60: begin // open the PMP; FS on; satp; mepc = 0x801ffffc; mret; fdiv.d f2, f1, f1 as the last instruction of its page; any
        Program = {32'h1a10f153, 32'h30200073, 32'h34119073, 32'hfd418193, 32'h00200197, 32'h18029073, 32'h2bf29293, 32'h00c2d293, 32'h00001297, 32'h3000a073, 32'h000020b7, 32'h3a011073, 32'h01f00113, 32'h3b009073, 32'hfff00093};
      end
      61: begin // auipc x3, 1; fld f2, 0(x3); sfence.vma; fld f3, 0(x3)
        Program = {32'h0001b187, 32'h12000073, 32'h0001b107, 32'h00001197, 32'h3000a073, 32'h000220b7, 32'h18029073, 32'h2bf29293, 32'h00c2d293, 32'h00001297, 32'h3a011073, 32'h01f00113, 32'h3b009073, 32'hfff00093};
        Where   = 56'h80001028;
      end
      62: begin // open the PMP; satp = Sv57 with a table at 0x80001000; mepc; mret; ld x2, 0(x3) in user mode; any
        Program = {32'h0001b103, 32'h30200073, 32'h34119073, 32'h00001197, 32'h18029073, 32'h2bd29293, 32'h2bf29293, 32'h00c2d293, 32'h00001297, 32'h3a011073, 32'h01f00113, 32'h3b009073, 32'hfff00093};
      end
      // for the mutants: as 34 and 33, but the walker reads the leaf of a gigapage without the D bit in 63, and an invalid entry in 64
      63: begin
        Program = {32'h0021b023, 32'h00001197, 32'h3000a073, 32'h000200b7, 32'h30a31073, 32'h2bd01313, 32'h18029073, 32'h2bf29293, 32'h00c2d293, 32'h00001297, 32'h3a011073, 32'h01f00113, 32'h3b009073, 32'hfff00093};
      end
      64: begin
        Program = {32'h0001b103, 32'h00001197, 32'h3000a073, 32'h000200b7, 32'h18029073, 32'h2bf29293, 32'h00c2d293, 32'h00001297, 32'h3a011073, 32'h01f00113, 32'h3b009073, 32'hfff00093};
      end
      // also for the mutants.  65: as 32, but the walk for the fetch in user mode reads an invalid entry
      65: begin
        Program = {32'h30200073, 32'h34119073, 32'h00001197, 32'h18029073, 32'h2bf29293, 32'h00c2d293, 32'h00001297, 32'h3a011073, 32'h01f00113, 32'h3b009073, 32'hfff00093};
      end
      66: begin // lw x2, 0(x3) in user mode, the third instruction from the end of a megapage: its walk and that for the next page are asked for in one cycle
        Program = {32'h0001a103, 32'h30200073, 32'h34119073, 32'hff418193, 32'h802001b7, 32'h18029073, 32'h2bf29293, 32'h00c2d293, 32'h00001297, 32'h3a011073, 32'h01f00113, 32'h3b009073, 32'hfff00093};
      end
      67: Program = {32'h12000073};                                    // sfence.vma
      default: ;
    endcase
  end
  // thm_regs for the one register that the load of guide 37 writes, for a cheaper search
  always_comb if (~reset & GUIDE == 37 & Commits > 4'd11) thm_reg2: assert (dut.ieu.dp.regf.model.rfNow[2] == SpecRF[2]);
  // and thm_mem after the store of guides 38 and 72
  always_comb if (~reset & (GUIDE == 38 & Commits > 4'd11 | GUIDE == 72 & Commits > 4'd10))       // the store of 72 may be done only while its trap waits
    thm_mem2: assert (DVal == (WalkWrite & WalkAtA & ~WalkBad & DState == SETUP ? dut.lsu.PTE : WalkPend ? WalkVal :
                               (ValidM & (StoreM & CachedM & (AtLoM & DoneLoM | AtHiM & DoneHiM) | CmoM & PerfM)) ? SpecMemNext : SpecMem));
  always_ff @(posedge clk) Age <= Age + {1'b0, ~&Age};
  always_ff @(posedge clk) Steps <= Steps + {6'b0, ~&Steps};
  logic [4:0]       NextE, NextD;                                  // places in the program of the instructions in E and D
  assign NextE = {1'b0, Commits} + 5'(ValidM);
  assign NextD = NextE + 5'(ValidE);
  always_comb begin
    assume (reset == (Age != 2'd3));
    assume (HREADY & ~ExternalStall);
    assume (AnyA == Where[55:3]);
    if (ValidM & Program[Commits] != ANY) assume (RawM == Program[Commits]);
    if (GUIDE inside {[54:61]}) begin                                       // D and E follow the program too, and there is no interrupt
      assume (~(MTimerInt | MExtInt | SExtInt | MSwInt));
      if (ValidE & NextE < 5'd16 & Program[NextE[3:0]] != ANY) assume (RawE == Program[NextE[3:0]]);
      if (ValidD & NextD < 5'd16 & Program[NextD[3:0]] != ANY) assume (RawD == Program[NextD[3:0]]);
    end
    if (GUIDE inside {56, 57}) assume (dut.lsu.PTE == 64'd0);                              // an entry that is not valid
    // a pointer to a second table, 2 MiB at 0x80000000 and 2 MiB at 0x80400000, so the two sides of 0x80200000 are not neighbours in memory
    if (GUIDE inside {58, 59, 60}) assume (dut.lsu.PTE inside {64'd0, 64'h20000801, 64'h200000df, 64'h201000df});
    if (GUIDE inside {54, 55, 61}) assume (dut.lsu.PTE inside {64'd0, 64'h200000df});
    if (GUIDE == 72) assume (dut.lsu.PTE inside {64'd0, 64'h200000db});                // the same without W
    if (GUIDE inside {36, 37, 38}) assume (dut.lsu.PTE inside {64'd0, 64'h200000df});      // the walker reads a leaf for 0x80000000, with U, A and D
    if (GUIDE inside {37, 38} & Walking & DState == ACCESS) assume (~dut.lsu.bus.dcache.dcache.Hit);       // which is not in the data cache; in 72 it can be there, so that the walk ends while a fetch still fills its line
    if (GUIDE == 62) assume (dut.lsu.PTE inside {64'd0, 64'h20000401, 64'h200004df});      // the table points to itself; the leaf is its page, with U, A and D
    if (GUIDE == 63) assume (dut.lsu.PTE inside {64'd0, 64'h2000005f, 64'h200000df});
    if (GUIDE inside {64, 65}) assume (dut.lsu.PTE == 64'd0);
    if (GUIDE == 66) assume (dut.lsu.PTE inside {64'd0, 64'h20000401, 64'h200000df});
    if (GUIDE inside {62, 63, 64, 65, 66}) assume (~BPWrongE & ~MTimerInt & ~MExtInt & ~SExtInt & ~MSwInt & ~HRESP);
    // the quickest way to the load or store, so that the search is about the walk
    if (GUIDE inside {32, 36}) assume (Steps < 7'd32 | Commits >= 4'd8);
    if (GUIDE == 74) assume ((dut.lsu.PTE == 64'd0) & (Steps < 7'd32 | Commits >= 4'd8) & (Steps < 7'd45 | Commits >= 4'd12) & (Steps < 7'd60 | Commits >= 4'd13));     // no page for the fetch
    if (GUIDE == 71) assume (dut.lsu.PTE inside {64'd0, 64'h200000df, 64'h000000df});              // a leaf for the code or for the devices
    if (GUIDE == 71) assume ((Steps < 7'd34 | Commits >= 4'd9) & (Steps < 7'd45 | Commits >= 4'd12) & (Steps < 7'd60 | Commits > 4'd12 | ValidM) & (Steps < 7'd72 | Commits > 4'd12 | Done));
    if (GUIDE inside {37, 38, 72}) assume ((Steps < 7'd28 | Commits >= 4'd5) & (Steps < 7'd36 | Commits >= 4'd10) & (Steps < 7'd40 | Commits >= 4'd11));
    if (GUIDE inside {2, 3, 4, 9, 10, 31, 37, 38, [54:61], 72}) assume (~BPWrongE);     // no jumps in these, and no wrong prediction that is seen
    // a wrong path can miss in the instruction cache at each step of the pipeline; fewer of them make the search cheaper
    if (GUIDE == 31) assume (~dut.ifu.BPRedirectD & (Commits != 0 | dut.ifu.PC1NextF == dut.ifu.PCPlus2or4F));
  end
`endif
