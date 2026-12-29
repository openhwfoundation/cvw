// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// spec_on.sv: two copies of a specification whose inputs differ only where ../sail or ../mmu say that it does not matter.  small.sh builds each module

// One walk of the page tables for two addresses in one page: the same faults, page and accesses to memory, and each address keeps its bits 11:0
module page_on (
  input logic [63:0]      SATP_REGW, VAdr,
  input logic [11:0]      Other,
  input logic             STATUS_MXR, STATUS_SUM, ENVCFG_PBMTE, ENVCFG_ADUE, Fetch, Read, Write, WriteFault,
  input logic [1:0]       Priv,
  input logic [3:0]       CMOp,
  input logic [4:0][63:0] PTE,
  input logic [4:0]       ReadFault
);
  logic [1:0]             PageFault, AccessFault, Leaf, Update;
  logic [1:0][55:0]       PAdr;
  logic [1:0][1:0]        PBMemoryType;
  logic [1:0][4:0]        Reads;
  logic [1:0][4:0][55:0]  Address;
  logic [1:0][2:0]        Level;
  logic [1:0][63:0]       LeafPTE, NewPTE;
  for (genvar i = 0; i < 2; i++) begin : walk
    walk_spec #(P) walk(.VAdr(i == 0 ? VAdr : {VAdr[63:12], Other}), .PageFault(PageFault[i]), .AccessFault(AccessFault[i]), .Leaf(Leaf[i]), .Update(Update[i]), .PAdr(PAdr[i]),
      .PBMemoryType(PBMemoryType[i]), .Reads(Reads[i]), .Address(Address[i]), .Level(Level[i]), .LeafPTE(LeafPTE[i]), .NewPTE(NewPTE[i]), .*);
  end
  always_comb begin
    asm_mode:   assume (SATP_REGW[63:60] inside {4'd8, 4'd9, 4'd10});
    thm_fault:  assert ({PageFault[0], AccessFault[0], Leaf[0], Update[0]} == {PageFault[1], AccessFault[1], Leaf[1], Update[1]});
    thm_memory: assert ({Reads[0], Level[0], LeafPTE[0], NewPTE[0]} == {Reads[1], Level[1], LeafPTE[1], NewPTE[1]} & (Address[0] == Address[1]));
    if (~PageFault[0] & ~AccessFault[0]) thm_page: assert (PAdr[0] == {PAdr[1][55:12], VAdr[11:0]} & PAdr[1][11:0] == Other & PBMemoryType[0] == PBMemoryType[1]);
    cov_napot:  cover (~PageFault[0] & ~AccessFault[0] & LeafPTE[0][63] & Other != VAdr[11:0]);
  end
endmodule

// The second translation of a fetch counts only for an instruction that crosses a 64-byte line, and that of a data access only for one that does.  The address in a
// translation that faults never counts
module second_on (
  input logic [31:0] Raw,
  input logic [63:0] PC, Rs1Val, Rs2Val, LoadLo, LoadHi, UnitVal, FpStoreVal, FpIntVal,
  input logic [3:0]  SatpMode,
  input logic [1:0]  Priv, DataPriv,
  input trans_t      FetchA1, FetchB1, DataA1, DataB1, FetchA2, FetchB2, DataA2, DataB2,
  input logic        Resv, FpOn,
  input logic [55:3] ResvAdr,
  input logic [2:0]  Frm,
  input logic [15:0][7:0]  PmpCfg,
  input logic [15:0][53:0] PmpAddr
);
  logic [1:0]        FetchFault, FetchPage, Illegal, DataFault, DataPage, Load, Store, Cmo, ScFail, FirstOK, SecondOK;
  logic [1:0][63:0]  FetchFaultAdr, DataFaultAdr, MemAdr;
  logic [1:0][55:0]  FetchPA1, FetchPA2, MemPA1, MemPA2;
  logic [1:0][1:0]   MemSize;
  logic              FetchCrosses, DataCrosses, Same1, SameF2, SameD2;
  for (genvar i = 0; i < 2; i++) begin : spec
    rv64gc_spec #(P) spec(.Raw, .PC, .Rs1Val, .SatpMode, .Priv, .DataPriv, .FetchT1(i == 0 ? FetchA1 : FetchB1), .FetchT2(i == 0 ? FetchA2 : FetchB2), .DataT1(i == 0 ? DataA1 : DataB1),
      .DataT2(i == 0 ? DataA2 : DataB2), .Rs2Val, .LoadLo, .LoadHi, .UnitVal, .Resv, .ResvAdr, .PmpCfg, .PmpAddr, .FpOn, .Frm, .FpStoreVal, .FpIntVal, .FetchFault(FetchFault[i]),
      .FetchPage(FetchPage[i]), .FetchFaultAdr(FetchFaultAdr[i]), .FetchPA1(FetchPA1[i]), .FetchPA2(FetchPA2[i]), .Illegal(Illegal[i]), .DataFault(DataFault[i]), .DataPage(DataPage[i]),
      .DataFaultAdr(DataFaultAdr[i]), .Load(Load[i]), .Store(Store[i]), .Cmo(Cmo[i]), .ScFail(ScFail[i]), .FirstOK(FirstOK[i]), .SecondOK(SecondOK[i]), .MemAdr(MemAdr[i]), .MemSize(MemSize[i]),
      .MemPA1(MemPA1[i]), .MemPA2(MemPA2[i]));
  end
  assign Same1        = FetchA1[57:56] == FetchB1[57:56] & (|FetchA1[57:56] | FetchA1 == FetchB1) & DataA1[57:56] == DataB1[57:56] & (|DataA1[57:56] | DataA1 == DataB1);
  assign SameF2       = FetchA2[57:56] == FetchB2[57:56] & (|FetchA2[57:56] | FetchA2 == FetchB2);
  assign SameD2       = DataA2[57:56] == DataB2[57:56] & (|DataA2[57:56] | DataA2 == DataB2);
  assign FetchCrosses = PC[5:0] == 6'd62 & Raw[1:0] == 2'b11;
  assign DataCrosses  = {1'b0, MemAdr[0][5:0]} + (7'd1 << MemSize[0]) > 7'd64;
  always_comb begin
    asm_even:  assume (~PC[0]);
    asm_first: assume (Same1);
    if (SameF2 | ~FetchCrosses) begin
      thm_fetch: assert (FetchFault[0] == FetchFault[1]);
      if (FetchFault[0]) thm_fetchfault: assert (FetchPage[0] == FetchPage[1] & FetchFaultAdr[0] == FetchFaultAdr[1]);
      else begin
        thm_first:  assert (FetchPA1[0] == FetchPA1[1] & Illegal[0] == Illegal[1]);
        if (FetchCrosses | PC[5:0] != 6'd62) thm_half: assert (FetchPA2[0] == FetchPA2[1]);
        if (~Illegal[0]) begin
          thm_kind: assert ({Load[0], Store[0], Cmo[0]} == {Load[1], Store[1], Cmo[1]});
          if ((Load[0] | Store[0] | Cmo[0]) & (SameD2 | ~DataCrosses)) begin
            thm_data: assert (DataFault[0] == DataFault[1]);
            if (DataFault[0]) thm_datafault: assert (DataPage[0] == DataPage[1] & DataFaultAdr[0] == DataFaultAdr[1]);
            else              thm_address:   assert (MemPA1[0] == MemPA1[1] & ScFail[0] == ScFail[1] & (~DataCrosses | MemPA2[0] == MemPA2[1]));
          end
        end
      end
    end
    cov_fetch: cover (FetchCrosses & FetchFault[0] & ~FetchFault[1]);
    cov_data:  cover (~FetchCrosses & ~FetchFault[0] & Load[0] & DataCrosses & DataFault[0] & ~DataFault[1]);
    cov_same:  cover (FetchCrosses & SameF2 & ~FetchFault[0] & Load[0] & DataCrosses & SameD2 & DataFault[0] & DataA2 != DataB2);
  end
endmodule

// Bits 63:56 of mhpmevent: the specification holds them, and Sail does not.  They change nothing but themselves and what a read of that register gives
module event_on (
  input csrs_t             S,
  input logic [31:3][7:0]  High,
  input logic [63:0]       PC, Raw, Rs1Val, FetchFaultAdr, DataFaultAdr, ExecNextPC,
  input logic [31:0]       Instr,
  input logic              FetchFault, FetchPage, Illegal, Sys, Csr, Cmo, Fp, Store, DataFault, DataPage, MExt, SExt, MTimer, MSw, TakeInt, Timeout, FpWritesF, Lr, Sc, Resv, LoseResv,
  input logic [31:0][63:0] Counters,
  input logic [4:0]        FpFlags,
  input logic [55:3]       ResvAdr, MemPA
);
  csrs_t [1:0]             Before, N, Low;
  logic [1:0][63:0]        NextPC, CsrVal, CsrNew;
  logic [1:0][55:3]        ResvAdrN;
  logic [1:0][10:0]        Flags;
  logic                    ReadsEvent;
  always_comb begin
    Before = {S, S};
    Low    = N;
    for (int i = 3; i < 32; i++) begin
      Before[1].Event[i][63:56] = High[i];
      Low[0].Event[i][63:56]    = 8'b0;
      Low[1].Event[i][63:56]    = 8'b0;
    end
  end
  for (genvar i = 0; i < 2; i++) begin : priv
    rv64gc_priv #(P) priv(.S(Before[i]), .N(N[i]), .NextPC(NextPC[i]), .Trap(Flags[i][0]), .Ret(Flags[i][1]), .IntEnabled(Flags[i][2]), .IntPending(Flags[i][3]), .Wfi(Flags[i][4]), .WfiLimit(Flags[i][5]),
      .ResvN(Flags[i][6]), .Discard(Flags[i][7]), .CsrWrite(Flags[i][8]), .PbmtOn(Flags[i][9]), .Early(Flags[i][10]), .ResvAdrN(ResvAdrN[i]), .CsrVal(CsrVal[i]), .CsrNew(CsrNew[i]), .*);
  end
  assign ReadsEvent = Instr[31:20] inside {[12'h323:12'h33F]};         // CsrVal has the register also if the instruction is not one for CSRs
  always_comb begin
    thm_state: assert (Low[0] == Low[1]);
    thm_flags: assert (Flags[0] == Flags[1] & NextPC[0] == NextPC[1] & ResvAdrN[0] == ResvAdrN[1]);
    if (~ReadsEvent) thm_read: assert (CsrVal[0] == CsrVal[1] & CsrNew[0] == CsrNew[1]);
    else             thm_low:  assert (CsrVal[0][55:0] == CsrVal[1][55:0] & CsrNew[0][55:0] == CsrNew[1][55:0]);
    cov_read:  cover (Csr & ReadsEvent & ~Flags[0][0] & CsrVal[0] != CsrVal[1]);
    cov_other: cover (Csr & ~ReadsEvent & ~Flags[0][0] & Before[0] != Before[1]);
  end
endmodule
