///////////////////////////////////////////
// rv64gc_spec.sv
//
// Purpose: Combinational next-state function of one RV64 instruction, transcribed from the ISA manual
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////


// RV64I, M, Zicond, Zba, Zbb, Zbs, Zbc, Zbkb, Zbkc, Zbkx, Zknd, Zkne, Zknh, Zca, Zcb.  The other instructions are only classified.
// It has not been compared with the Sail model yet.  The results of the multiplier, the divider and the carry-less multiply,
// crossbar, AES and SHA units are inputs: Unit and UnitOp say which function of Rs1Val and Rs2Val is meant.

package rv64gc_pkg;
  typedef enum logic [2:0] {U_NONE, U_MUL, U_DIV, U_CLMUL, U_XPERM, U_AES, U_SHA} unit_t;
  typedef struct packed {
    logic [1:0]        Priv;
    logic              MIE, SIE, MPIE, SPIE, SPP, MPRV, SUM, MXR, TVM, TW, TSR;
    logic [1:0]        MPP, FS;
    logic [15:0]       Medeleg;
    logic [11:0]       Mideleg, IE, IPsw;           // IPsw: the bits of mip that software writes
    logic [31:0]       Mcounteren, Scounteren, Inhibit;
    logic [63:0]       Mtvec, Stvec, Mscratch, Sscratch, Mepc, Sepc, Mcause, Scause, Mtval, Stval, Menvcfg, Senvcfg, Stimecmp, Satp;
    logic [15:0][7:0]  PmpCfg;
    logic [15:0][53:0] PmpAddr;                     // as written
    logic [2:0]        Frm;
    logic [4:0]        Fflags;
    logic [63:0]       Instret;
    logic [31:3][63:0] Event;                       // mhpmevent
  } csrs_t;
  // the translation of one address: what Sail's translateAddr returns
  typedef struct packed {
    logic              PageFault;                   // the page tables do not allow the access
    logic              WalkFault;                   // access fault: of the walk itself, or the address does not exist
    logic [55:0]       Adr;                         // physical address otherwise
  } trans_t;
  // without translation the address must fit in 56 bits
  function automatic trans_t Bare(input logic [63:0] Adr);
    Bare = {1'b0, Adr[63:56] != 8'b0, Adr[55:0]};
  endfunction
  // pmpaddr as it is read and used, for the grain of 64 bytes: the low 3 bits are 1 for NAPOT, the low 4 bits are 0 otherwise
  function automatic logic [53:0] PmpAdr(input logic [53:0] Raw, input logic [7:0] Cfg);
    PmpAdr = Cfg[4] ? {Raw[53:3], 3'b111} : {Raw[53:4], 4'b0};
  endfunction
endpackage

module rv64gc_spec import cvw::*; import rv64gc_pkg::*; import rv64gc_fp_pkg::*; #(parameter cvw_t P, parameter DATA = 1) (  // DATA = 0: AccessFault is not needed
  input  logic [31:0] Raw,             // instruction as fetched; a compressed one is in the low half
  input  logic [63:0] PC,
  input  logic [63:0] Rs1Val, Rs2Val,  // register operands
  input  logic [63:0] LoadLo, LoadHi,  // memory doubleword that holds the first byte of the access, and the next one
  input  logic [63:0] UnitVal,         // result of the unit
  input  logic        Resv,            // there is a reservation, for the doubleword at ResvAdr
  input  logic [55:3] ResvAdr,
  input  logic [1:0]  Priv, DataPriv,  // privilege of the fetch, and of loads and stores
  input  logic [3:0]  SatpMode,
  input  trans_t      FetchT1, FetchT2, DataT1, DataT2,     // translations: of PC and of PC + 2 if that is in another 64-byte line, of MemAdr, and of
                                       // MemLine2 if the access crosses a line.  They count only while translation is on for the access
  input  logic [15:0][7:0]  PmpCfg,
  input  logic [15:0][53:0] PmpAddr,   // as read
  // FP: floating point.  F, the arithmetic, is not defined here: see rv64gc_fpspec.sv
  input  logic        FpOn,            // mstatus.FS is not Off
  input  logic [2:0]  Frm,
  input  logic [63:0] FpStoreVal,      // f[rs2]
  input  logic [63:0] FpIntVal,        // integer result of F
  output fpdec_t      FpD,             // what the instruction reads and writes; 0 if it is not a legal FP instruction
  output logic [63:0] FpLoadVal,       // what FLH, FLW or FLD writes to f[rd]
  output logic [31:0] Instr,           // after decompression
  output logic        Compressed,
  output logic        FetchFault,      // no other output below holds anything but its default then
  output logic        FetchPage,       // the fault is a page fault
  output logic [63:0] FetchFaultAdr,
  output logic [55:0] FetchPA1, FetchPA2,                   // physical addresses of the two halves of the instruction
  output logic        Illegal,         // not an instruction in any mode; likewise
  output logic        Fence, FenceI, Sys, Csr, Cmo, Fp,  // instructions that are only classified, but for FENCE and FENCE.I
  output logic [63:0] NextPC,
  output logic        Taken,           // NextPC is a jump or branch target
  output logic        RdWrite,         // writes a register other than x0
  output logic [4:0]  Rd,
  output logic [63:0] RdVal,
  output logic        UsesRs1, UsesRs2,
  output unit_t       Unit,
  output logic [3:0]  UnitOp,
  output logic        UnitW,           // the W form of MUL, DIV or REM
  output logic        Load, Store,     // LR is a load; SC and the other atomics are stores, and Rmw ones read too
  output logic        Lr, Sc, Rmw, ScFail,
  output logic        Zero, Inval,     // CBO.ZERO and CBO.INVAL; the other cache-block operations change nothing that a program sees
  output logic        DataFault, FirstOK, SecondOK,         // no fault in the first, second 64-byte line of the access
  output logic        DataPage,        // the fault is a page fault
  output logic [63:0] DataFaultAdr,
  output logic        Cached,          // the address is in main memory or the boot ROM, not in a device
  output logic [63:0] MemAdr,
  output logic [55:0] MemPA1, MemPA2,  // physical address of the first byte, and of the second doubleword
  output logic [1:0]  MemSize,
  output logic [15:0] StoreMask,       // bytes of the two doublewords
  output logic [127:0] StoreData
);

  logic [6:0]  Op, F7;
  logic [2:0]  F3;
  logic [4:0]  Rs2;
  logic [63:0] ImmI, ImmS, ImmB, ImmU, ImmJ, Link, A, B, AW, ZA, LoadShift, W, RmwVal;
  logic [5:0]  Shamt;
  logic        Legal, WritesRd, BranchTaken, IllegalComp, IsImm, WForm, FpLegal;
  fpdec_t      FpDec;

  ///////////////////////////////////////////
  // Platform memory map
  ///////////////////////////////////////////
  function automatic logic InRange(input logic [55:0] Adr, input logic [63:0] Base, Range);
    InRange = (({8'b0, Adr} ^ Base) & ~Range) == 64'b0;
  endfunction
  function automatic logic InRAM(input logic [55:0] Adr);
    InRAM = InRange(Adr, P.UNCORE_RAM_BASE, P.UNCORE_RAM_RANGE);
  endfunction
  function automatic logic InMem(input logic [55:0] Adr);              // readable and executable
    InMem = InRAM(Adr) | InRange(Adr, P.BOOTROM_BASE, P.BOOTROM_RANGE);
  endfunction

  ///////////////////////////////////////////
  // Fetch
  ///////////////////////////////////////////
  assign Compressed    = Raw[1:0] != 2'b11;
  logic [63:0] PC2;
  logic        Fetch1OK, Fetch2OK, PmpX1, PmpX2;
  trans_t      FT1, FT2;
  assign PC2 = PC + 64'd2;
  // the halves of an instruction in one line have one translation
  assign FT1      = SatpMode == 4'd0 | Priv == P.M_MODE ? Bare(PC)  : FetchT1;
  assign FT2      = SatpMode == 4'd0 | Priv == P.M_MODE ? Bare(PC2) : FetchT2;
  assign FetchPA1 = FT1.Adr;
  assign FetchPA2 = (&PC[5:1]) ? FT2.Adr : FT1.Adr + 56'd2;
  pmp_perm #(P) pmpx1(.Adr(FetchPA1[55:6]), .Priv, .Cfg(PmpCfg), .Addr(PmpAddr), .X(PmpX1), .W(), .R());
  pmp_perm #(P) pmpx2(.Adr(FetchPA2[55:6]), .Priv, .Cfg(PmpCfg), .Addr(PmpAddr), .X(PmpX2), .W(), .R());
  assign Fetch1OK      = ~FT1.PageFault & ~FT1.WalkFault & InMem(FetchPA1) & PmpX1;
  assign Fetch2OK      = ~(&PC[5:1]) | ~FT2.PageFault & ~FT2.WalkFault & InMem(FetchPA2) & PmpX2;
  assign FetchFault    = ~Fetch1OK | (~Compressed & ~Fetch2OK);
  assign FetchPage     = Fetch1OK ? FT2.PageFault : FT1.PageFault;
  assign FetchFaultAdr = Fetch1OK ? PC2 : PC;
  decompress #(P) decompress(.InstrRawD(Raw), .InstrD(Instr), .IllegalCompInstrD(IllegalComp));

  assign Link = PC + (Compressed ? 64'd2 : 64'd4);
  assign {F7, Rs2, F3, Op} = {Instr[31:25], Instr[24:20], Instr[14:12], Instr[6:0]};
  assign Rd   = Instr[11:7];
  assign ImmI = {{52{Instr[31]}}, Instr[31:20]};
  assign ImmS = {{52{Instr[31]}}, Instr[31:25], Instr[11:7]};
  assign ImmB = {{51{Instr[31]}}, Instr[31], Instr[7], Instr[30:25], Instr[11:8], 1'b0};
  assign ImmU = {{32{Instr[31]}}, Instr[31:12], 12'b0};
  assign ImmJ = {{43{Instr[31]}}, Instr[31], Instr[19:12], Instr[20], Instr[30:21], 1'b0};

  ///////////////////////////////////////////
  // Operands of the integer operations
  ///////////////////////////////////////////
  assign IsImm = ~Op[5];                                                // OP-IMM and OP-IMM-32
  assign A     = Rs1Val;
  assign B     = IsImm ? ImmI : Rs2Val;
  assign AW    = {32'b0, A[31:0]};
  assign ZA    = Op[3] ? AW : A;                                        // the .uw forms take the low word of rs1
  assign Shamt = Op[3] & ~(IsImm & F7[2]) ? {1'b0, B[4:0]} : B[5:0];    // SLLI.UW has a 6-bit shift amount

  function automatic logic [63:0] Sext32(input logic [31:0] x);
    Sext32 = {{32{x[31]}}, x};
  endfunction
  function automatic logic [6:0] Clz(input logic [63:0] x);
    Clz = 7'd64;
    for (int i = 0; i < 64; i++) if (x[i]) Clz = 7'(63 - i);
  endfunction
  function automatic logic [6:0] Ctz(input logic [63:0] x);
    Ctz = 7'd64;
    for (int i = 63; i >= 0; i--) if (x[i]) Ctz = 7'(i);
  endfunction
  function automatic logic [6:0] Cpop(input logic [63:0] x);
    Cpop = '0;
    for (int i = 0; i < 64; i++) Cpop = Cpop + {6'b0, x[i]};
  endfunction
  logic [63:0] OrcB, Rev8, Brev8, SllR, SrlR, SraR, RorR, RolR;
  for (genvar i = 0; i < 8; i++) begin : bytes
    assign OrcB[8*i+:8] = {8{|A[8*i+:8]}};
    assign Rev8[8*i+:8] = A[8*(7-i)+:8];
    for (genvar j = 0; j < 8; j++) assign Brev8[8*i+j] = A[8*i+7-j];
  end
  assign SllR = A << Shamt;
  assign SrlR = (Op[3] ? AW : A) >> Shamt;
  assign SraR = $signed(Op[3] ? Sext32(A[31:0]) : A) >>> Shamt;
  assign RorR = Op[3] ? {32'b0, (A[31:0] >> Shamt[4:0]) | (A[31:0] << (6'd32 - {1'b0, Shamt[4:0]}))} : (A >> Shamt) | (A << (7'd64 - {1'b0, Shamt}));
  assign RolR = Op[3] ? {32'b0, (A[31:0] << Shamt[4:0]) | (A[31:0] >> (6'd32 - {1'b0, Shamt[4:0]}))} : (A << Shamt) | (A >> (7'd64 - {1'b0, Shamt}));

  always_comb
    case (F3)
      3'b000:  BranchTaken = Rs1Val == Rs2Val;
      3'b001:  BranchTaken = Rs1Val != Rs2Val;
      3'b100:  BranchTaken = $signed(Rs1Val) < $signed(Rs2Val);
      3'b101:  BranchTaken = $signed(Rs1Val) >= $signed(Rs2Val);
      3'b110:  BranchTaken = Rs1Val < Rs2Val;
      3'b111:  BranchTaken = Rs1Val >= Rs2Val;
      default: BranchTaken = 1'b0;
    endcase

  ///////////////////////////////////////////
  // Memory
  ///////////////////////////////////////////
  logic [63:0] MemLine2;                                                // where the access continues in the next line
  logic        Crosses, PmpR1, PmpW1, PmpR2, PmpW2;
  logic [3:0]  MemBytes;
  logic [15:0] Bytes;
  logic        Aligned, Device;
  assign MemAdr    = Rs1Val + (Lr | Sc | Rmw | Cmo ? 64'b0 : Store ? ImmS : ImmI);
  assign MemSize   = F3[1:0];
  assign MemBytes  = 4'd1 << MemSize;
  assign MemLine2  = {MemAdr[63:6] + 58'd1, 6'b0};
  assign Crosses   = (&MemAdr[5:3]) & Bytes[15:8] != 0 & ~Cmo;
  assign Aligned   = (MemAdr[2:0] & (MemBytes[2:0] - 3'd1)) == 3'b0;
  // physical addresses.  A second line is translated for itself
  logic        DataBare;
  trans_t      DT1, DT2;
  assign DataBare  = SatpMode == 4'd0 | DataPriv == P.M_MODE;
  assign DT1       = DataBare ? Bare(MemAdr)   : DataT1;
  assign DT2       = DataBare ? Bare(MemLine2) : DataT2;
  assign MemPA1    = DT1.Adr;
  assign MemPA2    = Crosses ? DT2.Adr : {DT1.Adr[55:3] + 53'd1, 3'b0};
  assign Cached    = InMem(MemPA1);
  assign LoadShift = 64'({LoadHi, LoadLo} >> {MemAdr[2:0], 3'b000});
  assign Bytes     = ((16'd1 << MemBytes) - 16'd1) << MemAdr[2:0];
  assign StoreMask = ScFail ? 16'b0 : Bytes;
  assign StoreData = {64'b0, Rmw ? RmwVal : Fp ? FpStoreVal : Rs2Val} << {MemAdr[2:0], 3'b000};
  // SC succeeds when the last LR read this doubleword and no SC came since.  It faults like any other store, also when it would fail.
  assign ScFail    = Sc & ~(Resv & ResvAdr == MemPA1[55:3]);

  logic signed [63:0] OldS, NewS;                                       // operands of an AMO, sign-extended from its size
  logic        [63:0] OldU, NewU;
  assign OldS = MemSize[0] ? LoadShift : Sext32(LoadShift[31:0]);
  assign NewS = MemSize[0] ? Rs2Val    : Sext32(Rs2Val[31:0]);
  assign OldU = MemSize[0] ? LoadShift : {32'b0, LoadShift[31:0]};
  assign NewU = MemSize[0] ? Rs2Val    : {32'b0, Rs2Val[31:0]};
  always_comb
    case (F7[6:2])
      5'b00000: RmwVal = OldU + NewU;                                   // only the low half is stored for the W form
      5'b00001: RmwVal = NewU;
      5'b00100: RmwVal = OldU ^ NewU;
      5'b01000: RmwVal = OldU | NewU;
      5'b01100: RmwVal = OldU & NewU;
      5'b10000: RmwVal = NewS < OldS ? NewU : OldU;
      5'b10100: RmwVal = NewS > OldS ? NewU : OldU;
      5'b11000: RmwVal = NewU < OldU ? NewU : OldU;
      default:  RmwVal = NewU > OldU ? NewU : OldU;                     // AMOMAXU
    endcase
  // devices, with the access sizes that each takes
  assign Device = InRange(MemPA1, P.CLINT_BASE, P.CLINT_RANGE) |
                  (InRange(MemPA1, P.UART_BASE, P.UART_RANGE) & MemSize == 2'b00) |
                  ((InRange(MemPA1, P.GPIO_BASE, P.GPIO_RANGE) | InRange(MemPA1, P.PLIC_BASE, P.PLIC_RANGE) |
                    InRange(MemPA1, P.SPI_BASE, P.SPI_RANGE) | InRange(MemPA1, P.PWM_BASE, P.PWM_RANGE)) & MemSize == 2'b10);
  if (DATA) begin : pmpdata
    pmp_perm #(P) pmp1(.Adr(MemPA1[55:6]), .Priv(DataPriv), .Cfg(PmpCfg), .Addr(PmpAddr), .X(), .W(PmpW1), .R(PmpR1));
    pmp_perm #(P) pmp2(.Adr(MemPA2[55:6]), .Priv(DataPriv), .Cfg(PmpCfg), .Addr(PmpAddr), .X(), .W(PmpW2), .R(PmpR2));
  end else begin : pmpdata
    assign {PmpW1, PmpR1, PmpW2, PmpR2} = '1;
  end
  // Memory is uniform within a line.  A fault in the second line only may leave the first part of a store in memory.
  // Atomics work in RAM only, and must be aligned.  An AMO also needs R, but pmpcfg cannot hold W without R.
  // So do cache-block operations.  They work on the 64-byte line that holds the address.  CBO.ZERO needs W, and the others R.
  assign FirstOK      = ~DT1.PageFault & ~DT1.WalkFault &
                        (Cmo ? InRAM(MemPA1) & (Zero ? PmpW1 : PmpR1) : (Lr | Sc | Rmw ? InRAM(MemPA1) & Aligned : (Load ? InMem(MemPA1) : InRAM(MemPA1)) | (Device & Aligned)) & (Load ? PmpR1 : PmpW1));
  assign SecondOK     = ~Crosses | ~DT2.PageFault & ~DT2.WalkFault & (Load ? InMem(MemPA2) & PmpR2 : InRAM(MemPA2) & PmpW2);
  assign DataFault    = (Load | Store | Cmo) & ~(FirstOK & SecondOK);
  assign DataPage     = FirstOK ? DT2.PageFault : DT1.PageFault;
  assign DataFaultAdr = FirstOK ? MemLine2 : MemAdr;

  ///////////////////////////////////////////
  // Decode and execute
  ///////////////////////////////////////////
  always_comb begin
    {Legal, WritesRd, UsesRs1, UsesRs2, Load, Store, Lr, Sc, Rmw, Taken, Fence, FenceI, Sys, Csr, Cmo, Zero, Inval, Fp, UnitW, WForm} = '0;
    Unit   = U_NONE;
    UnitOp = '0;
    NextPC = Link;
    W      = '0;
    case (Op)
      7'b0110111: begin {Legal, WritesRd} = 2'b11; W = ImmU; end        // LUI
      7'b0010111: begin {Legal, WritesRd} = 2'b11; W = PC + ImmU; end   // AUIPC
      7'b1101111: begin                                                 // JAL
        {Legal, WritesRd, Taken} = 3'b111;
        W      = Link;
        NextPC = PC + ImmJ;
      end
      7'b1100111: begin                                                 // JALR
        Legal = F3 == 3'b000;
        {WritesRd, UsesRs1, Taken} = 3'b111;
        W      = Link;
        NextPC = (Rs1Val + ImmI) & ~64'd1;
      end
      7'b1100011: begin                                                 // BRANCH
        Legal = F3 != 3'b010 & F3 != 3'b011;
        {UsesRs1, UsesRs2} = 2'b11;
        Taken = BranchTaken;
        if (BranchTaken) NextPC = PC + ImmB;
      end
      7'b0000011: begin                                                 // LOAD
        Legal = F3 != 3'b111;
        {WritesRd, UsesRs1, Load} = 3'b111;
        case (F3)
          3'b000:  W = {{56{LoadShift[7]}},  LoadShift[7:0]};
          3'b001:  W = {{48{LoadShift[15]}}, LoadShift[15:0]};
          3'b010:  W = {{32{LoadShift[31]}}, LoadShift[31:0]};
          3'b100:  W = {56'b0, LoadShift[7:0]};
          3'b101:  W = {48'b0, LoadShift[15:0]};
          3'b110:  W = {32'b0, LoadShift[31:0]};
          default: W = LoadShift;
        endcase
      end
      7'b0100011: begin                                                 // STORE
        Legal = ~F3[2];
        {UsesRs1, UsesRs2, Store} = 3'b111;
      end
      7'b0010011: begin                                                 // OP-IMM
        {WritesRd, UsesRs1} = 2'b11;
        case (F3)
          3'b000: begin Legal = 1'b1; W = A + B; end                    // ADDI
          3'b010: begin Legal = 1'b1; W = {63'b0, $signed(A) < $signed(B)}; end
          3'b011: begin Legal = 1'b1; W = {63'b0, A < B}; end
          3'b100: begin Legal = 1'b1; W = A ^ B; end
          3'b110: begin Legal = 1'b1; W = A | B; end                    // ORI, and prefetches, which are ORI with rd = x0
          3'b111: begin Legal = 1'b1; W = A & B; end
          3'b001: casez ({F7, Rs2})
            12'b000000_??????: begin Legal = 1'b1; W = SllR; end                             // SLLI
            12'b001010_??????: begin Legal = 1'b1; W = A | (64'd1 << Shamt); end             // BSETI
            12'b010010_??????: begin Legal = 1'b1; W = A & ~(64'd1 << Shamt); end            // BCLRI
            12'b011010_??????: begin Legal = 1'b1; W = A ^ (64'd1 << Shamt); end             // BINVI
            12'b0110000_00000: begin Legal = 1'b1; W = {57'b0, Clz(A)}; end                  // CLZ
            12'b0110000_00001: begin Legal = 1'b1; W = {57'b0, Ctz(A)}; end                  // CTZ
            12'b0110000_00010: begin Legal = 1'b1; W = {57'b0, Cpop(A)}; end                 // CPOP
            12'b0110000_00100: begin Legal = 1'b1; W = {{56{A[7]}}, A[7:0]}; end             // SEXT.B
            12'b0110000_00101: begin Legal = 1'b1; W = {{48{A[15]}}, A[15:0]}; end           // SEXT.H
            12'b0011000_00000: begin Legal = 1'b1; Unit = U_AES; UnitOp = 4'b1000; end       // AES64IM
            12'b0011000_1????: begin Legal = Rs2[3:0] <= 4'd10; Unit = U_AES; UnitOp = 4'b0010; end // AES64KS1I
            12'b0001000_00000: begin Legal = 1'b1; Unit = U_SHA; UnitOp = 4'b0010; end       // SHA256SUM0
            12'b0001000_00001: begin Legal = 1'b1; Unit = U_SHA; UnitOp = 4'b0011; end       // SHA256SUM1
            12'b0001000_00010: begin Legal = 1'b1; Unit = U_SHA; UnitOp = 4'b0000; end       // SHA256SIG0
            12'b0001000_00011: begin Legal = 1'b1; Unit = U_SHA; UnitOp = 4'b0001; end       // SHA256SIG1
            12'b0001000_00100: begin Legal = 1'b1; Unit = U_SHA; UnitOp = 4'b1010; end       // SHA512SUM0
            12'b0001000_00101: begin Legal = 1'b1; Unit = U_SHA; UnitOp = 4'b1011; end       // SHA512SUM1
            12'b0001000_00110: begin Legal = 1'b1; Unit = U_SHA; UnitOp = 4'b1000; end       // SHA512SIG0
            12'b0001000_00111: begin Legal = 1'b1; Unit = U_SHA; UnitOp = 4'b1001; end       // SHA512SIG1
            default: ;
          endcase
          3'b101: casez ({F7, Rs2})
            12'b000000_??????: begin Legal = 1'b1; W = SrlR; end                             // SRLI
            12'b010000_??????: begin Legal = 1'b1; W = SraR; end                             // SRAI
            12'b010010_??????: begin Legal = 1'b1; W = {63'b0, A[Shamt]}; end                // BEXTI
            12'b011000_??????: begin Legal = 1'b1; W = RorR; end                             // RORI
            12'b0010100_00111: begin Legal = 1'b1; W = OrcB; end                             // ORC.B
            12'b0110101_11000: begin Legal = 1'b1; W = Rev8; end                             // REV8
            12'b0110100_00111: begin Legal = 1'b1; W = Brev8; end                            // BREV8
            default: ;
          endcase
        endcase
      end
      7'b0011011: begin                                                 // OP-IMM-32
        {WritesRd, UsesRs1, WForm} = 3'b111;
        case (F3)
          3'b000: begin Legal = 1'b1; W = A + B; end                    // ADDIW
          3'b001: casez ({F7, Rs2})
            12'b0000000_?????: begin Legal = 1'b1; W = SllR; end                             // SLLIW
            12'b000010_??????: begin Legal = 1'b1; W = AW << Shamt; WForm = 1'b0; end        // SLLI.UW
            12'b0110000_00000: begin Legal = 1'b1; W = {57'b0, Clz({A[31:0], 32'h80000000})}; end // CLZW
            12'b0110000_00001: begin Legal = 1'b1; W = {57'b0, Ctz({32'd1, A[31:0]})}; end   // CTZW
            12'b0110000_00010: begin Legal = 1'b1; W = {57'b0, Cpop(AW)}; end                // CPOPW
            default: ;
          endcase
          3'b101: case (F7)
            7'b0000000: begin Legal = 1'b1; W = SrlR; end                                    // SRLIW
            7'b0100000: begin Legal = 1'b1; W = SraR; end                                    // SRAIW
            7'b0110000: begin Legal = 1'b1; W = RorR; end                                    // RORIW
            default: ;
          endcase
          default: ;
        endcase
      end
      7'b0110011: begin                                                 // OP
        {WritesRd, UsesRs1, UsesRs2} = 3'b111;
        case ({F7, F3})
          10'b0000000_000: begin Legal = 1'b1; W = A + B; end
          10'b0100000_000: begin Legal = 1'b1; W = A - B; end
          10'b0000000_001: begin Legal = 1'b1; W = SllR; end
          10'b0000000_010: begin Legal = 1'b1; W = {63'b0, $signed(A) < $signed(B)}; end
          10'b0000000_011: begin Legal = 1'b1; W = {63'b0, A < B}; end
          10'b0000000_100: begin Legal = 1'b1; W = A ^ B; end
          10'b0000000_101: begin Legal = 1'b1; W = SrlR; end
          10'b0100000_101: begin Legal = 1'b1; W = SraR; end
          10'b0000000_110: begin Legal = 1'b1; W = A | B; end
          10'b0000000_111: begin Legal = 1'b1; W = A & B; end
          10'b0100000_100: begin Legal = 1'b1; W = A ^ ~B; end                               // XNOR
          10'b0100000_110: begin Legal = 1'b1; W = A | ~B; end                               // ORN
          10'b0100000_111: begin Legal = 1'b1; W = A & ~B; end                               // ANDN
          10'b0010000_010: begin Legal = 1'b1; W = (A << 1) + B; end                         // SH1ADD
          10'b0010000_100: begin Legal = 1'b1; W = (A << 2) + B; end                         // SH2ADD
          10'b0010000_110: begin Legal = 1'b1; W = (A << 3) + B; end                         // SH3ADD
          10'b0000101_100: begin Legal = 1'b1; W = $signed(A) < $signed(B) ? A : B; end      // MIN
          10'b0000101_101: begin Legal = 1'b1; W = A < B ? A : B; end                        // MINU
          10'b0000101_110: begin Legal = 1'b1; W = $signed(A) < $signed(B) ? B : A; end      // MAX
          10'b0000101_111: begin Legal = 1'b1; W = A < B ? B : A; end                        // MAXU
          10'b0110000_001: begin Legal = 1'b1; W = RolR; end                                 // ROL
          10'b0110000_101: begin Legal = 1'b1; W = RorR; end                                 // ROR
          10'b0100100_001: begin Legal = 1'b1; W = A & ~(64'd1 << Shamt); end                // BCLR
          10'b0100100_101: begin Legal = 1'b1; W = {63'b0, A[Shamt]}; end                    // BEXT
          10'b0110100_001: begin Legal = 1'b1; W = A ^ (64'd1 << Shamt); end                 // BINV
          10'b0010100_001: begin Legal = 1'b1; W = A | (64'd1 << Shamt); end                 // BSET
          10'b0000100_100: begin Legal = 1'b1; W = {B[31:0], A[31:0]}; end                   // PACK
          10'b0000100_111: begin Legal = 1'b1; W = {48'b0, B[7:0], A[7:0]}; end              // PACKH
          10'b0000111_101: begin Legal = 1'b1; W = B == 0 ? '0 : A; end                      // CZERO.EQZ
          10'b0000111_111: begin Legal = 1'b1; W = B != 0 ? '0 : A; end                      // CZERO.NEZ
          10'b0000101_001, 10'b0000101_010,
          10'b0000101_011: begin Legal = 1'b1; Unit = U_CLMUL; UnitOp = {2'b0, F3[1:0]}; end // CLMUL, CLMULR, CLMULH
          10'b0010100_100: begin Legal = 1'b1; Unit = U_XPERM; UnitOp = 4'd0; end            // XPERM8
          10'b0010100_010: begin Legal = 1'b1; Unit = U_XPERM; UnitOp = 4'd1; end            // XPERM4
          10'b0011001_000: begin Legal = 1'b1; Unit = U_AES; UnitOp = 4'b0101; end           // AES64ES
          10'b0011011_000: begin Legal = 1'b1; Unit = U_AES; UnitOp = 4'b0001; end           // AES64ESM
          10'b0011101_000: begin Legal = 1'b1; Unit = U_AES; UnitOp = 4'b0100; end           // AES64DS
          10'b0011111_000: begin Legal = 1'b1; Unit = U_AES; UnitOp = 4'b0000; end           // AES64DSM
          10'b0111111_000: begin Legal = 1'b1; Unit = U_AES; UnitOp = 4'b0011; end           // AES64KS2
          default: if (F7 == 7'b0000001) begin
            Legal  = 1'b1;
            Unit   = F3[2] ? U_DIV : U_MUL;
            UnitOp = {1'b0, F3};
          end
        endcase
      end
      7'b0111011: begin                                                 // OP-32
        {WritesRd, UsesRs1, UsesRs2, WForm} = 4'b1111;
        case ({F7, F3})
          10'b0000000_000: begin Legal = 1'b1; W = A + B; end                                // ADDW
          10'b0100000_000: begin Legal = 1'b1; W = A - B; end                                // SUBW
          10'b0000000_001: begin Legal = 1'b1; W = SllR; end                                 // SLLW
          10'b0000000_101: begin Legal = 1'b1; W = SrlR; end                                 // SRLW
          10'b0100000_101: begin Legal = 1'b1; W = SraR; end                                 // SRAW
          10'b0110000_001: begin Legal = 1'b1; W = RolR; end                                 // ROLW
          10'b0110000_101: begin Legal = 1'b1; W = RorR; end                                 // RORW
          10'b0000100_000: begin Legal = 1'b1; W = ZA + B; WForm = 1'b0; end                 // ADD.UW
          10'b0010000_010: begin Legal = 1'b1; W = (ZA << 1) + B; WForm = 1'b0; end          // SH1ADD.UW
          10'b0010000_100: begin Legal = 1'b1; W = (ZA << 2) + B; WForm = 1'b0; end          // SH2ADD.UW
          10'b0010000_110: begin Legal = 1'b1; W = (ZA << 3) + B; WForm = 1'b0; end          // SH3ADD.UW
          10'b0000100_100: begin Legal = 1'b1; W = {32'b0, B[15:0], A[15:0]}; end            // PACKW, and ZEXT.H
          default: if (F7 == 7'b0000001 & (F3 == 3'b000 | F3[2])) begin                      // MULW, DIVW, DIVUW, REMW, REMUW
            Legal  = 1'b1;
            Unit   = F3[2] ? U_DIV : U_MUL;
            UnitOp = {1'b0, F3};
            UnitW  = 1'b1;
          end
        endcase
      end
      7'b0001111: begin
        Fence  = F3 == 3'b000;                                          // no other observer, so no effect
        FenceI = F3 == 3'b001;
        Cmo    = F3 == 3'b010 & Rd == 5'd0 & (Rs2 == 5'd0 | Rs2 == 5'd1 | Rs2 == 5'd2 | Rs2 == 5'd4) & F7 == 7'd0;
        Zero   = Cmo & Rs2 == 5'd4;                                     // rv64gc_priv checks menvcfg and senvcfg
        Inval  = Cmo & Rs2 == 5'd0;                                     // it may be done as CBO.FLUSH
        UsesRs1 = Cmo;
        Legal  = Fence | FenceI | Cmo;
      end
      7'b0101111: if (F3 == 3'b010 | F3 == 3'b011) begin               // atomics; aq and rl have no effect with one hart
        Lr      = F7[6:2] == 5'b00010 & Rs2 == 5'd0;
        Sc      = F7[6:2] == 5'b00011;
        Rmw     = F7[6:2] inside {5'b00000, 5'b00001, 5'b00100, 5'b01000, 5'b01100, 5'b10000, 5'b10100, 5'b11000, 5'b11100};
        Load    = Lr;
        Store   = Sc | Rmw;
        UsesRs2 = Store;
        Legal   = Load | Store;
        {WritesRd, UsesRs1} = {Legal, Legal};
        W       = Sc ? {63'b0, ScFail} : F3[0] ? LoadShift : Sext32(LoadShift[31:0]);
      end
      7'b0000111, 7'b0100111, 7'b1010011, 7'b1000011, 7'b1000111,
      7'b1001011, 7'b1001111: begin                                     // FP: rv64gc_fpdec
        {Legal, Fp}     = {FpLegal, 1'b1};
        {Load, Store}   = {FpDec.Load, FpDec.Store};                    // Load and Store include the FP ones; RdWrite does not
        {WritesRd, UsesRs1} = {FpDec.WritesX, FpDec.X1};
        W               = FpIntVal;
      end
      7'b1110011: begin                                                 // SYSTEM
        Sys   = F3 == 3'b000;
        Csr   = F3[1:0] != 2'b00;
        {WritesRd, UsesRs1} = {Csr, Csr & ~F3[2]};                      // the value read comes from rv64gc_priv
        Legal = Sys | Csr;
      end
      default: ;
    endcase
    if (~Legal | IllegalComp | FetchFault) begin
      {WritesRd, UsesRs1, UsesRs2, Load, Store, Lr, Sc, Rmw, Taken, Fence, FenceI, Sys, Csr, Cmo, Zero, Inval, Fp} = '0;
      Unit   = U_NONE;
      NextPC = Link;
    end
  end

  // FP
  rv64gc_fpdec fpdec(.Instr, .FpOn, .Frm, .Legal(FpLegal), .D(FpDec));
  assign FpD       = Fp ? FpDec : '0;
  assign FpLoadVal = F3[1:0] == 2'b01 ? {48'hFFFFFFFFFFFF, LoadShift[15:0]} : F3[1:0] == 2'b10 ? {32'hFFFFFFFF, LoadShift[31:0]} : LoadShift;   // NaN-boxed

  assign RdWrite = WritesRd & Rd != 5'd0;
  assign RdVal   = Unit != U_NONE ? UnitVal : WForm ? Sext32(W[31:0]) : W;
  assign Illegal = (~Legal | IllegalComp) & ~FetchFault;
endmodule
