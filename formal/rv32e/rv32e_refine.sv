///////////////////////////////////////////
// rv32e_refine.sv
//
// Purpose: Refinement of the rv32e core to rv32e_spec: environment, theorem and inductive invariant
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

`include "config.vh"
import cvw::*;
`include "parameter-defs.vh"

module rv32e_refine (
  input logic        clk, reset,
  input logic        HREADY, HRESP, ExternalStall,         // unconstrained every cycle
  input logic        MTimerInt, MExtInt, SExtInt, MSwInt,
  input logic [63:0] MTIME_CLINT,
  input logic [31:0] AnyData,                              // bus data when the memory model does not define it
  input logic [31:2] AnyAdr                                // picks the tracked word
);

  localparam logic [2:0] ADR = 3'd0, DATA = 3'd1, DONE = 3'd2;  // busfsm states
  localparam logic [31:0] NOP = 32'h00000013;

  ///////////////////////////////////////////
  // Core
  ///////////////////////////////////////////
  logic        HCLK, HRESETn, HWRITE, HMASTLOCK;
  logic [33:0] HADDR;
  logic [31:0] HRDATA, HWDATA;
  logic [3:0]  HWSTRB, HPROT;
  logic [2:0]  HSIZE, HBURST;
  logic [1:0]  HTRANS;

  // The core of config.vh ignores ExternalStall.  EXTSTALL builds the one that it can hold, as in the extstall_ derivatives.
`ifdef EXTSTALL
  function automatic cvw_t stallable(input cvw_t C);
    stallable = C;
    stallable.EXTERNAL_STALL_SUPPORTED = 1'b1;
  endfunction
  wallypipelinedcore #(stallable(P)) dut(.*);
`else
  wallypipelinedcore #(P) dut(.*);
`endif

  // The run starts in reset.  Reset may also be asserted again at any time.
  logic Started = 1'b0;
  always_ff @(posedge clk) Started <= 1'b1;
  always_comb if (~Started) start_in_reset: assume (reset);

  ///////////////////////////////////////////
  // Memory seen on the bus: one arbitrary word, A.  A read gets data only in the byte lanes that its size and address name.
  // AHB lets a subordinate drive anything on the others.
  ///////////////////////////////////////////
  logic [31:2] A;
  logic [31:0] BusMem, BusMemNext;             // word A
  logic        DphValid, DphWrite, DphFetch;   // transfer in its data phase
  logic [33:0] DphAdr;
  logic [2:0]  DphSize;
  logic [3:0]  DphLanes;

  always_ff @(posedge clk) if (~Started) A <= AnyAdr;

  always_ff @(posedge clk)
    if (reset)       DphValid <= 1'b0;
    else if (HREADY) DphValid <= HTRANS[1];
  always_ff @(posedge clk)
    if (HREADY) {DphWrite, DphFetch, DphAdr, DphSize} <= {HWRITE, ~HPROT[0], HADDR, HSIZE};

  assign DphLanes = (DphSize == 3'd0 ? 4'b0001 : DphSize == 3'd1 ? 4'b0011 : 4'b1111) << DphAdr[1:0];
  for (genvar b = 0; b < 4; b++) begin : busmem
    assign HRDATA[8*b+:8] = (HREADY & DphValid & ~DphWrite & DphAdr == {2'b00, A, DphAdr[1:0]} & DphLanes[b]) ?
                            BusMem[8*b+:8] : AnyData[8*b+:8];
    assign BusMemNext[8*b+:8] = (HREADY & DphValid & DphWrite & DphAdr == {2'b00, A, DphAdr[1:0]} & HWSTRB[b]) ?
                                HWDATA[8*b+:8] : BusMem[8*b+:8];
  end
  always_ff @(posedge clk) BusMem <= Started ? BusMemNext : AnyData;

  ///////////////////////////////////////////
  // Taps
  ///////////////////////////////////////////
  logic        ValidD, ValidE, ValidM, Commit;
  logic [31:0] InstrD, InstrE, InstrM, PCF, PCD, PCE, PCM;
  logic [2:0]  IState, LState;
  logic        Arbitrate;

  assign {ValidD, ValidE, ValidM} = {dut.InstrValidD, dut.InstrValidE, dut.InstrValidM};
  assign Commit    = ValidM & ~dut.StallW & ~reset;
  assign PCF       = dut.ifu.PCF;
  assign PCD       = dut.ifu.PCD;
  assign PCE       = dut.ifu.PCE;
  assign InstrD    = dut.ifu.InstrD;
  assign InstrE    = dut.ifu.InstrE;
  assign IState    = dut.ifu.bus.passthrough.ahbinterface.busfsm.CurrState;
  assign LState    = dut.lsu.bus.passthrough.ahbinterface.busfsm.CurrState;
  assign Arbitrate = dut.ebu.ebu.ebufsmarb.CurrState;

  // rv32e has no InstrM or PCM, so carry them here
  always_ff @(posedge clk) if (~dut.StallM) {InstrM, PCM} <= {InstrE, PCE};

  ///////////////////////////////////////////
  // Specification machine: steps once per instruction leaving M
  ///////////////////////////////////////////
  logic [31:0]       SpecPC, SpecMem;
  logic [15:1][31:0] SpecRF;
  logic              Undefined;    // the program has executed something the specification leaves open
  logic              StoredA;      // the program has stored to word A
  logic [31:0]       LoadWord;     // last data word the bus returned
  logic [1:0]        Transfers;    // data transfers started since the last commit (saturating)

  logic        DefM, TakenM, RdWriteM, UsesRs1M, UsesRs2M, LoadM, StoreM;
  logic [31:0] NextPCM, RdValM, MemAdrM, StoreWordM, Rs1M, Rs2M, SpecMemStored;
  logic [4:0]  RdM;
  logic [1:0]  MemSizeM;
  logic [3:0]  StoreStrbM;
  logic        AtAM;               // M accesses word A
  logic [31:0] BytesM;             // mask of the bytes that M accesses

  assign Rs1M = InstrM[18:15] == 0 ? '0 : SpecRF[InstrM[18:15]];
  assign Rs2M = InstrM[23:20] == 0 ? '0 : SpecRF[InstrM[23:20]];
  rv32e_spec specM(.Instr(InstrM), .PC(SpecPC), .Rs1Val(Rs1M), .Rs2Val(Rs2M), .LoadWord(AtAM ? SpecMem : LoadWord),
    .Defined(DefM), .NextPC(NextPCM), .Taken(TakenM), .RdWrite(RdWriteM), .Rd(RdM), .RdVal(RdValM), .UsesRs1(UsesRs1M), .UsesRs2(UsesRs2M),
    .Load(LoadM), .Store(StoreM), .MemAdr(MemAdrM), .MemSize(MemSizeM), .StoreStrb(StoreStrbM), .StoreWord(StoreWordM));
  assign AtAM = MemAdrM[31:2] == A;
  assign BytesM = {{8{StoreStrbM[3]}}, {8{StoreStrbM[2]}}, {8{StoreStrbM[1]}}, {8{StoreStrbM[0]}}};  // right for loads too
  for (genvar b = 0; b < 4; b++) begin : specmem
    assign SpecMemStored[8*b+:8] = (StoreM & AtAM & StoreStrbM[b]) ? StoreWordM[8*b+:8] : SpecMem[8*b+:8];
  end

  always_ff @(posedge clk)
    if (reset) begin
      SpecPC    <= P.RESET_VECTOR[31:0];
      SpecRF    <= '0;
      Undefined <= 1'b0;
      StoredA   <= 1'b0;
      SpecMem   <= Started ? BusMemNext : AnyData;
    end else if (Commit) begin
      SpecPC    <= NextPCM;
      if (RdWriteM) SpecRF[RdM[3:0]] <= RdValM;
      Undefined <= Undefined | ~DefM;
      StoredA   <= StoredA | StoreM & AtAM;
      SpecMem   <= SpecMemStored;
    end

  always_ff @(posedge clk) if (HREADY & DphValid & ~DphWrite & ~DphFetch) LoadWord <= HRDATA;
  always_ff @(posedge clk)
    if (reset | ~dut.StallW)                                 Transfers <= 2'd0;
    else if (HREADY & HTRANS[1] & HPROT[0] & ~Transfers[1])  Transfers <= Transfers + 2'd1;

  ///////////////////////////////////////////
  // Theorem
  ///////////////////////////////////////////
  always_comb if (~reset & ~Undefined) begin
    // registers always match
    thm_regs: assert (dut.ieu.dp.regf.model.rfNow == SpecRF);
    if (Commit) begin
      // instructions retire in program order, and each is the word in memory at its address
      thm_pc:    assert (PCM == SpecPC);
      thm_instr: assert (~(SpecPC[31:2] == A & ~StoredA) | InstrM == SpecMem);
      if (DefM) begin
        // each load or store makes exactly one data transfer, and others make none
        thm_once:  assert (Transfers == {1'b0, LoadM | StoreM});
        // memory matches
        thm_mem:   assert (BusMem == SpecMemStored);
        thm_load:  assert (~(LoadM & AtAM) | ((LoadWord ^ SpecMem) & BytesM) == '0);
      end
    end
    // data transfers start only for the instruction in M, with its address, size and direction
    if (HREADY & HTRANS[1] & HPROT[0]) begin
      thm_xfer: assert (ValidM & (~DefM | ((LoadM | StoreM) & HWRITE == StoreM & HADDR == {2'b00, MemAdrM} & HSIZE == {1'b0, MemSizeM})));
    end
    if (DphValid & DphWrite & DefM) begin
      thm_strb:  assert (HWSTRB == StoreStrbM);
      thm_wdata: assert (((HWDATA ^ StoreWordM) & BytesM) == '0);
    end
  end

  // Holds for any program, also after it has done something undefined
  logic        HeldQ;              // the address phase of the previous cycle has to be repeated
  logic [44:0] Control, ControlQ;
  assign Control = {HADDR, HTRANS, HWRITE, HSIZE, HPROT, HMASTLOCK};
  always_ff @(posedge clk) {HeldQ, ControlQ} <= {HTRANS[1] & ~HREADY & ~reset, Control};
  always_comb begin
    thm_hresetn: assert (HRESETn == ~reset);
    thm_single:  assert (HBURST == 3'b000 & ~HMASTLOCK & ~HTRANS[0]);
    if (~reset & HeldQ) thm_held: assert (Control == ControlQ);
    if (~reset & HTRANS[1]) begin
      thm_prot:  assert (HPROT[3:1] == 3'b001);
      // each fetch reads the aligned word that holds the instruction at PCF
      if (~HPROT[0]) thm_fetch: assert (~HWRITE & HSIZE == 3'd2 & HADDR == {2'b00, PCF[31:2], 2'b00});
    end
  end

`ifdef EXTSTALL
  // ExternalStall holds the pipeline
  always_comb if (~reset & ExternalStall) thm_extstall: assert (~Commit & dut.StallF & dut.StallD & dut.StallE & dut.StallM);
`endif

  // Progress: an instruction retires within 20 cycles that have HREADY = 1, and ExternalStall = 0 with EXTSTALL.
  // The other cycles in between may be any number.
  logic [5:0] Waited, Rank;
  logic [2:0] FetchLeft, DataLeft;
  always_ff @(posedge clk)
    if (reset | Commit) Waited <= '0;
`ifdef EXTSTALL
    else if (HREADY & ~ExternalStall) Waited <= Waited + 6'd1;
`else
    else if (HREADY) Waited <= Waited + 6'd1;
`endif
  always_comb if (~reset) thm_progress: assert (Waited < 6'd20);

  // Rank bounds the cycles left: 5 per pipeline advance still needed, less those spent on the current one
  assign FetchLeft = (dut.PCSrcE | IState == DONE) ? 3'd0 : (IState == DATA & ~Arbitrate) ? 3'd1 : 3'd2;
  assign DataLeft  = (dut.MemRWM == 0 | LState == DONE) ? 3'd0 : LState == DATA ? 3'd1 : 3'd2;
  assign Rank      = (ValidM ? 6'd0 : ValidE ? 6'd5 : ValidD ? 6'd10 : 6'd15) + {3'b0, FetchLeft} + {3'b0, DataLeft} + 6'd1;
  always_comb if (~reset) inv_rank: assert (Waited + Rank <= 6'd20);

  ///////////////////////////////////////////
  // Specification of the instruction in E, given that M completes
  ///////////////////////////////////////////
  logic        DefE, TakenE, RdWriteE, UsesRs1E, UsesRs2E, LoadE, StoreE, AtAE;
  logic [31:0] NextPCE, RdValE, MemAdrE, StoreWordE, Rs1E, Rs2E, PCFromM;
  logic [4:0]  RdE;
  logic [1:0]  MemSizeE;
  logic [3:0]  StoreStrbE;

  assign Rs1E = InstrE[18:15] == 0 ? '0 : (ValidM & RdWriteM & RdM[3:0] == InstrE[18:15]) ? RdValM : SpecRF[InstrE[18:15]];
  assign Rs2E = InstrE[23:20] == 0 ? '0 : (ValidM & RdWriteM & RdM[3:0] == InstrE[23:20]) ? RdValM : SpecRF[InstrE[23:20]];
  rv32e_spec specE(.Instr(InstrE), .PC(PCE), .Rs1Val(Rs1E), .Rs2Val(Rs2E), .LoadWord('0),
    .Defined(DefE), .NextPC(NextPCE), .Taken(TakenE), .RdWrite(RdWriteE), .Rd(RdE), .RdVal(RdValE), .UsesRs1(UsesRs1E), .UsesRs2(UsesRs2E),
    .Load(LoadE), .Store(StoreE), .MemAdr(MemAdrE), .MemSize(MemSizeE), .StoreStrb(StoreStrbE), .StoreWord(StoreWordE));
  assign AtAE    = MemAdrE[31:2] == A;
  assign PCFromM = ValidM ? NextPCM : SpecPC;

  ///////////////////////////////////////////
  // Inductive invariant
  ///////////////////////////////////////////
  logic OKE, OKD;          // everything older than E, D is defined
  logic FreshE, FreshD;    // nothing older than E, D stores to word A
  logic SeqD;              // D and F are on the correct path

  assign OKE    = ~Undefined & (~ValidM | DefM);
  assign OKD    = OKE & (~ValidE | DefE);
  assign FreshE = ~StoredA & ~(ValidM & StoreM & AtAM);
  assign FreshD = FreshE & ~(ValidE & StoreE & AtAE);
  assign SeqD   = OKD & ~(ValidE & TakenE);

  // bus interface: holds for any program
  always_comb if (~reset) begin
    inv_istate:  assert (IState <= DONE);
    inv_lstate:  assert (LState <= DONE);
    inv_lmem:    assert (LState == ADR | dut.MemRWM != 2'b00);
    inv_ldph:    assert ((LState == DATA) == (DphValid & ~DphFetch));
    inv_xfers:   assert (Transfers == {1'b0, LState != ADR});
    inv_reqdly:  assert (~dut.ebu.ebu.ebufsmarb.IFUReqDelay | Arbitrate | IState == DATA | LState == DONE);
    inv_together: assert (LState != ADR | dut.MemRWM == 2'b00 | (IState != DATA & ~dut.ebu.ebu.ebufsmarb.IFUReqDelay));
    if (DphValid & DphFetch) inv_fetchrd: assert (~DphWrite & DphSize == 3'd2);
    if (LState == DATA) begin
      inv_lphase: assert (DphAdr == {2'b00, dut.lsu.IEUAdrM} & DphWrite == dut.MemRWM[0] & DphSize == dut.lsu.LSUSizeM);
      inv_lwdata: assert (HWDATA == dut.lsu.LSUWriteDataM & HWSTRB == dut.lsu.ByteMaskM);
      inv_lready: assert (Arbitrate | ~dut.ebu.ebu.ebufsmarb.IFUReqDelay);
    end
    if (Arbitrate) begin
      inv_arb:   assert (LState == DATA & IState == DATA & ~dut.PCSrcE);
      inv_saved: assert (dut.ebu.ebu.IFUInput.HTRANSSave == 2'b10 & ~dut.ebu.ebu.IFUInput.HWRITESave & dut.ebu.ebu.IFUInput.HSIZESave == 3'd2);
    end
    if (IState == DATA) begin
      if (Arbitrate) inv_isaved: assert (dut.ebu.ebu.IFUInput.HADDRSave == {2'b00, PCF[31:2], 2'b00});
      else           inv_iphase: assert (DphValid & DphFetch & DphAdr == {2'b00, PCF[31:2], 2'b00});
    end
  end

  // bubbles have no effect
  always_comb if (~reset) begin
    if (~ValidM) inv_bubM: assert (~(dut.ieu.c.RegWriteM & dut.RdM != 0) & dut.MemRWM == 0);
    if (~ValidE) inv_bubE: assert (~(dut.ieu.c.RegWriteE & dut.RdE != 0) & dut.MemRWE == 0 & ~dut.PCSrcE);
    if (~ValidD) inv_bubD: assert (InstrD == NOP);
  end

  // instruction in M
  always_comb if (~reset & ~Undefined) begin
    inv_rdW:     assert (~(dut.ieu.c.RegWriteW & dut.ieu.c.RdW[4]));
    inv_pcalign: assert (SpecPC[1:0] == 2'b00);
    if (ValidM) begin
      inv_pcM:    assert (PCM == SpecPC);
      inv_instrM: assert (~(PCM[31:2] == A & ~StoredA) | InstrM == SpecMem);
      if (DefM) begin
        inv_memrwM: assert (dut.MemRWM == {LoadM, StoreM});
        inv_regwM:  assert ((dut.ieu.c.RegWriteM & dut.RdM != 0) == RdWriteM);
        if (RdWriteM)          inv_rdM:   assert (dut.RdM == RdM & dut.ieu.c.ResultSrcM == {2'b00, LoadM});
        if (RdWriteM & ~LoadM) inv_resM:  assert (dut.ieu.dp.IEUResultM == RdValM);
        if (LoadM | StoreM)    inv_adrM:  assert (dut.lsu.IEUAdrM == MemAdrM & dut.Funct3M == InstrM[14:12]);
        if (StoreM)            inv_dataM: assert (dut.WriteDataM == Rs2M);
        if (LoadM & LState == DONE)
          inv_loadM: assert (dut.lsu.bus.passthrough.FetchBuffer == LoadWord & (~AtAM | ((LoadWord ^ SpecMem) & BytesM) == '0));
      end
    end
    if (~ValidM | DefM) inv_mem: assert (BusMem == ((ValidM & LState == DONE) ? SpecMemStored : SpecMem));
  end

  // instruction in E
  always_comb if (~reset & OKE & ValidE) begin
    inv_pcE:    assert (PCE == PCFromM);
    inv_instrE: assert (~(PCE[31:2] == A & FreshE) | InstrE == SpecMem);
    inv_luE:    assert (~(ValidM & LoadM & RdWriteM & (RdM == InstrE[19:15] | RdM == InstrE[24:20])));
    if (DefE) begin
      if (UsesRs1E)          inv_rs1E:   assert (dut.ForwardedSrcAE == Rs1E);
      if (UsesRs2E)          inv_rs2E:   assert (dut.ForwardedSrcBE == Rs2E);
      inv_memrwE: assert (dut.MemRWE == {LoadE, StoreE});
      inv_regwE:  assert ((dut.ieu.c.RegWriteE & dut.RdE != 0) == RdWriteE);
      inv_takenE: assert (dut.PCSrcE == TakenE);
      if (TakenE)            inv_targE:  assert (dut.IEUAdrE == NextPCE);
      if (RdWriteE)          inv_rdE:    assert (dut.RdE == RdE & dut.ieu.c.ResultSrcE == {2'b00, LoadE});
      if (RdWriteE & ~LoadE) inv_resE:   assert (dut.ieu.dp.IEUResultE == RdValE);
      if (LoadE | StoreE)    inv_adrE:   assert (dut.IEUAdrE == MemAdrE & dut.Funct3E == InstrE[14:12]);
    end
  end

  // instructions in D and F
  always_comb if (~reset & SeqD) begin
    if (ValidD) begin
      inv_pcD:    assert (PCD == (ValidE ? PCE + 32'd4 : PCFromM));
      inv_instrD: assert (~(PCD[31:2] == A & FreshD) | InstrD == SpecMem);
    end
    inv_pcF:    assert (PCF == (ValidD ? PCD + 32'd4 : ValidE ? PCE + 32'd4 : PCFromM));
    if (IState == DONE)
      inv_fetchF: assert (~(PCF[31:2] == A & FreshD) | dut.ifu.FetchBuffer == SpecMem);
  end

  ///////////////////////////////////////////
  // Reachability: the theorem is not vacuous
  ///////////////////////////////////////////
  logic       Good, WasStoreA, WasTaken, Waited1, FetchWaited1, WasBoth;
  logic [2:0] Commits;
  assign Good = Commit & ~Undefined & DefM & SpecPC[31:2] == A & ~StoredA;
  always_ff @(posedge clk)
    if (reset) {Commits, WasStoreA, WasTaken} <= '0;
    else if (Commit) begin
      Commits   <= Commits + {2'b0, ~&Commits};
      WasStoreA <= StoreM & AtAM & DefM & ~Undefined;
      WasTaken  <= TakenM & DefM & ~Undefined;
    end
  // the instruction in M has met a wait state of its own transfer; a fetch has met a wait state
  always_ff @(posedge clk)
    if (reset | ~dut.StallW) {Waited1, WasBoth} <= '0;
    else begin
      WasBoth  <= WasBoth  | Arbitrate;                      // its transfer went before a fetch that started with it
      Waited1  <= Waited1  | LState == DATA & ~HREADY;
    end
  always_ff @(posedge clk) FetchWaited1 <= ~reset & (FetchWaited1 | DphValid & DphFetch & ~HREADY);
  for (genvar f = 0; f < 8; f++) begin : cov
    always_comb begin
      if (InstrM[14:12] == f) begin
        cov_opimm:  cover (Good & InstrM[6:0] == 7'b0010011 & RdWriteM);
        cov_op:     cover (Good & InstrM[6:0] == 7'b0110011 & RdWriteM);
        if (f == 5) cov_srai:   cover (Good & InstrM[6:0] == 7'b0010011 & InstrM[30] & RdWriteM);
        if (f == 0 | f == 5) cov_subsra: cover (Good & InstrM[6:0] == 7'b0110011 & InstrM[30] & RdWriteM);
        if (f != 2 & f != 3) cov_brt:    cover (Good & InstrM[6:0] == 7'b1100011 & TakenM);
        if (f != 2 & f != 3) cov_brn:    cover (Good & InstrM[6:0] == 7'b1100011 & ~TakenM);
        if (f < 3)           cov_store:  cover (Good & StoreM);
        if (f < 3 | f == 4 | f == 5) cov_load: cover (Good & LoadM & RdWriteM);
      end
    end
  end
  always_comb begin
    cov_lui:     cover (Good & InstrM[6:0] == 7'b0110111 & RdWriteM);
    cov_auipc:   cover (Good & InstrM[6:0] == 7'b0010111 & RdWriteM);
    cov_jal:     cover (Good & InstrM[6:0] == 7'b1101111 & RdWriteM);
    cov_jalr:    cover (Good & InstrM[6:0] == 7'b1100111 & RdWriteM);
    cov_fence:   cover (Good & InstrM[6:0] == 7'b0001111);
    cov_stld:    cover (Commit & ~Undefined & DefM & LoadM & AtAM & WasStoreA & SpecMem == 32'hdeadbeef);
    cov_target:  cover (Good & WasTaken);
    cov_undef:   cover (~reset & Undefined);
    cov_five:    cover (~reset & Commits == 3'd5 & ~Undefined);
    cov_ldwait:  cover (Good & LoadM & Waited1);
    cov_stwait:  cover (Good & StoreM & Waited1);
    cov_fetwait: cover (Good & RdWriteM & FetchWaited1);
    cov_both:    cover (Good & LoadM & WasBoth);
  end
`ifdef EXTSTALL
  logic Stalled1;                                            // the instruction in M has met ExternalStall
  always_ff @(posedge clk) Stalled1 <= ~reset & dut.StallW & (Stalled1 | ValidM & ExternalStall);
  always_comb begin
    cov_alustal: cover (Good & RdWriteM & ~LoadM & Stalled1);
    cov_ldstall: cover (Good & LoadM & Waited1 & Stalled1);
    cov_ststall: cover (Good & StoreM & Stalled1);
  end
`endif
endmodule
