///////////////////////////////////////////
// access_equiv.sv
//
// Purpose: Prove the memory map, access faults, loads, stores and instruction fetch of rv32imc_spec against Sail
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// Combinational: one load, store or fetch from any state.  Sail's memory is one arbitrary aligned word (memory.sail).
// Sail's configuration gives one region to all peripherals, while Wally has five devices with gaps between them.
// The addresses where the two differ are listed exactly below; everywhere else the outcomes are equal.

`include "config.vh"
import cvw::*;
`include "parameter-defs.vh"

module access_equiv (
  input logic [31:0] Instr
);
  logic [31:0] PC, MemAdr, RdVal, StoreWord, WriteMask, XIn[32], XOut[32], Adr;
  logic        FetchFault, Illegal, Load, Store, Misaligned, AccessFault, RdWrite, Ok;
  logic [4:0]  Rd;
  logic [3:0]  StoreStrb;
  logic [1:0]  MemSize;
  logic        Ram, Clint, ClintReg, Sig, SigOk, Region, Rom, SailFault, WallyOnly, SailOnly;

  `include "sail_state.svh"
  sail_toplevel sail_globals(.arg0(Instr), .sail_return(Ok), .*);
  assign XIn[0]  = '0;
  assign XOut[0] = '0;
  assign {XIn[1], XOut[1]} = {in_x1, out_x1};
  assign {XIn[2], XOut[2]} = {in_x2, out_x2};
  assign {XIn[3], XOut[3]} = {in_x3, out_x3};
  assign {XIn[4], XOut[4]} = {in_x4, out_x4};
  assign {XIn[5], XOut[5]} = {in_x5, out_x5};
  assign {XIn[6], XOut[6]} = {in_x6, out_x6};
  assign {XIn[7], XOut[7]} = {in_x7, out_x7};
  assign {XIn[8], XOut[8]} = {in_x8, out_x8};
  assign {XIn[9], XOut[9]} = {in_x9, out_x9};
  assign {XIn[10], XOut[10]} = {in_x10, out_x10};
  assign {XIn[11], XOut[11]} = {in_x11, out_x11};
  assign {XIn[12], XOut[12]} = {in_x12, out_x12};
  assign {XIn[13], XOut[13]} = {in_x13, out_x13};
  assign {XIn[14], XOut[14]} = {in_x14, out_x14};
  assign {XIn[15], XOut[15]} = {in_x15, out_x15};
  assign {XIn[16], XOut[16]} = {in_x16, out_x16};
  assign {XIn[17], XOut[17]} = {in_x17, out_x17};
  assign {XIn[18], XOut[18]} = {in_x18, out_x18};
  assign {XIn[19], XOut[19]} = {in_x19, out_x19};
  assign {XIn[20], XOut[20]} = {in_x20, out_x20};
  assign {XIn[21], XOut[21]} = {in_x21, out_x21};
  assign {XIn[22], XOut[22]} = {in_x22, out_x22};
  assign {XIn[23], XOut[23]} = {in_x23, out_x23};
  assign {XIn[24], XOut[24]} = {in_x24, out_x24};
  assign {XIn[25], XOut[25]} = {in_x25, out_x25};
  assign {XIn[26], XOut[26]} = {in_x26, out_x26};
  assign {XIn[27], XOut[27]} = {in_x27, out_x27};
  assign {XIn[28], XOut[28]} = {in_x28, out_x28};
  assign {XIn[29], XOut[29]} = {in_x29, out_x29};
  assign {XIn[30], XOut[30]} = {in_x30, out_x30};
  assign {XIn[31], XOut[31]} = {in_x31, out_x31};
  assign PC = 32'h80000000;                      // any fetchable address: a load or store does not use the PC
  rv32imc_spec #(P) spec(.Raw(Instr), .PC, .Rs1Val(XIn[Instr[19:15]]), .Rs2Val(XIn[Instr[24:20]]), .LoadWord(in_w_data),
    .Product('0), .Quotient('0), .Remainder('0), .FetchFault, .Illegal, .Load, .Store, .Misaligned, .AccessFault, .MemAdr, .MemSize, .StoreStrb,
    .StoreWord, .Rd, .RdVal, .RdWrite);

  always_comb begin
    // Only 32-bit loads and stores.  decode_equiv.sv proves which words those are; compressed ones expand to them.
    data_word: assume ((Load | Store) & ~Illegal & Instr[1:0] == 2'b11);
    machine_or_user: assume (in_cur_privilege == Machine | in_cur_privilege == User);
    // step_equiv.sv proves that no instruction changes these
    csrs: assume (in_misa.bits == 32'h40101104 & (in_mstatus.bits & ~64'h221888) == 0 &
                  in_mstatus.bits[12] == in_mstatus.bits[11] & in_menvcfg.bits == 0);
    // The one word of memory is the one accessed
    window: assume (in_w_base == {MemAdr[31:2], 2'b00});
  end

  // Sail's memory map, for aligned accesses
  assign Adr      = MemAdr;
  assign Ram      = Adr[31:23] == 9'h100;                                      // 0x80000000-0x807FFFFF
  assign Rom      = Adr[31:12] == 20'h1 & Load;                                // 0x1000-0x1FFF, read only
  assign Region   = Adr >= 32'h02000000 & Adr <= 32'h11FFFFFF;                 // all peripherals
  assign Clint    = Adr >= 32'h02000000 & Adr <= 32'h020BFFFF;
  assign ClintReg = MemSize == 2'b10 & Adr inside {32'h02000000, 32'h02004000, 32'h02004004, 32'h0200BFF8, 32'h0200BFFC};
  // simple interrupt generator: 0x0C000000 and 0x0C000004 take words, but the second takes no store that sets a reserved bit
  assign Sig      = Adr >= 32'h0C000000 & Adr <= 32'h0C00001F;
  assign SigOk    = MemSize == 2'b10 & (Adr[4:0] == 0 | (Adr[4:0] == 4 & (Load | (XIn[Instr[24:20]] & 32'h7FFFF5F5) == 0)));
  assign SailFault = ~(Ram | Rom | (Region & (~Clint | ClintReg) & (~Sig | SigOk)));

  always_comb if ((Load | Store) & ~Illegal) begin
    no_exception: assert (~sail_have_exception);
    if (Misaligned) begin
      misaligned: assert (~Ok & out_w_cause == (Store ? 6 : 4) & out_w_tval == MemAdr);
    end else begin
      sail_map: assert (Ok == ~SailFault);
      if (~Ok) fault: assert (out_w_cause == (Store ? 7 : 5) & out_w_tval == MemAdr);
      if (Ram) ram: assert (Ok & ~AccessFault & out_w_ram);
      // Outside the peripherals and the boot ROM, both take or refuse the same accesses
      if (~Region & ~Rom) same: assert (Ok == ~AccessFault);
    end
    if (Ok & out_w_ram & Store) begin
      st_adr:  assert (out_w_adr == MemAdr & out_w_size == 32'(1) << MemSize);
      st_strb: assert (StoreStrb == 4'(((5'd1 << out_w_size[2:0]) - 5'd1) << MemAdr[1:0]));    // just the bytes that Sail writes
      st_data: assert (((out_w_write << {MemAdr[1:0], 3'b000}) & WriteMask) == (StoreWord & WriteMask));
    end
    if (Misaligned | SailFault) no_write: assert (~out_w_ram);
    cov_load:   cover (Ok & Load & Ram & RdWrite & MemSize == 2'b00 & RdVal[31]);
    cov_store:  cover (Ok & Store & Ram & MemSize == 2'b01 & MemAdr[1]);
    cov_mis:    cover (Misaligned & Store);
    cov_fault:  cover (~Ok & ~Misaligned & Load & AccessFault);
    // The two known kinds of difference
    cov_wally_only: cover (~Misaligned & ~Ok & ~AccessFault);
    cov_sail_only:  cover (~Misaligned & Ok & AccessFault);
  end
  assign WriteMask = {{8{StoreStrb[3]}}, {8{StoreStrb[2]}}, {8{StoreStrb[1]}}, {8{StoreStrb[0]}}};
  for (genvar i = 1; i < 32; i++) begin : regs
    always_comb if ((Load | Store) & ~Illegal) begin
      if (Ok & out_w_ram) eq_reg: assert (XOut[i] == ((RdWrite & Rd == i) ? RdVal : XIn[i]));
      if (~Ok | Store) keep_reg: assert (XOut[i] == XIn[i]);
    end
  end
endmodule
