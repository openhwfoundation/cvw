///////////////////////////////////////////
// int_equiv.sv
//
// Purpose: Prove that src/ieu computes what Sail says for one class of integer instructions, from the instruction word to the result
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// The whole ieu runs with arbitrary inputs, stalls and flushes; only the register file is replaced, by arbitrary values.
// step1 is an induction: while an instruction is in the Execute stage, the control registers hold what a second copy of the
// decoder gives for its word.  Every other step is combinational: it holds in any state in which step1 holds.

`include "config.vh"
import cvw::*;
`include "parameter-defs.vh"

module int_equiv #(parameter logic [55:0] CLASS = "itype") (    // the names of the classes in sail/extract.py
  input logic              clk, reset,
  input logic [31:0]       InstrD,
  input logic [1:0]        STATUS_FS,
  input logic [3:0]        ENVCFG_CBE,
  input logic              IllegalIEUFPUInstrD, FWriteIntE, FCvtIntE, FCvtIntW, SquashSCW,
  input logic [P.XLEN-1:0] PCE, PCLinkE, FIntResM, FIntDivResultW, CSRReadValW, MDUResultW, FCvtIntResW, ReadDataW,
  input logic              StallD, StallE, StallM, StallW, FlushD, FlushE, FlushM, FlushW
);
  // the instruction in the Execute stage
  logic        ValidE = 1'b0;       // it entered from Decode, and was legal there
  logic [31:0] InstrE;
  logic [1:0]  FSE;
  logic [3:0]  CBEE;
  always_ff @(posedge clk)
    if (reset | FlushE & ~StallE) ValidE <= 1'b0;
    else if (~StallE) begin
      ValidE <= ~IllegalIEUFPUInstrD;
      {InstrE, FSE, CBEE} <= {InstrD, STATUS_FS, ENVCFG_CBE};
    end

  ieu #(P) dut(.clk, .reset, .InstrD, .STATUS_FS, .ENVCFG_CBE, .IllegalIEUFPUInstrD, .PCE, .PCLinkE, .FWriteIntE, .FCvtIntE,
    .SquashSCW, .FIntResM, .FIntDivResultW, .CSRReadValW, .MDUResultW, .FCvtIntResW, .FCvtIntW, .ReadDataW,
    .StallD, .StallE, .StallM, .StallW, .FlushD, .FlushE, .FlushM, .FlushW,
    .IllegalBaseInstrD(), .PCSrcE(), .IEUAdrE(), .IntDivE(), .W64E(), .Funct3E(), .ForwardedSrcAE(), .ForwardedSrcBE(), .RdE(),
    .MDUActiveE(), .CMOpM(), .IFUPrefetchE(), .LSUPrefetchM(), .MemRWE(), .MemRWM(), .AtomicM(), .WriteDataM(), .Funct3M(), .SrcAM(),
    .RdM(), .InvalidateICacheM(), .FlushDCacheM(), .InstrValidD(), .InstrValidE(), .InstrValidM(), .BranchD(), .BranchE(), .JumpD(),
    .JumpE(), .RdW(), .StructuralStallD(), .LoadStallD(), .StoreStallD(), .CSRReadM(), .CSRWriteM(), .PrivilegedM(), .CSRWriteFenceM());

  // a second copy of the decoder, for the word in the Execute stage
  logic [63:0] ImmExt;
  controller #(P) dec(.clk, .reset, .StallD, .FlushD, .InstrD(InstrE), .STATUS_FS(FSE), .ENVCFG_CBE(CBEE), .IllegalIEUFPUInstrD(1'b0),
    .StallE, .FlushE, .FlagsE('0), .FWriteIntE, .FCvtIntE, .StallM, .FlushM, .StallW, .FlushW,
    .ImmSrcD(), .IllegalBaseInstrD(), .JumpD(), .BranchD(), .StructuralStallD(), .LoadStallD(), .StoreStallD(), .Rs1D(), .Rs2D(), .Rs2E(),
    .PCSrcE(), .ALUSrcAE(), .ALUSrcBE(), .ALUResultSrcE(), .ALUSelectE(), .Funct3E(), .Funct7E(), .IntDivE(), .W64E(), .UW64E(), .SubArithE(),
    .JumpE(), .BranchE(), .BranchSignedE(), .BSelectE(), .ZBBSelectE(), .BALUControlE(), .BMUActiveE(), .CZeroE(), .MDUActiveE(), .CMOpM(),
    .IFUPrefetchE(), .LSUPrefetchM(), .ForwardAE(), .ForwardBE(), .MemRWE(), .MemRWM(), .CSRReadM(), .CSRWriteM(), .PrivilegedM(), .AtomicM(),
    .Funct3M(), .InvalidateICacheM(), .FlushDCacheM(), .InstrValidD(), .InstrValidE(), .InstrValidM(), .FWriteIntM(), .RegWriteW(), .IntDivW(),
    .ResultSrcW(), .CSRWriteFenceM(), .RdE(), .RdM(), .RdW());
  extend #(P) decext(.InstrD(InstrE[31:7]), .ImmSrcD(dec.ImmSrcD), .ImmExtD(ImmExt));

  // names of the signals that are compared
  logic [27:0] MuxE, MuxD;          // what chooses the operands and the result in the Execute stage
  logic [25:0] EffectE, EffectD;    // everything else that the instruction could do
  logic [11:0] BMUE, BMUD;
  assign MuxE = {dut.c.ALUSelectE, dut.c.ALUSrcAE, dut.c.ALUSrcBE, dut.c.ALUResultSrcE, dut.c.JumpE, dut.c.Funct3E, dut.c.Funct7E, dut.c.W64E,
                 dut.c.UW64E, dut.c.SubArithE, dut.c.CZeroE, dut.c.Rs2E, dut.c.BranchE};
  assign MuxD = {dec.ALUSelectD, dec.ALUSrcAD, dec.ALUSrcBD, dec.ALUResultSrcD, dec.JumpD, dec.Funct3D, dec.Funct7D, dec.W64D,
                 dec.BUW64D, dec.SubArithD, dec.CZeroD, dec.Rs2D, dec.BranchD};
  assign EffectE = {dut.c.IEURegWriteE, dut.c.ResultSrcE, dut.c.MemRWE, dut.c.CSRReadE, dut.c.CSRWriteE, dut.c.PrivilegedE, dut.c.MDUE, dut.c.AtomicE,
                    dut.c.InvalidateICacheE, dut.c.FlushDCacheE, dut.c.FenceE, dut.c.CMOpE, dut.c.IFUPrefetchE, dut.c.LSUPrefetchE, dut.c.RdE};
  assign EffectD = {dec.RegWriteD, dec.ResultSrcD, dec.MemRWD, dec.CSRReadD, dec.CSRWriteD, dec.PrivilegedD, dec.MDUD, dec.AtomicD,
                    dec.InvalidateICacheD, dec.FlushDCacheD, dec.FenceD, dec.CMOpD, dec.IFUPrefetchD, dec.LSUPrefetchD, dec.RdD};
  assign BMUE = {dut.c.BSelectE, dut.c.ZBBSelectE, dut.c.BALUControlE, dut.c.BMUActiveE};
  assign BMUD = {dec.bitmanipi.bmuctrl.BSelectD, dec.bitmanipi.bmuctrl.ZBBSelectD, dec.bitmanipi.bmuctrl.BALUControlD, ~dec.bitmanipi.bmuctrl.IllegalBitmanipInstrD};

  // Sail
  logic        Ok, Same, MisaM;
  logic [63:0] PC, XIn[32], XOut[32];
  sail_single sail(.Instr(InstrE), .Ok, .Same, .MisaM, .PC, .XIn, .XOut);

  // which class holds the word, written independently of the RTL and of Sail
  localparam logic [55:0] NONE = '0, MULDIV = "muldiv";
  logic [55:0] Class;
  logic        IntOp, InClass;
  logic [6:0]  f7;
  logic [4:0]  rs2;
  logic [2:0]  f3;
  assign {f7, rs2} = InstrE[31:20];
  assign f3 = InstrE[14:12];
  assign IntOp = InstrE[6:0] inside {7'b0010011, 7'b0110011, 7'b0011011, 7'b0111011, 7'b0110111, 7'b0010111};
  always_comb begin
    Class = NONE;
    case (InstrE[6:0])
      7'b0110111, 7'b0010111: Class = "upper";
      7'b0010011: case (f3)
        3'b001: casez ({f7, rs2})
          12'b000000_??????: Class = "shifti";
          12'b0010100?????, 12'b0010101?????, 12'b010010_??????, 12'b011010_??????: Class = "bitimm";    // bseti, bclri, binvi
          12'b0110000_00000: Class = "clz";
          12'b0110000_00001: Class = "ctz";
          12'b0110000_00010: Class = "cpop";
          12'b0110000_0010?: Class = "extend";
          12'b0001000_000??: Class = "sha256";
          12'b0001000_0010?: Class = "sha512s";
          12'b0001000_0011?: Class = "sha512g";
          12'b0011000_00000: Class = "aeskey";                                      // aes64im
          12'b0011000_1????: if (rs2[3:0] <= 10) Class = "aeskey";                  // aes64ks1i
          default: ;
        endcase
        3'b101: casez ({f7, rs2})
          12'b0?0000_??????: Class = "shifti";
          12'b010010_??????: Class = "bitimm";                                      // bexti
          12'b011000_??????: Class = "rori";
          12'h287, 12'h6b8, 12'h687: Class = "bytes";                               // orc.b, rev8, brev8
          default: ;
        endcase
        default: Class = "itype";
      endcase
      7'b0110011: case ({f7, f3})
        10'b0000000_000, 10'b0100000_000: Class = "addsub";
        10'b0000000_001, 10'b0000000_101, 10'b0100000_101: Class = "shift";
        10'b0000000_010, 10'b0000000_011: Class = "slt";
        10'b0000000_100, 10'b0000000_110, 10'b0000000_111: Class = "logic";
        10'b0100000_100, 10'b0100000_110, 10'b0100000_111: Class = "logicn";
        10'b0000100_100, 10'b0000100_111: Class = "pack";
        10'b0000101_001: Class = "clmul";
        10'b0000101_010: Class = "clmulr";
        10'b0000101_011: Class = "clmulh";
        10'b0000101_100, 10'b0000101_101, 10'b0000101_110, 10'b0000101_111: Class = "minmax";
        10'b0000111_101, 10'b0000111_111: Class = "czero";
        10'b0010000_010, 10'b0010000_100, 10'b0010000_110: Class = "zba";
        10'b0010100_001, 10'b0100100_001, 10'b0100100_101, 10'b0110100_001: Class = "bit";
        10'b0010100_010: Class = "xperm4";
        10'b0010100_100: Class = "xperm8";
        10'b0110000_001, 10'b0110000_101: Class = "rot";
        10'b0011001_000, 10'b0011011_000: Class = "aesenc";
        10'b0011101_000, 10'b0011111_000: Class = "aesdec";
        10'b0111111_000: Class = "aeskey";                                          // aes64ks2
        default: if (f7 == 7'b0000001) Class = MULDIV;
      endcase
      7'b0011011: casez ({f3, f7, rs2})
        15'b000_???????_?????: Class = "addiw";
        15'b001_0000000_?????, 15'b101_0?00000_?????: Class = "shiftiw";
        15'b001_000010?_?????: Class = "zba";                                       // slli.uw
        15'b001_0110000_00000: Class = "clzw";
        15'b001_0110000_00001: Class = "ctzw";
        15'b001_0110000_00010: Class = "cpopw";
        15'b101_0110000_?????: Class = "rori";                                      // roriw
        default: ;
      endcase
      7'b0111011: case ({f7, f3})
        10'b0000000_000, 10'b0100000_000: Class = "addsubw";
        10'b0000000_001, 10'b0000000_101, 10'b0100000_101: Class = "shiftw";
        10'b0000100_000, 10'b0010000_010, 10'b0010000_100, 10'b0010000_110: Class = "zba";    // add.uw, sh1add.uw ...
        10'b0000100_100: Class = rs2 == 0 ? "extend" : "pack";                      // zext.h is packw with rs2 = x0
        10'b0110000_001, 10'b0110000_101: Class = "rotw";
        10'b0000001_000, 10'b0000001_100, 10'b0000001_101, 10'b0000001_110, 10'b0000001_111: Class = MULDIV;
        default: ;
      endcase
      default: ;
    endcase
  end
  // Sail has two clauses for zext.h; both are compared
  assign InClass = Class == CLASS | CLASS == "pack" & Class == "extend" & InstrE[6:0] == 7'b0111011;

  // The assumptions.  ../coreall proves the operands (its forwarding and its PC).
  always_comb if (ValidE) begin
    // only for the operands that the instruction uses: ../coreall/rv64gc_refine.sv proves no more (thm_ops)
    if (~(InstrE[6:0] inside {7'b0110111, 7'b0010111})) operand_a: assume (dut.dp.ForwardedSrcAE == XIn[InstrE[19:15]]);
    if (InstrE[6:0] inside {7'b0110011, 7'b0111011})    operand_b: assume (dut.dp.ForwardedSrcBE == XIn[InstrE[24:20]]);
    operand_pc: assume (PCE == PC);
    misa_m:    assume (MisaM);
  end

  always_comb if (ValidE) begin
    step1_mux:    assert (MuxE == MuxD);
    step1_effect: assert (EffectE == EffectD);
    step1_bmu:    assert (BMUE == BMUD);
    if (dec.ImmSrcD <= 5) step1_imm: assert (dut.dp.ImmExtE == ImmExt);
    // The decoder.  Sail accepts only words of this class, and the RTL exactly the words that have a class.
    step2_only:   assert (~Ok | InClass);
    if (InClass) step2_sail: assert (Ok & Same);
    if (IntOp) step2_legal: assert (dec.IllegalBaseInstrD == (Class == NONE));
    if (InClass) step3_effect: assert (EffectE == {1'b1, 20'b0, InstrE[11:7]} |
      InstrE[14:0] == {3'b110, 5'b0, 7'b0010011} & EffectE[25:7] == {1'b1, 18'b0} & EffectE[4:0] == 0);         // a prefetch hint: ori x0
    cov_class: cover (Class == CLASS & InstrE[11:7] != 0 & dut.dp.ForwardedSrcAE[62:59] == 4'h1 & dut.dp.IEUResultE != 0);
  end
  // Sail writes the RTL's result to rd, and changes no other register
  for (genvar i = 1; i < 32; i++) begin : regs
    always_comb if (ValidE & InClass) step4_rest: assert (XOut[i] == XIn[i] | InstrE[11:7] == i);
  end
  always_comb if (ValidE & InClass & InstrE[11:7] != 0) step4_result: assert (XOut[InstrE[11:7]] == dut.dp.IEUResultE);

  // The units that ../coreall replaces: they get the registers and this select code, and the result is theirs.  With step4, for all
  // operands, a unit gives Sail's result for its select code.
  logic [63:0] A, B, RevA;
  logic [3:0]  Select;
  assign A = XIn[InstrE[19:15]];
  assign B = XIn[InstrE[24:20]];
  for (genvar i = 0; i < 64; i++) assign RevA[i] = A[63-i];
  always_comb begin
    Select = 4'b0000;
    case (CLASS)
      "clmul":  Select = 4'b0001;
      "clmulh": Select = 4'b0011;
      "clmulr": Select = 4'b0010;
      "xperm4": Select = 4'b0001;
      "aesenc": Select = f7 == 7'b0011011 ? 4'b0001 : 4'b0101;                               // aes64esm, aes64es
      "aesdec": Select = f7 == 7'b0011111 ? 4'b0000 : 4'b0100;                               // aes64dsm, aes64ds
      "aeskey": Select = f7 == 7'b0111111 ? 4'b0011 : rs2[4] ? 4'b0010 : 4'b1000;            // aes64ks2, aes64ks1i, aes64im
      "sha256", "sha512s", "sha512g": Select = {rs2[2], 1'b0, ~rs2[1], rs2[0]};              // sig0, sig1, sum0, sum1
      default: ;
    endcase
  end
  if (CLASS inside {"clmul", "clmulh", "clmulr"}) begin : units
    always_comb if (ValidE & InClass) step5_select: assert (dut.dp.alu.bitmanipalu.balu.zbc.ZBC.A == A & dut.dp.alu.bitmanipalu.balu.zbc.ZBC.B == B &
      dut.dp.alu.bitmanipalu.balu.zbc.ZBC.RevA == RevA & dut.dp.alu.bitmanipalu.balu.zbc.ZBC.Funct3 == Select[1:0] & dut.dp.IEUResultE == dut.dp.alu.bitmanipalu.balu.zbc.ZBC.ZBCResult);
  end else if (CLASS inside {"xperm4", "xperm8"}) begin : units
    always_comb if (ValidE & InClass) step5_select: assert (dut.dp.alu.bitmanipalu.balu.zbkx.ZBKX.A == A & dut.dp.alu.bitmanipalu.balu.zbkx.ZBKX.B == B &
      dut.dp.alu.bitmanipalu.balu.zbkx.ZBKX.ZBKXSelect == Select[0] & dut.dp.IEUResultE == dut.dp.alu.bitmanipalu.balu.zbkx.ZBKX.ZBKXResult);
  end else if (CLASS inside {"aesenc", "aesdec", "aeskey"}) begin : units
    always_comb if (ValidE & InClass) step5_select: assert (dut.dp.alu.bitmanipalu.balu.zknde.genblk1.ZKN64.A == A & (Select inside {4'b0010, 4'b1000} | dut.dp.alu.bitmanipalu.balu.zknde.genblk1.ZKN64.B == B) &   // see aes_free.sv
      (Select != 4'b0010 | dut.dp.alu.bitmanipalu.balu.zknde.genblk1.ZKN64.round == rs2[3:0]) &
      dut.dp.alu.bitmanipalu.balu.zknde.genblk1.ZKN64.ZKNSelect == Select & dut.dp.IEUResultE == dut.dp.alu.bitmanipalu.balu.zknde.genblk1.ZKN64.ZKNDEResult);
  end else if (CLASS inside {"sha256", "sha512s", "sha512g"}) begin : units
    always_comb if (ValidE & InClass) step5_select: assert (dut.dp.alu.bitmanipalu.balu.zknh.genblk1.ZKNH64.A == A &
      dut.dp.alu.bitmanipalu.balu.zknh.genblk1.ZKNH64.ZKNHSelect == Select & dut.dp.IEUResultE == dut.dp.alu.bitmanipalu.balu.zknh.genblk1.ZKNH64.ZKNHResult);
  end
endmodule
