///////////////////////////////////////////
// rv32imc_refine.sv
//
// Purpose: Refinement of the rv32imc core to rv32imc_spec: environment, theorem and inductive invariant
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
import rv32imc_pkg::*;
`include "parameter-defs.vh"

module rv32imc_refine (
  input logic        clk, reset,
  input logic        HREADY, HRESP, ExternalStall,         // unconstrained every cycle
  input logic        MTimerInt, MExtInt, SExtInt, MSwInt,
  input logic [63:0] MTIME_CLINT,
  input logic [31:0] HRDATA,                               // peripherals may return anything
  input logic [31:0] AnyData,                              // what the specification gets on byte lanes that a load does not ask for
  input logic        AnyBank, AnyHalf                      // pick the tracked halfword of instruction memory
);

  localparam logic [2:0] ADR = 3'd0, DATA = 3'd1, DONE = 3'd2;  // busfsm states
  localparam logic [31:0] NOP = 32'h00000013;
  localparam logic [6:0] OP_JAL = 7'b1101111, OP_BRANCH = 7'b1100011;

  ///////////////////////////////////////////
  // Core
  ///////////////////////////////////////////
  logic        HCLK, HRESETn, HWRITE, HMASTLOCK;
  logic [33:0] HADDR;
  logic [31:0] HWDATA;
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
  logic ResetQ = 1'b0;                         // reset was also high in the previous cycle
  always_ff @(posedge clk) {Started, ResetQ} <= {1'b1, Started & reset};
  always_comb if (~Started) start_in_reset: assume (reset);

  ///////////////////////////////////////////
  // Memories: one arbitrary halfword IA of the IROM, one arbitrary word DA of the DTIM
  ///////////////////////////////////////////
  logic [31:1] IA;
  logic [15:0] IMem;
  logic [31:2] DA;
  logic [31:0] DMem;
  logic        Bank, Half;

  always_ff @(posedge clk) if (~Started) {Bank, Half} <= {AnyBank, AnyHalf};
  assign IA   = {P.IROM_BASE[31:23], Bank ? dut.ifu.irom.irom.banks.bank1.Row : dut.ifu.irom.irom.banks.bank0.Row, Bank, Half};
  assign IMem = 16'((Bank ? dut.ifu.irom.irom.banks.bank1.Word : dut.ifu.irom.irom.banks.bank0.Word) >> {Half, 4'b0});
  assign DA   = {P.DTIM_BASE[31:23], dut.lsu.dtim.dtim.ram.Row};
  assign DMem = dut.lsu.dtim.dtim.ram.Word;

  // Raw is the instruction that memory holds at PC, as far as the tracked halfword tells
  function automatic logic Fetched(input logic [31:0] PC, Raw);
    Fetched = ~(PC[31:1] == IA & Raw[15:0] != IMem) & ~(Raw[1:0] == 2'b11 & PC[31:1] + 31'd1 == IA & Raw[31:16] != IMem);
  endfunction

  ///////////////////////////////////////////
  // Bus transfer in its data phase.  Only loads and stores use the bus; instructions come from the IROM through its own port.
  ///////////////////////////////////////////
  logic        DphValid, DphWrite;
  logic [33:0] DphAdr;
  logic [2:0]  DphSize;
  logic [3:0]  DphLanes;                       // the byte lanes that its size and address name
  always_ff @(posedge clk)
    if (reset)       DphValid <= 1'b0;
    else if (HREADY) DphValid <= HTRANS[1];
  always_ff @(posedge clk) if (HREADY) {DphWrite, DphAdr, DphSize} <= {HWRITE, HADDR, HSIZE};
  assign DphLanes = (DphSize == 3'd0 ? 4'b0001 : DphSize == 3'd1 ? 4'b0011 : 4'b1111) << DphAdr[1:0];

  ///////////////////////////////////////////
  // Taps
  ///////////////////////////////////////////
  logic        ValidD, ValidE, ValidM, Commit;
  logic [31:0] InstrE, InstrM, PCF, PCD, PCE, PCM, RawD, RawE, RawM, IROMInstrF;
  logic [2:0]  IState, LState;
  logic        SpillF;                         // F fetches the second half of an instruction
  logic        BPWrongE, PredTakenE, RegWriteM, RegWriteE;
  logic [1:0]  DivState;

  assign {ValidD, ValidE, ValidM} = {dut.InstrValidD, dut.InstrValidE, dut.InstrValidM};
  assign Commit     = ValidM & ~dut.StallW & ~reset;
  assign PCF        = dut.ifu.PCF;
  assign PCD        = dut.ifu.PCD;
  assign PCE        = dut.PCE;
  assign PCM        = dut.PCM;
  assign RawD       = dut.ifu.InstrRawD;
  assign InstrE     = dut.ifu.InstrE;
  assign InstrM     = dut.InstrM;
  assign IROMInstrF = dut.ifu.IROMInstrF;
  assign SpillF     = dut.ifu.Spill.SelSpillF;
  assign BPWrongE   = dut.BPWrongE;
  assign PredTakenE = dut.ifu.bpred.bpred.staticbp.StaticPredictor.PredTakenE;
  assign DivState   = dut.mdu.mdu.div.div.state;
  assign RegWriteE  = dut.ieu.c.RegWriteE & dut.RdE != 0;
  assign RegWriteM  = dut.ieu.c.RegWriteM & dut.RdM != 0;
  assign IState     = dut.ifu.bus.passthrough.ahbinterface.busfsm.CurrState;
  assign LState     = dut.lsu.bus.passthrough.ahbinterface.busfsm.CurrState;

  // carry the instruction as fetched along the pipeline
  always_ff @(posedge clk) if (~dut.StallE) RawE <= RawD;
  always_ff @(posedge clk) if (~dut.StallM) RawM <= RawE;

  ///////////////////////////////////////////
  // Specification machine: steps once per instruction leaving M
  ///////////////////////////////////////////
  csrs_t             SpecCSR;
  logic [63:0]       SpecCycle;
  logic [31:0]       SpecPC, SpecMem;
  logic [31:1][31:0] SpecRF;
  logic              Undefined;    // nothing is claimed any more
  logic              UndefinedQ, InterruptQ, GoneM, HasWaited;
  logic [31:0]       BusWord;      // last data word the bus returned, with arbitrary values in the lanes that were not asked for
  logic [3:0]        BusLanes;     // the lanes that it did ask for
  logic [1:0]        Transfers;    // data transfers started since the last commit (saturating)

  logic        IllegalM, SysM, CsrM, MisalignedM, AccessFaultM, TrapM, RetM, IntEnabledM, WfiM, CsrWriteM, NormM;
  logic [31:0] FaultAdrM, CsrValM, CsrNewM, ExecNextPCM, ExecValM;
  logic [6:0][63:0] CountersM;
  csrs_t       CurCSRM, NextCSRM, DutCSR;
  logic        CompM, FaultM, TakenM, RdWriteM, UsesRs1M, UsesRs2M, LoadM, StoreM, TIMM, MulDivM;
  logic [31:0] SInstrM, NextPCM, RdValM, MemAdrM, StoreWordM, Rs1M, Rs2M, SpecMemNext, LoadWordM;
  logic [4:0]  RdM;
  logic [1:0]  MemSizeM;
  logic [3:0]  StoreStrbM;
  logic [2:0]  MulDivOpM;
  logic        AtAM;               // M accesses word DA

  assign Rs1M = SInstrM[19:15] == 0 ? '0 : SpecRF[SInstrM[19:15]];
  assign Rs2M = SInstrM[24:20] == 0 ? '0 : SpecRF[SInstrM[24:20]];
  rv32imc_spec #(P) specM(.Raw(RawM), .PC(SpecPC), .Rs1Val(Rs1M), .Rs2Val(Rs2M), .LoadWord(LoadWordM),
    .Product(dut.mdu.mdu.mul.ProdM), .Quotient(dut.mdu.mdu.div.div.QuotM), .Remainder(dut.mdu.mdu.div.div.RemM), .MulDiv(MulDivM), .MulDivOp(MulDivOpM), .Instr(SInstrM), .Compressed(CompM), .FetchFault(FaultM),
    .FetchFaultAdr(FaultAdrM), .Illegal(IllegalM), .Sys(SysM), .Csr(CsrM), .Misaligned(MisalignedM), .AccessFault(AccessFaultM),
    .NextPC(ExecNextPCM), .Taken(TakenM), .RdWrite(RdWriteM), .Rd(RdM), .RdVal(ExecValM), .UsesRs1(UsesRs1M), .UsesRs2(UsesRs2M),
    .Load(LoadM), .Store(StoreM), .TIM(TIMM), .MemAdr(MemAdrM), .MemSize(MemSizeM), .StoreStrb(StoreStrbM), .StoreWord(StoreWordM));
  always_comb begin
    CurCSRM = SpecCSR;
  end
  rv32imc_priv privM(.S(CurCSRM), .PC(SpecPC), .Instr(SInstrM), .Raw(CompM ? {16'b0, RawM[15:0]} : RawM), .Rs1Val(Rs1M), .MemAdr(MemAdrM),
    .FetchFaultAdr(FaultAdrM), .FetchFault(FaultM), .Illegal(IllegalM), .Sys(SysM), .Csr(CsrM), .Load(LoadM), .Store(StoreM),
    .Misaligned(MisalignedM), .AccessFault(AccessFaultM), .ExecNextPC(ExecNextPCM), .Counters(CountersM), .IP({MExtInt, MTimerInt, MSwInt}),
    .TakeInt(dut.priv.priv.InterruptM), .Timeout(dut.priv.priv.pmd.TWTimeoutM), .N(NextCSRM), .NextPC(NextPCM), .Trap(TrapM), .Ret(RetM),
    .IntEnabled(IntEnabledM), .Wfi(WfiM), .CsrWrite(CsrWriteM), .CsrVal(CsrValM), .CsrNew(CsrNewM));
  assign RdValM = CsrM ? CsrValM : ExecValM;
  assign NormM  = ~FaultM & ~IllegalM;                       // decodes to an instruction

  // present values of the counters.  Only those of cycles and of retired instructions are specified.
  for (genvar i = 0; i < 7; i++) begin : counters
    if (i == 0)      assign CountersM[i] = SpecCycle;
    else if (i == 1) assign CountersM[i] = MTIME_CLINT;
    else             assign CountersM[i] = {dut.priv.priv.csr.counters.HPMCOUNTERH_REGW[i], dut.priv.priv.csr.counters.HPMCOUNTER_REGW[i]};
  end

  // the same CSR state in the core
  always_comb begin
    DutCSR.Priv      = dut.PrivilegeModeW;
    DutCSR.MIE       = dut.priv.priv.csr.csrsr.STATUS_MIE;
    DutCSR.MPIE      = dut.priv.priv.csr.csrsr.STATUS_MPIE;
    DutCSR.MPRV      = dut.priv.priv.csr.csrsr.STATUS_MPRV;
    DutCSR.TW        = dut.priv.priv.csr.csrsr.STATUS_TW;
    DutCSR.MPP       = dut.priv.priv.csr.csrsr.STATUS_MPP;
    DutCSR.IE        = {dut.priv.priv.MIE_REGW[11], dut.priv.priv.MIE_REGW[7], dut.priv.priv.MIE_REGW[3]};
    DutCSR.Tvec      = dut.priv.priv.csr.csrm.MTVEC_REGW;
    DutCSR.Scratch   = dut.priv.priv.csr.csrm.MSCRATCH_REGW;
    DutCSR.EPC       = dut.priv.priv.csr.csrm.MEPC_REGW;
    DutCSR.Tval      = dut.priv.priv.csr.csrm.MTVAL_REGW;
    DutCSR.Cause     = dut.priv.priv.csr.csrm.MCAUSE_REGW;
    DutCSR.CounterEn = dut.priv.priv.csr.csrm.MCOUNTEREN_REGW[6:0];
    DutCSR.Inhibit   = dut.priv.priv.csr.csrm.MCOUNTINHIBIT_REGW[6:0];
    for (int i = 3; i < 7; i++) DutCSR.Event[i] = dut.priv.priv.csr.counters.MHPMEVENT_REGW[i];
    DutCSR.Instret   = CountersM[2];
  end
  // GoneM: the interrupt that the core was about to take is gone.  Only ExternalStall leaves time for that
  always_ff @(posedge clk) InterruptQ <= dut.priv.priv.InterruptM & ~Commit & ~reset;
  // the WFI in M has been there for a cycle in which no interrupt was pending
  always_ff @(posedge clk) HasWaited <= ValidM & WfiM & ~Commit & ~reset & (HasWaited | ({MExtInt, MTimerInt, MSwInt} & SpecCSR.IE) == 0);
  assign GoneM = InterruptQ & ~dut.priv.priv.InterruptM;
`ifdef EXTSTALL
  // This core has a known problem then (see README.md), so its proof stops.  STRICT_INT does not stop, and has to fail.
  logic Withdrawn;
  `ifdef STRICT_INT
  assign Withdrawn = 1'b0;
  `else
  assign Withdrawn = GoneM;
  `endif
  assign Undefined = UndefinedQ | Withdrawn;
`else
  assign Undefined = UndefinedQ;
`endif

  assign AtAM = TIMM & MemAdrM[31:2] == DA;
  // the tracked word has its specified value; another DTIM word and the bus give what the memory returned
  assign LoadWordM = ~TIMM ? BusWord : AtAM ? SpecMem : dut.lsu.DTIMReadDataWordM;
  for (genvar b = 0; b < 4; b++) begin : specmem
    assign SpecMemNext[8*b+:8] = (StoreM & AtAM & ~TrapM & StoreStrbM[b]) ? StoreWordM[8*b+:8] : SpecMem[8*b+:8];
  end

  always_ff @(posedge clk)
    if (reset) begin
      SpecPC    <= P.RESET_VECTOR[31:0];
      SpecRF    <= '0;
      UndefinedQ <= ~ResetQ;       // claim nothing until reset has lasted two cycles
      SpecMem   <= dut.lsu.dtim.dtim.ram.WordNext;
      SpecCSR   <= '0;
      SpecCSR.Priv <= P.M_MODE;
    end else if (~Commit) UndefinedQ <= Undefined;
    else begin
      SpecPC    <= NextPCM;
      if (RdWriteM & ~TrapM) SpecRF[RdM] <= RdValM;
      SpecCSR   <= NextCSRM;
      UndefinedQ <= Undefined;
      SpecMem   <= SpecMemNext;
    end

  // mcycle counts every cycle that mcountinhibit allows; a write to either half replaces the increment of the 64-bit counter
  always_ff @(posedge clk)
    if (reset) SpecCycle <= '0;
    else if (Commit & CsrWriteM & SInstrM[31:20] == 12'hB00) SpecCycle <= {SpecCycle[63:32], CsrNewM};
    else if (Commit & CsrWriteM & SInstrM[31:20] == 12'hB80) SpecCycle <= {CsrNewM, SpecCycle[31:0]};
    else                                                     SpecCycle <= SpecCycle + {63'b0, ~SpecCSR.Inhibit[0]};

  // AHB lets a subordinate drive anything on the other lanes, so the result of a load must not depend on them
  always_ff @(posedge clk) if (HREADY & DphValid & ~DphWrite) BusLanes <= DphLanes;
  for (genvar b = 0; b < 4; b++) begin : busword
    always_ff @(posedge clk) if (HREADY & DphValid & ~DphWrite) BusWord[8*b+:8] <= DphLanes[b] ? HRDATA[8*b+:8] : AnyData[8*b+:8];
  end
  always_ff @(posedge clk)
    if (reset | ~dut.StallW)                     Transfers <= 2'd0;
    else if (HREADY & HTRANS[1] & ~Transfers[1]) Transfers <= Transfers + 2'd1;

  ///////////////////////////////////////////
  // Specification of the instruction in E, given that M completes
  ///////////////////////////////////////////
  logic        IllegalE, SysE, CsrE, NormE;
  logic        CompE, FaultE, TakenE, RdWriteE, UsesRs1E, UsesRs2E, LoadE, StoreE, TIME, MulDivE;
  logic [31:0] SInstrE, NextPCE, RdValE, MemAdrE, StoreWordE, Rs1E, Rs2E, PCFromM, LinkD;
  logic [4:0]  RdE;
  logic [1:0]  MemSizeE;
  logic [3:0]  StoreStrbE;
  logic [2:0]  MulDivOpE;

  assign Rs1E = SInstrE[19:15] == 0 ? '0 : (ValidM & RdWriteM & RdM == SInstrE[19:15]) ? RdValM : SpecRF[SInstrE[19:15]];
  assign Rs2E = SInstrE[24:20] == 0 ? '0 : (ValidM & RdWriteM & RdM == SInstrE[24:20]) ? RdValM : SpecRF[SInstrE[24:20]];
  rv32imc_spec #(P) specE(.Raw(RawE), .PC(PCE), .Rs1Val(Rs1E), .Rs2Val(Rs2E), .LoadWord('0),
    .Product('0), .Quotient('0), .Remainder('0), .MulDiv(MulDivE), .MulDivOp(MulDivOpE), .Instr(SInstrE), .Compressed(CompE), .FetchFault(FaultE),
    .FetchFaultAdr(), .Illegal(IllegalE), .Sys(SysE), .Csr(CsrE), .Misaligned(), .AccessFault(), .NextPC(NextPCE), .Taken(TakenE), .RdWrite(RdWriteE), .Rd(RdE), .RdVal(RdValE), .UsesRs1(UsesRs1E), .UsesRs2(UsesRs2E),
    .Load(LoadE), .Store(StoreE), .TIM(TIME), .MemAdr(MemAdrE), .MemSize(MemSizeE), .StoreStrb(StoreStrbE), .StoreWord(StoreWordE));
  assign NormE   = ~FaultE & ~IllegalE;
  assign PCFromM = ValidM ? NextPCM : SpecPC;
  assign LinkD   = PCD + (RawD[1:0] == 2'b11 ? 32'd4 : 32'd2);

  // the multiplier and divider results are those of the operands and operation the instruction specifies
  logic MulOpsM, DivOpsM;
  assign MulOpsM = dut.mdu.mdu.mul.A == Rs1M & dut.mdu.mdu.mul.B == Rs2M & dut.mdu.mdu.mul.F == MulDivOpM;
  assign DivOpsM = dut.mdu.mdu.div.div.A == Rs1M & dut.mdu.mdu.div.div.B == Rs2M & dut.mdu.mdu.div.div.Signed == ~MulDivOpM[0] &
                   dut.mdu.mdu.div.div.Finished;

  logic OKE, OKD, SeqD;            // everything older than E, D is defined and does not redirect the program; D and F are on the correct path
  assign OKE  = ~Undefined & (~ValidM | (~TrapM & ~RetM));
  assign OKD  = OKE & (~ValidE | NormE);
  assign SeqD = OKD & ~(ValidE & BPWrongE);

  ///////////////////////////////////////////
  // Theorem
  ///////////////////////////////////////////
  always_comb if (~reset & ~Undefined) begin
    // registers and memory always match
    thm_regs: assert (dut.ieu.dp.regf.model.rfNow == SpecRF);
    thm_mem:  assert (DMem == SpecMem);
    // so do the CSRs
    thm_csrs: assert ({DutCSR.Priv, DutCSR.MIE, DutCSR.MPIE, DutCSR.MPRV, DutCSR.TW, DutCSR.MPP, DutCSR.IE, DutCSR.CounterEn, DutCSR.Inhibit} ==
                      {SpecCSR.Priv, SpecCSR.MIE, SpecCSR.MPIE, SpecCSR.MPRV, SpecCSR.TW, SpecCSR.MPP, SpecCSR.IE, SpecCSR.CounterEn, SpecCSR.Inhibit});
    thm_trapcsrs: assert ({DutCSR.Tvec, DutCSR.Scratch, DutCSR.EPC, DutCSR.Tval, DutCSR.Cause, DutCSR.Event} ==
                          {SpecCSR.Tvec, SpecCSR.Scratch, SpecCSR.EPC, SpecCSR.Tval, SpecCSR.Cause, SpecCSR.Event});
    thm_cycle:    assert ({dut.priv.priv.csr.counters.HPMCOUNTERH_REGW[0], dut.priv.priv.csr.counters.HPMCOUNTER_REGW[0]} == SpecCycle);
    thm_instret:  assert (DutCSR.Instret == SpecCSR.Instret);
    if (Commit) begin
      // instructions retire in program order, and each is what memory holds at its address
      thm_pc:    assert (PCM == SpecPC);
      thm_instr: assert (FaultM | Fetched(SpecPC, RawM));
      // each load or store to a peripheral makes exactly one bus transfer, and other instructions make none
      thm_once: assert (Transfers == {1'b0, (LoadM | StoreM) & ~TIMM & ~TrapM});
      thm_trap: assert (dut.TrapM == TrapM & (dut.RetM & ~dut.TrapM) == RetM);
      if (MulDivM) thm_muldiv: assert (MulDivOpM[2] ? DivOpsM : MulOpsM);
      thm_load: assert (~(LoadM & AtAM & ~TrapM) | dut.lsu.DTIMReadDataWordM == SpecMem);
      // An interrupt is taken only if it is pending and enabled.  An enabled one is taken now, except on a WFI that has waited and
      // on a completed bus access; both retire first.
      thm_intok:   assert (~dut.priv.priv.InterruptM | IntEnabledM);
      if (IntEnabledM & ~TrapM) thm_intnow: assert (HasWaited | ((LoadM | StoreM) & ~TIMM));
      // WFI retires only when an interrupt is pending, and gives up only where mstatus.TW allows it
      thm_waited:  assert (~(HasWaited & dut.priv.priv.InterruptM));  // it retires before an interrupt is taken
      if (WfiM & ~TrapM) thm_wfi: assert (({MExtInt, MTimerInt, MSwInt} & SpecCSR.IE) != 0);
      thm_timeout: assert (~dut.priv.priv.pmd.TWTimeoutM | FaultM | (WfiM & SpecCSR.TW & SpecCSR.Priv == P.U_MODE));
    end
    // and it does not wait longer than that, but for one cycle if the fetch then needs a second half
`ifdef EXTSTALL
    if (ValidM & WfiM & ~Commit & ~ExternalStall & ~dut.IFUStallF) thm_wake: assert (({MExtInt, MTimerInt, MSwInt} & SpecCSR.IE) == 0);
`else
    if (ValidM & WfiM & ~Commit & ~dut.IFUStallF) thm_wake: assert (({MExtInt, MTimerInt, MSwInt} & SpecCSR.IE) == 0);
`endif
    // transfers start only for the instruction in M, with its address, size and direction
    if (HREADY & HTRANS[1])
      thm_xfer: assert (ValidM & (((LoadM | StoreM) & ~TIMM & ~TrapM & HWRITE == StoreM & HADDR == {2'b00, MemAdrM} & HSIZE == {1'b0, MemSizeM})));
    if (DphValid & DphWrite) begin
      thm_strb: assert (HWSTRB == StoreStrbM);
      thm_wdata: assert (((HWDATA ^ StoreWordM) & {{8{HWSTRB[3]}}, {8{HWSTRB[2]}}, {8{HWSTRB[1]}}, {8{HWSTRB[0]}}}) == 32'b0);
    end
  end

  logic FetchStallQ;
  always_ff @(posedge clk) FetchStallQ <= dut.IFUStallF & ~dut.FlushD & ~reset;
  always_comb if (~reset & FetchStallQ) thm_fetchstall: assert (~dut.IFUStallF);

`ifdef EXTSTALL
  // ExternalStall holds the pipeline
  always_comb if (~reset & ExternalStall) thm_extstall: assert (~Commit & dut.StallF & dut.StallD & dut.StallE & dut.StallM);
`endif

  // Progress: until the next instruction in program order is undefined, an instruction retires within 29 cycles
  // that have HREADY = 1, and ExternalStall = 0 with EXTSTALL.  The other cycles in between may be any number.
  logic [5:0] Waited, Rank;
  logic [2:0] DataLeft;
  logic [4:0] DivLeft;
  logic       NextDef;
  assign NextDef = ~Undefined & ~(ValidM & WfiM);
  always_ff @(posedge clk)
    if (reset | Commit) Waited <= '0;
`ifdef EXTSTALL
    else if (HREADY & ~ExternalStall) Waited <= Waited + 6'd1;
`else
    else if (HREADY) Waited <= Waited + 6'd1;
`endif
  always_comb if (~reset & NextDef) thm_progress: assert (Waited < 6'd29);

  ///////////////////////////////////////////
  // Contract of the multiplier, bus signals, WFI limit and hpm counters
  ///////////////////////////////////////////
  logic       WasReset;
  logic [2:0] IPM;
  assign IPM = {MExtInt, MTimerInt, MSwInt};
  always_ff @(posedge clk) WasReset <= reset | ~Started;
`ifdef EXTSTALL
  // the proof stops for a withdrawn interrupt only after ExternalStall, and only if an interrupt input fell
  logic       ExtStallQ;
  logic [2:0] IPQ;
  always_ff @(posedge clk) {ExtStallQ, IPQ} <= {ExternalStall, IPM};
  always_comb if (~reset & ~UndefinedQ) thm_withdrawn: assert (~GoneM | (ExtStallQ & (IPQ & ~IPM) != 0));
  always_comb cov_withdrawn: cover (~reset & ~UndefinedQ & GoneM);
`else
  always_comb if (~reset & ~Undefined) inv_taken: assert (~GoneM);
`endif
  // a valid instruction in M has not had its product cleared by FlushM
  always_comb if (~reset & ValidM) thm_mulflush: assert (~dut.mdu.mdu.mul.Flushed);
  always_comb begin
    thm_hresetn: assert (HRESETn == ~reset);
    thm_single:  assert (HBURST == 3'b000 & ~HMASTLOCK & ~HTRANS[0]);
    thm_hready:  assert (~HTRANS[1] | (HREADY & ~reset));       // no address phase is ever held off
    if (HTRANS[1]) thm_prot: assert (HPROT == 4'b0011);         // privileged data access, in user mode too
  end
  // the mstatus.TW limit is exactly 2^WFI_TIMEOUT_BIT waiting cycles
  logic [P.WFI_TIMEOUT_BIT:0] WaitCycles;
  always_ff @(posedge clk)
    if (reset | ~dut.StallM) WaitCycles <= '0;
    else if (ValidM & WfiM & (IPM & SpecCSR.IE) == 0 & ~WaitCycles[P.WFI_TIMEOUT_BIT]) WaitCycles <= WaitCycles + 1'b1;
  always_comb if (~reset & ~Undefined & ValidM & WfiM) begin
    inv_waitcnt: assert (WaitCycles == dut.priv.priv.pmd.waitcnt.WaitCount);
    thm_twlimit: assert (dut.priv.priv.pmd.TWTimeoutM == (SpecCSR.TW & SpecCSR.Priv == P.U_MODE & WaitCycles[P.WFI_TIMEOUT_BIT]));
  end
  // mhpmcounter3-6 change only by a write, or by one when enabled.  A write to either half replaces the increment
  logic             CsrWriteQ;
  logic [11:0]      CsrAdrQ;
  logic [31:0]      CsrNewQ;
  logic [6:3]       HpmEnQ;
  logic [6:3][63:0] HpmQ;
  always_ff @(posedge clk) begin
    {CsrWriteQ, CsrAdrQ, CsrNewQ} <= {Commit & CsrWriteM & ~Undefined, SInstrM[31:20], CsrNewM};
    for (int i = 3; i < 7; i++) begin HpmEnQ[i] <= ~SpecCSR.Inhibit[i] & SpecCSR.Event[i] != 0; HpmQ[i] <= CountersM[i]; end
  end
  for (genvar i = 3; i < 7; i++) begin : hpm
    logic [63:0] Same;
    logic        WriteLo, WriteHi;
    assign WriteLo = CsrWriteQ & CsrAdrQ == 12'hB00 + i;
    assign WriteHi = CsrWriteQ & CsrAdrQ == 12'hB80 + i;
    assign Same = {WriteHi ? CsrNewQ : HpmQ[i][63:32], WriteLo ? CsrNewQ : HpmQ[i][31:0]};
    always_comb if (~reset & ~Undefined & ~WasReset) thm_hpm: assert (CountersM[i] == Same | (HpmEnQ[i] & ~WriteLo & ~WriteHi & CountersM[i] == HpmQ[i] + 64'd1));
  end

  // Rank bounds the cycles left
  assign DataLeft = ~ValidM ? 3'd2 : (dut.MemRWM == 0 | dut.lsu.SelDTIM | LState == DONE) ? 3'd0 : LState == DATA ? 3'd1 : 3'd2;
  assign DivLeft  = ValidM ? 5'd0 : ~ValidE ? 5'd17 : ~dut.IntDivE | DivState == 2'd2 ? 5'd0 : DivState == 2'd1 ? 5'd17 - 5'(dut.mdu.mdu.div.div.step) : 5'd17;
  assign Rank     = (ValidM ? 6'd0 : ValidE ? 6'd2 : ValidD ? 6'd4 : 6'd6) + {5'b0, ~SpillF & ~dut.hzu.FlushDCause} + {3'b0, DataLeft} + {1'b0, DivLeft} + 6'd1;
  always_comb if (~reset & NextDef) inv_rank: assert (Waited + Rank <= 6'd29);

  ///////////////////////////////////////////
  // Inductive invariant
  ///////////////////////////////////////////

  // bus: only the LSU uses it.  Holds for any program.
  always_comb if (~reset) begin
    inv_ifubus: assert (IState == ADR & dut.IFUHTRANS == 2'b00 & ~dut.ebu.ebu.ebufsmarb.CurrState & ~dut.ebu.ebu.ebufsmarb.IFUReqDelay);
    inv_lstate: assert (LState <= DONE);
    inv_lmem:   assert (LState == ADR | (dut.MemRWM != 2'b00 & ~dut.lsu.SelDTIM & ~dut.TrapM));
    inv_exclM:  assert (dut.MemRWM == 0 | ~(dut.PrivilegedM | dut.CSRReadM | dut.CSRWriteM));
    inv_exclE:  assert ($onehot0({dut.MemRWE != 0, dut.ieu.c.PrivilegedE, dut.ieu.c.CSRReadE | dut.ieu.c.CSRWriteE, dut.ieu.c.MDUE, dut.BranchE | dut.JumpE | PredTakenE}));
    inv_div:    assert (DivState <= 2'd2 & (DivState == 0 | (ValidE & dut.IntDivE & ~ValidM)));
    if (DivState == 2'd1) inv_step: assert (dut.mdu.mdu.div.div.step >= 6'd1 & dut.mdu.mdu.div.div.step <= 6'd16);
    inv_waited: assert (~dut.priv.priv.WaitedM | (ValidM & dut.priv.priv.pmd.wfiM));
    if (~Undefined & WfiM) inv_haswaited: assert (HasWaited == dut.priv.priv.WaitedM);
    inv_count:  assert (dut.priv.priv.pmd.waitcnt.WaitCount == 0 | dut.priv.priv.WaitedM);
    inv_nowait: assert (~HasWaited | Undefined | (ValidM & WfiM));
    inv_ldph:   assert ((LState == DATA) == DphValid);
    inv_xfers:  assert (Transfers == {1'b0, LState != ADR});
    if (LState == DATA) begin
      inv_lphase: assert (DphAdr == {2'b00, dut.lsu.IEUAdrM} & DphWrite == dut.MemRWM[0] & DphSize == dut.lsu.LSUSizeM);
      inv_lwdata: assert (HWDATA == dut.lsu.LSUWriteDataM & HWSTRB == dut.lsu.ByteMaskM);
    end
  end
  for (genvar b = 0; b < 4; b++) begin : lbuf
    always_comb if (~reset & LState == DONE & ~dut.MemRWM[0] & BusLanes[b])
      inv_lbuf: assert (dut.lsu.bus.passthrough.FetchBuffer[8*b+:8] == BusWord[8*b+:8]);
  end

  // bubbles have no effect
  always_comb if (~reset) begin
    if (~ValidM) inv_bubM: assert (~RegWriteM & dut.MemRWM == 0 & ~dut.TrapM & ~dut.PrivilegedM & ~dut.CSRReadM & ~dut.CSRWriteFenceM);
    if (~ValidE) inv_bubE: assert (~RegWriteE & dut.MemRWE == 0 & ~dut.BranchE & ~dut.JumpE & ~PredTakenE & ~dut.ieu.c.PrivilegedE & ~dut.ieu.c.CSRReadE &
                                   ~dut.ieu.c.CSRWriteE & ~dut.ieu.c.FenceE & ~dut.ieu.c.MDUE);
    if (~ValidE) inv_bubEf: assert (~dut.priv.priv.ppr.InstrAccessFaultE & ~dut.priv.priv.ppr.IllegalIEUFPUInstrE);
    if (~ValidD) inv_bubD: assert (RawD == NOP & ~dut.priv.priv.ppr.InstrAccessFaultD);
  end

  // CSRs
  always_comb if (~reset & ~Undefined) begin
    inv_mie:  assert ((dut.priv.priv.MIE_REGW & ~12'h888) == 0);
    inv_priv: assert ((SpecCSR.Priv == P.M_MODE | SpecCSR.Priv == P.U_MODE) & (SpecCSR.MPP == P.M_MODE | SpecCSR.MPP == P.U_MODE));
    inv_csrs: assert (~SpecCSR.EPC[0] & ~SpecCSR.Tvec[1] & (~SpecCSR.Tvec[0] | SpecCSR.Tvec[5:2] == 0) & ~SpecCSR.Inhibit[1]);
    inv_en:   assert (dut.priv.priv.csr.csrm.MCOUNTEREN_REGW[31:7] == 0 & dut.priv.priv.csr.csrm.MCOUNTINHIBIT_REGW[31:7] == 0 &
                      dut.priv.priv.csr.csrm.MENVCFG_REGW == 0);
  end

  // instruction in M
  always_comb if (~reset & ~Undefined) begin
    inv_pcalign: assert (~SpecPC[0]);
    if (ValidM) begin
      inv_pcM:    assert (PCM == SpecPC);
      inv_rawM:   assert (FaultM | Fetched(PCM, RawM));
      inv_instrM: assert (InstrM == SInstrM);
      inv_faultM: assert (dut.priv.priv.InstrAccessFaultM == FaultM);
      if (FaultM) inv_spillM: assert (dut.ifu.PCSpillM == FaultAdrM);
      else begin
        inv_ctlM:   assert (dut.priv.priv.IllegalIEUFPUInstrM == IllegalM & dut.PrivilegedM == SysM & dut.CSRReadM == CsrM &
                            dut.CSRWriteFenceM == (dut.CSRWriteM | (SysM & SInstrM[31:25] == 7'b0001001)) & dut.CSRWriteM == (CsrM & (SInstrM[13:12] == 2'b01 | SInstrM[19:15] != 0)));
        inv_origM:  assert (dut.InstrOrigM == (CompM ? {16'b0, RawM[15:0]} : RawM));
        if (CsrM & ~SInstrM[14]) inv_srcM: assert (dut.SrcAM == Rs1M);
        if (CsrM) inv_nextM: assert (PCE == ExecNextPCM);
        inv_memrwM: assert (dut.MemRWM == {LoadM, StoreM});
        inv_regwM:  assert (RegWriteM == RdWriteM);
        if (RdWriteM)          inv_rdM:   assert (dut.RdM == RdM & dut.ieu.c.ResultSrcM == (MulDivM ? 3'b011 : CsrM ? 3'b010 : {2'b00, LoadM}));
        if (RdWriteM & ~LoadM & ~MulDivM & ~CsrM) inv_resM: assert (dut.ieu.dp.IEUResultM == RdValM);
        if (LoadM | StoreM)    inv_adrM:  assert (dut.lsu.IEUAdrM == MemAdrM & dut.Funct3M == InstrM[14:12]);
        if (StoreM)            inv_dataM: assert (dut.WriteDataM == Rs2M);
        if (MulDivM)           inv_mdM:   assert (dut.Funct3M == MulDivOpM & (MulDivOpM[2] ? DivOpsM & DivState == 0 : MulOpsM));
        if (LoadM & LState == DONE) inv_lanesM: assert (BusLanes == StoreStrbM);           // which the specification gives for loads too
        if (LoadM & TIMM)      inv_timM:  assert (dut.lsu.dtim.dtim.ram.addrd == MemAdrM[22:2]);
      end
    end
  end

  // instruction in E
  always_comb if (~reset & ~Undefined & ValidE) begin
    inv_instrE: assert (InstrE == SInstrE);
    inv_faultE: assert (dut.priv.priv.ppr.InstrAccessFaultE == FaultE);
    inv_rawE:   assert (FaultE | Fetched(PCE, RawE));
    inv_predE:  assert (PredTakenE == (InstrE[6:0] == OP_JAL | InstrE[6:0] == OP_BRANCH & InstrE[31]));
    inv_stldE:  assert (~(dut.MemRWE[1] & dut.MemRWM[0]));
    if (OKE) begin
      inv_pcE:  assert (PCE == PCFromM);
      inv_luE:  assert (~(ValidM & (LoadM | MulDivM | CsrM) & RdWriteM & (RdM == InstrE[19:15] | RdM == InstrE[24:20])));
      if (FaultE) inv_spillE: assert (dut.ifu.Spill.SelSpillE == (PCE[31:23] == P.IROM_BASE[31:23]));
      else begin
        inv_ctlE: assert (dut.priv.priv.ppr.IllegalIEUFPUInstrE == IllegalE & dut.ieu.c.PrivilegedE == SysE & dut.ieu.c.CSRReadE == CsrE &
                          dut.ieu.c.CSRWriteE == (CsrE & (SInstrE[13:12] == 2'b01 | SInstrE[19:15] != 0)) & dut.ieu.c.MDUE == MulDivE &
                          dut.ieu.c.FenceE == (SysE & SInstrE[31:25] == 7'b0001001));       // SFENCE.VMA, which will trap
        if (UsesRs1E & DivState == 0) inv_rs1E:   assert (dut.ForwardedSrcAE == Rs1E);
        if (UsesRs2E & DivState == 0) inv_rs2E:   assert (dut.ForwardedSrcBE == Rs2E);
        inv_memrwE: assert (dut.MemRWE == {LoadE, StoreE});
        inv_regwE:  assert (RegWriteE == RdWriteE);
        inv_takenE: assert (dut.PCSrcE == TakenE);
        inv_linkE:  assert (dut.ifu.CompressedE == CompE);
        inv_origE:  assert (dut.ifu.genblk12.InstrRawE == RawE[15:0]);
        if (TakenE)            inv_targE:  assert (dut.IEUAdrE == NextPCE);
        if (RdWriteE)          inv_rdE:    assert (dut.RdE == RdE & dut.ieu.c.ResultSrcE == (MulDivE ? 3'b011 : CsrE ? 3'b010 : {2'b00, LoadE}));
        if (RdWriteE & ~LoadE & ~MulDivE & ~CsrE) inv_resE:   assert (dut.ieu.dp.IEUResultE == RdValE);
        if (MulDivE)           inv_mdE:    assert (dut.Funct3E == MulDivOpE);
        if (CsrE & ~SInstrE[14]) inv_srcE: assert (dut.ieu.dp.SrcAE == Rs1E);
        if (DivState != 0)     inv_divE:   assert (dut.mdu.mdu.div.div.A == Rs1E & dut.mdu.mdu.div.div.B == Rs2E & dut.mdu.mdu.div.div.Signed == ~MulDivOpE[0]);
        if (LoadE | StoreE)    inv_adrE:   assert (dut.IEUAdrE == MemAdrE & dut.Funct3E == InstrE[14:12]);
      end
    end
  end

  // instruction in D
  logic FaultD;
  assign FaultD = PCD[31:23] != P.IROM_BASE[31:23] | (RawD[1:0] == 2'b11 & (&PCD[22:1]));
  always_comb if (~reset & ~Undefined & ValidD & ~dut.hzu.FlushDCause) begin
    inv_faultD: assert (dut.priv.priv.ppr.InstrAccessFaultD == FaultD);
    if (FaultD) inv_spillD: assert (dut.ifu.Spill.SelSpillD == (PCD[31:23] == P.IROM_BASE[31:23]));
    inv_rawD:   assert (FaultD | Fetched(PCD, RawD));
    inv_compD:  assert (dut.ifu.genblk11.CompressedD == (RawD[1:0] != 2'b11));
    if (SeqD) inv_pcD: assert (PCD == (ValidE ? NextPCE : PCFromM));
  end

  // the instruction after a CSR access is refetched from PCE, even if E is empty
  always_comb if (~reset & SeqD & ValidE & CsrE) inv_nextE: assert (PCD == NextPCE);

  always_comb if (ResetQ) inv_reset: assert (~SpillF & PCF == P.RESET_VECTOR[31:0]);

  // fetch.  When the fetch is about to be redirected, the instruction in F does not matter.
  logic FInROM;
  assign FInROM = PCF[31:23] == P.IROM_BASE[31:23];
  always_comb if (~reset) begin
    inv_pcF0: assert (~PCF[0]);
    if (~Undefined & SpillF) begin
      inv_spill:  assert (FInROM & (&PCF[22:1]) & dut.ifu.Spill.spill.PCPlus2F == PCF + 32'd2);
      inv_first:  assert (dut.ifu.Spill.spill.InstrFirstHalfF[1:0] == 2'b11 & ~(PCF[31:1] == IA & dut.ifu.Spill.spill.InstrFirstHalfF != IMem));
    end
    if (~Undefined & ~dut.hzu.FlushDCause & ~SpillF & FInROM) begin
      inv_romadr: assert (dut.ifu.irom.irom.banks.AdrD == PCF[2:1] & dut.ifu.irom.irom.banks.bank1.AddrQ == PCF[22:3] &
                          dut.ifu.irom.irom.banks.bank0.AddrQ == PCF[22:3] + {19'b0, PCF[2]});
    end
    if (SeqD & ~dut.hzu.FlushDCause) inv_pcF: assert (PCF == (ValidD ? LinkD : ValidE ? NextPCE : PCFromM));
  end

  ///////////////////////////////////////////
  // Reachability: the theorem is not vacuous
  ///////////////////////////////////////////
  logic       Good, WasStoreA, WasTaken, WasWrong, WasTrap, WasWfi, Waited1;
  logic [2:0] Commits;
  logic [6:0] OpM;
  assign Good = Commit & ~Undefined & ~TrapM & SpecPC[31:1] == IA;
  assign OpM  = SInstrM[6:0];
  always_ff @(posedge clk)
    if (reset) {Commits, WasStoreA, WasTaken, WasWrong, WasTrap, WasWfi} <= '0;
    else begin
      if (Commit) begin
        Commits   <= Commits + {2'b0, ~&Commits};
        WasWfi    <= WfiM & ~TrapM & ~Undefined;
        WasTrap   <= TrapM & ~Undefined;
        WasStoreA <= StoreM & AtAM & ~Undefined;
        WasTaken  <= TakenM & ~Undefined;
      end
      if (ValidE & BPWrongE & ~dut.StallE & OKD) WasWrong <= 1'b1;
    end
  // the instruction in M has met a wait state of its own transfer
  always_ff @(posedge clk) Waited1 <= ~reset & dut.StallW & (Waited1 | LState == DATA & ~HREADY);
  for (genvar f = 0; f < 8; f++) begin : cov
    always_comb if (SInstrM[14:12] == f) begin
      cov_opimm: cover (Good & OpM == 7'b0010011 & RdWriteM);
      cov_op:    cover (Good & OpM == 7'b0110011 & RdWriteM & ~MulDivM);
      cov_muldiv: cover (Good & MulDivM & RdWriteM & Rs2M != 0);
      if (f == 5) cov_srai: cover (Good & OpM == 7'b0010011 & SInstrM[30] & RdWriteM);
      if (f == 0 | f == 5) cov_subsra: cover (Good & OpM == 7'b0110011 & SInstrM[30] & RdWriteM & ~MulDivM);
      if (f != 2 & f != 3) cov_brt: cover (Good & OpM == OP_BRANCH & TakenM);
      if (f != 2 & f != 3) cov_brn: cover (Good & OpM == OP_BRANCH & ~TakenM);
      if (f < 3) cov_storetim: cover (Good & StoreM & TIMM);
      if (f < 3) cov_storebus: cover (Good & StoreM & ~TIMM);
      if (f < 3 | f == 4 | f == 5) cov_loadtim: cover (Good & LoadM & RdWriteM & AtAM);
      if (f < 3 | f == 4 | f == 5) cov_loadbus: cover (Good & LoadM & RdWriteM & ~TIMM);
    end
  end
  for (genvar c = 0; c < 12; c++) begin : covtrap
    if (c == 1 | c == 2 | c == 3 | c == 4 | c == 5 | c == 6 | c == 7 | c == 8 | c == 11)
      always_comb cov_trap: cover (Commit & ~Undefined & TrapM & ~NextCSRM.Cause[31] & NextCSRM.Cause[4:0] == c);
  end
  for (genvar c = 3; c < 12; c += 4) begin : covint
    always_comb cov_int: cover (Commit & ~Undefined & NextCSRM.Cause == {27'h4000000, 5'(c)} & dut.priv.priv.InterruptM);
  end
  always_comb begin
    cov_lui:     cover (Good & OpM == 7'b0110111 & RdWriteM);
    cov_auipc:   cover (Good & OpM == 7'b0010111 & RdWriteM);
    cov_jal:     cover (Good & OpM == OP_JAL & RdWriteM);
    cov_jalr:    cover (Good & OpM == 7'b1100111 & RdWriteM);
    cov_fence:   cover (Good & OpM == 7'b0001111);
    cov_comp:    cover (Good & CompM & RdWriteM & Commits == 3'd2);
    cov_half:    cover (Good & ~CompM & SpecPC[1] & RdWriteM);                                   // crosses a word boundary
    cov_stld:    cover (Commit & ~Undefined & LoadM & AtAM & WasStoreA & SpecMem == 32'hdeadbeef);
    cov_target:  cover (Good & WasTaken);
    cov_wrong:   cover (Good & WasWrong & Commits == 3'd2);
    cov_spill:   cover (~reset & ~Undefined & SpillF);                                           // fetch at the end of the IROM
    cov_mret:    cover (Commit & ~Undefined & RetM & NextCSRM.Priv == P.U_MODE);
    cov_user:    cover (Good & SpecCSR.Priv == P.U_MODE & RdWriteM);
    cov_userctr: cover (Good & SpecCSR.Priv == P.U_MODE & CsrM & RdWriteM & SInstrM[31:20] == 12'hC02);
    cov_csrw:    cover (Good & CsrWriteM & RdWriteM & CsrValM != 0 & CsrNewM != 0);
    cov_handler: cover (Good & WasTrap);                                                       // first instruction of a trap handler
    cov_fault2:  cover (Commit & ~Undefined & FaultM & FaultAdrM != SpecPC);             // second half of the instruction faults
    cov_wfi:     cover (Good & WfiM & Waited > 6'd10);
    cov_wfiint:  cover (Commit & ~Undefined & dut.priv.priv.InterruptM & WasWfi);
    cov_vector:  cover (Commit & ~Undefined & dut.priv.priv.InterruptM & SpecCSR.Tvec[0] & NextPCM == {SpecCSR.Tvec[31:6], 6'd28});
    cov_intuser: cover (Commit & ~Undefined & dut.priv.priv.InterruptM & SpecCSR.Priv == P.U_MODE & ~SpecCSR.MIE);
    cov_late:    cover (Good & IntEnabledM & LoadM & ~TIMM);                                   // interrupt waits for a bus access
    cov_undef:   cover (~reset & Commits != 0 & Undefined);
    cov_div17:   cover (Good & MulDivM & MulDivOpM[2] & Waited == 6'd20);                       // the longest division
    cov_five:    cover (~reset & Commits == 3'd5 & ~Undefined);
    cov_ldwait:  cover (Good & LoadM & ~TIMM & Waited1);
    cov_stwait:  cover (Good & StoreM & ~TIMM & Waited1);
  end
`ifdef EXTSTALL
  logic Stalled1;                              // the instruction in M has met ExternalStall
  always_ff @(posedge clk) Stalled1 <= ~reset & dut.StallW & (Stalled1 | ValidM & ExternalStall);
  always_comb begin
    cov_alustal: cover (Good & RdWriteM & ~LoadM & Stalled1);
    cov_ldstall: cover (Good & LoadM & ~TIMM & Waited1 & Stalled1);
    cov_ststall: cover (Good & StoreM & ~TIMM & Stalled1);
  end
`endif

`ifdef GUIDE
  ///////////////////////////////////////////
  // Not part of the proof.  A guide narrows a search from reset to one kind of run, and every such run is one of the real core.
  ///////////////////////////////////////////
  localparam int          GUIDE = `GUIDE;
  localparam logic [31:0] ANY = 32'd0, ADDI = 32'h00108093;        // addi x1, x1, 1
  logic [1:0]       Age = 2'd0;
  logic [7:0][31:0] Program;                                       // instructions in the order they retire
  always_comb
    case (GUIDE)
      1:       Program = {8{ANY}};
      // to user mode at 0x80001000, with handler and counters set: lui x1, 0x80001; csrw mepc, x1; csrw mtvec, x1; csrwi mcounteren, 7; mret
      2:       Program = {{3{ANY}}, 32'h30200073, 32'h3063d073, 32'h30509073, 32'h34109073, 32'h800010b7};
      3:       Program = {{2{ANY}}, 32'h30200073, 32'h30200073, 32'h3063d073, 32'h30509073, 32'h34109073, 32'h800010b7};  // then mret
      4:       Program = {{2{ANY}}, 32'hc03020f3, 32'h30200073, 32'h3063d073, 32'h30509073, 32'h34109073, 32'h800010b7};  // then csrr x1, hpmcounter3
      // to the last halfword of the IROM: lui x1, 0x80800; jr -2(x1)
      5:       Program = {{6{ANY}}, 32'hffe08067, 32'h808000b7};
      // all interrupts, vectored: li x1, -1; csrw mie, x1; csrwi mtvec, 1; csrwi mstatus, 8
      6:       Program = {{4{ADDI}}, 32'h30045073, 32'h3050d073, 32'h30409073, 32'hfff00093};
      // interrupt during a bus access: lui x1, 0x2000; csrwi mie, 8; csrwi mstatus, 8; lw x2, 0(x1)
      7:       Program = {{4{ADDI}}, 32'h0000a103, 32'h30045073, 32'h30445073, 32'h020000b7};
      8:       Program = {{5{ADDI}}, 32'h10500073, 32'h30045073, 32'h30445073};                          // csrwi mie, 8; csrwi mstatus, 8; wfi
      9:       Program = {{7{ADDI}}, 32'h10500073};                                                      // wfi
      10:      Program = {{6{ADDI}}, 32'h30045073, 32'h30445073};                                        // csrwi mie, 8; csrwi mstatus, 8
      12:      Program = {{5{ANY}}, 32'hb0201073, 32'hb0209073, 32'hfff00093};                          // li x1, -1; csrw minstret, x1; csrw minstret, x0
      // wfi in user mode with TW = 1: lui x1, 0x80001; csrw mepc, x1; lui x1, 0x200; csrw mstatus, x1; mret; wfi
      default: Program = {{2{ADDI}}, 32'h10500073, 32'h30200073, 32'h30009073, 32'h002000b7, 32'h34109073, 32'h800010b7};
    endcase
  always_ff @(posedge clk) if (Age != 2'd3) Age <= Age + 2'd1;
  always_comb guide_reset: assume (reset == (Age != 2'd3) & HREADY);
  if (GUIDE == 1) begin : system always_comb if (ValidM & Commits < 3'd2) guide_system: assume (RawM[6:0] == 7'b1110011 | RawM[6:0] == 7'b0110011); end
  if (GUIDE inside {[2:5], 9}) begin : noint always_comb guide_noint: assume (~MTimerInt & ~MExtInt & ~MSwInt); end
  // an instruction that a withdrawn interrupt loses appears as a NOP
  always_comb if (ValidM & ~FaultM & Program[Commits] != ANY) guide_program: assume (RawM == Program[Commits] | (GUIDE == 10 & Commits > 3'd1 & RawM == NOP));
`endif
endmodule
