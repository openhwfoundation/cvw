///////////////////////////////////////////
// fp_equiv.sv
//
// Purpose: Prove what a floating-point instruction, other than a load or a store, reads and writes in rv64gc_spec, against Sail
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// Combinational: one instruction in any state.  The specification takes the results of the arithmetic, F(Instr, frm, operands), as inputs.
// Here a second run of Sail gives them: it executes the same instruction, with the same frm and the same values of the registers that the
// specification says it reads.  Everything else in the second run is arbitrary, and its flags start at 0.  So if the first run
// equals the specification with these results, they depend on the operands only.
// The functions of SoftFloat are arbitrary, but both runs get the same results from them.  That is right because each run calls at most one (an
// assertion in the Sail text), and both call the same one with the same arguments (sf_args), which cannot depend on the results.

`include "config.vh"
import cvw::*;
import rv64gc_pkg::*;
import rv64gc_fp_pkg::*;
`include "parameter-defs.vh"

module fp_equiv (
  input logic [31:0] Instr,
  input logic [4:0]  Reg                         // any register
);
  logic         Ok, Ok2, FsOn, Dirty, OpFp;
  logic         Compressed, FetchFault, Illegal, Fence, FenceI, Sys, Csr, Cmo, Fp, Taken, RdWrite, UsesRs1, UsesRs2, UnitW;
  logic         Load, Store, Lr, Sc, Rmw, ScFail, Zero, Inval;
  logic [63:0]  NextPC, RdVal, FpResult, FpIntVal;
  logic [4:0]   Rd, FpFlags;
  logic [2:0]   Frm;
  unit_t        Unit;
  fpdec_t       D;
  `include "sail_state.svh"
  `include "sail_second.svh"
  `include "xregs.svh"
  `include "xregs2.svh"
  `include "fregs.svh"
  `include "fregs2.svh"
  `include "fp_same.svh"
  sail_toplevel sail_globals(.arg0(Instr), .sail_return(Ok), .*);
  sail_toplevel sail_second(.arg0(Instr), .sail_return(Ok2), .sail_have_exception(sail_have_exception2), `SECOND_PORTS);

  assign FsOn = in_mstatus.bits[14:13] != 2'b00;
  assign Frm  = in_fcsr.bits[7:5];
  rv64gc_spec #(P, 0) spec(.Raw(Instr), .PC(in_PC), .Rs1Val(XIn[Instr[19:15]]), .Rs2Val('0), .LoadLo('0), .LoadHi('0), .UnitVal('0), .Resv(1'b0), .ResvAdr('0),
    .Priv(2'b11), .DataPriv(2'b11), .SatpMode('0), .FetchT1('0), .FetchT2('0), .DataT1('0), .DataT2('0), .FetchPage(), .FetchPA1(), .FetchPA2(),
    .DataPage(), .MemPA1(), .MemPA2(), .PmpCfg('0), .PmpAddr('0), .FpOn(FsOn), .Frm, .FpStoreVal('0), .FpIntVal, .FpD(D), .FpLoadVal(),
    .Instr(), .Compressed, .FetchFault, .FetchFaultAdr(), .Illegal, .Fence, .FenceI, .Sys, .Csr, .Cmo, .Fp,
    .NextPC, .Taken, .RdWrite, .Rd, .RdVal, .UsesRs1, .UsesRs2, .Unit, .UnitOp(), .UnitW, .Load, .Store, .Lr, .Sc, .Rmw, .ScFail, .Zero, .Inval,
    .DataFault(), .FirstOK(), .SecondOK(), .DataFaultAdr(), .Cached(), .MemAdr(), .MemSize(), .StoreMask(), .StoreData());

  // F: the results of the second run
  assign FpResult = FOut2[Instr[11:7]];
  assign FpIntVal = XOut2[Instr[11:7]];
  assign FpFlags  = out2_fcsr.bits[4:0];
  assign OpFp     = Instr[6:0] inside {7'b1010011, 7'b1000011, 7'b1000111, 7'b1001011, 7'b1001111};

  always_comb begin
    // It selects the case: decode_equiv.sv proves which words these are, and fpaccess_equiv.sv has the loads and stores
    opcode:   assume (OpFp);
    fetched:  assume (~FetchFault);
    pc:       assume (~in_PC[0]);
    // step_equiv.sv proves that every step keeps these.  They hold in both runs.
    mode:     assume (in_cur_privilege inside {Machine, Supervisor, User} & in2_cur_privilege inside {Machine, Supervisor, User});
    csrs:     assume (in_misa.bits == {2'b10, 36'b0, P.MISA[25:0]} & in2_misa.bits == in_misa.bits & in_mstatus.bits[39:32] == 8'h0A & in2_mstatus.bits[39:32] == 8'h0A);
    sd:       assume (in_mstatus.bits[63] == (in_mstatus.bits[14:13] == 2'b11));
    // The second run
    second:   assume (in2_mstatus.bits[14:13] != 2'b00 & in2_fcsr.bits[7:5] == Frm & in2_fcsr.bits[4:0] == 5'b0);
    if (D.F1) operand1: assume (FIn2[Instr[19:15]] == FIn[Instr[19:15]]);
    if (D.F2) operand2: assume (FIn2[Instr[24:20]] == FIn[Instr[24:20]]);
    if (D.F3) operand3: assume (FIn2[Instr[31:27]] == FIn[Instr[31:27]]);
    if (D.X1) operandx: assume (XIn2[Instr[19:15]] == XIn[Instr[19:15]]);
    softfloat: assume (in2_w_sf_flags == in_w_sf_flags & in2_w_sf_result == in_w_sf_result);
  end

  // The register that is written.  One assertion for each kind of instruction, as all together are too large for a solver.
  logic RdOK;
  assign RdOK = (~D.WritesF | FOut[Rd] == FpResult) & (~RdWrite | Rd == 5'd0 | XOut[Rd] == RdVal);
  for (genvar i = 0; i < 32; i++) begin : op
    always_comb if (Instr[6:0] == 7'b1010011 & Instr[31:27] == 5'(i)) rd: assert (RdOK);
  end
  for (genvar i = 0; i < 4; i++) begin : fma
    always_comb if (Instr[6:0] == {3'b100, 2'(i), 2'b11})             rd: assert (RdOK);
  end

  assign Dirty = Ok & (D.WritesF | FpFlags != 5'd0);
  always_comb begin
    no_exception: assert (~sail_have_exception);                       // Sail's functions run to their end
    legal:        assert (Ok == ~Illegal);                             // FS, static and dynamic rounding modes included
    repeats:      assert (~Ok | Ok2);
    if (~Ok) no_call: assert (~out_w_sf_called);
    if (Ok)  sf_args: assert (out_w_sf_called == out2_w_sf_called & out_w_sf_name == out2_w_sf_name & out_w_sf_args == out2_w_sf_args);
    kind:         assert (Illegal | Fp & ~(Fence | FenceI | Sys | Csr | Cmo | Load | Store | Lr | Sc | Rmw | Zero | Inval | Taken | D.Load | D.Store | UsesRs2 | UnitW));
    x1:           assert (UsesRs1 == D.X1);
    next_pc:      assert (~Ok | out_nextPC == NextPC);
    fcsr:         assert (out_fcsr.bits == {in_fcsr.bits[31:5], in_fcsr.bits[4:0] | (Ok ? FpFlags : 5'd0)});
    status:       assert (out_mstatus.bits == (Dirty ? {1'b1, in_mstatus.bits[62:15], 2'b11, in_mstatus.bits[12:0]} : in_mstatus.bits));
    same:         assert (fp_same);                                    // nothing else changes
    // The other registers keep their values, and so do all when the instruction is illegal
    if (~(D.WritesF & Rd == Reg))              f_keep: assert (FOut[Reg] == FIn[Reg]);
    if (~(RdWrite & Rd == Reg) & Reg != 5'd0)  x_keep: assert (XOut[Reg] == XIn[Reg]);
    cov_add:    cover (Ok & Instr[31:25] == 7'b0000001 & FpFlags == 5'd1 & Rd == Reg & FOut[Reg] != FIn[Reg]);
    cov_madd:   cover (Ok & D.F3 & Instr[19:15] != Instr[24:20] & Instr[31:27] == Rd & FOut[Rd] != FIn[Rd]);
    cov_int:    cover (Ok & D.WritesX & RdWrite & Rd == Reg & D.F1 & RdVal[63] & FpFlags[4]);
    cov_fromx:  cover (Ok & D.X1 & Instr[31:27] == 5'b11010 & XIn[Instr[19:15]] != XIn2[Instr[24:20]]);
    cov_dyn:    cover (~Ok & FsOn & Instr[31:25] == 7'b0000000 & Instr[14:12] == 3'b111);
    cov_static: cover (~Ok & FsOn & Instr[31:25] == 7'b0000000 & Instr[14:12] == 3'b101);
    cov_off:    cover (~Ok & ~FsOn & Instr[31:25] == 7'b0000000 & Instr[14:12] == 3'b000);
    cov_flags:  cover (Ok & ~D.WritesF & Dirty & in_mstatus.bits[14:13] == 2'b01);       // only the flags make FS dirty
    cov_clean:  cover (Ok & D.WritesX & ~Dirty & in_mstatus.bits[14:13] == 2'b10);
    cov_fli:    cover (Ok & Instr[31:20] == 12'b111100100001 & FpResult[62:52] == 11'h3FF);
    cov_mod:    cover (Ok & Instr[31:20] == 12'b110000101000 & FpFlags == 5'd16);
    cov_call:   cover (Ok & ~out_w_sf_called & D.WritesF & D.F2);
    cov_box:    cover (Ok & Instr[31:25] == 7'b0010000 & Instr[14:12] == 3'b000 & FIn[Instr[19:15]][63:32] != '1 & D.F1);   // an operand that is not NaN-boxed
  end
endmodule
