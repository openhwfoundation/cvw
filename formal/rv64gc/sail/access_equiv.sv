///////////////////////////////////////////
// access_equiv.sv
//
// Purpose: Prove the memory map, access faults, loads and stores of rv64gc_spec against Sail, misaligned ones included
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// Combinational: one load or store in any mode, with translation on or off.  memory.sail and pmp_lines.sv say how memory and the PMP answers get in.
// Sail's configuration gives one region to all peripherals, while Wally has six devices with gaps between them.
// The addresses where the two differ are listed exactly below; everywhere else the outcomes are equal.

`include "config.vh"
import cvw::*;
import rv64gc_pkg::*;
`include "parameter-defs.vh"

module access_equiv (
  input logic [31:0] Instr,
  input logic [4:0]  Reg                         // any register
);
  `include "memory.svh"
  `include "sail_second.svh"
  // Sail divides an access to two pages, and the export makes one part in each call.  The second call starts from the same state, with the data of
  // the first, after the first has succeeded.  It computes the address again, so it gives what the loop in Sail gives.
  logic              Ok2, Two, Except, Ran, Same;
  logic [5:0]        Cause;
  logic [63:0]       Tval, XNew;
  logic [15:0]       Mask;
  logic [127:0]      Write;
  logic [63:0]       XOut2[32];
  sail_toplevel sail_second(.arg0(Instr), .sail_return(Ok2), .sail_have_exception(sail_have_exception2), `SECOND_PORTS);
  always_comb part2: assume (in2_w_second & in2_w_part == out_w_part & same_start);
  `include "xregs2.svh"
  assign Two    = Split & Ok1;
  assign Ok     = Two ? Ok2 : Ok1;
  assign Except = sail_have_exception | Two & sail_have_exception2;
  assign Same   = model_same & (~Two | model_same2);
  assign Ran    = out_w_ram | Two & out2_w_ram;
  assign Mask   = out_w_mask | (Two ? out2_w_mask : '0);
  assign Write  = out_w_write | (Two ? out2_w_write : '0);
  assign Cause  = Two ? out2_w_cause : out_w_cause;
  assign Tval   = Two ? out2_w_tval : out_w_tval;
  assign XNew   = Two ? XOut2[Reg] : XOut[Reg];
  logic Class, Clint, ClintReg, Sig, SigOk, MapOk, SailOk, Device, Odd;
  assign Class = (Load | Store) & ~Illegal & Instr[6:0] != 7'b0101111;
  assign {Resv, ResvAdr} = '0;
  // It selects the case: the export of this part knows only these instructions, and decode_equiv.sv proves which words they are
  always_comb opcode: assume (Instr[6:0] inside {7'b0000011, 7'b0100011});
  always_comb begin
    // The hart is number 0, and the host interface of the simulator is off
    hart: assume (in_mhartid == 64'b0 & in_htif_tohost_base.tag == ZNONEZIBZK);
  end

  // The registers of Sail's CLINT, each with the sizes that it takes
  assign Clint    = Adr >= 64'h02000000 & Adr <= 64'h020BFFFF;
  assign ClintReg = MemSize == 2'b10 & Adr inside {64'h02000000, 64'h02004000, 64'h02004004, 64'h0200BFF8, 64'h0200BFFC} |
                    MemSize == 2'b11 & Adr inside {64'h02000000, 64'h02004000, 64'h0200BFF8};
  // simple interrupt generator: 0x0C000000 and 0x0C000004 take words, but the second takes no store that sets a reserved bit
  assign Sig      = Adr >= 64'h0C000000 & Adr <= 64'h0C00001F;
  assign SigOk    = MemSize == 2'b10 & (Adr[4:0] == 0 | (Adr[4:0] == 4 & (Load | (Rs2Val[31:0] & 32'h7FFFF5F5) == 0)));
  assign MapOk    = (Ram | Rom & Load) & ~Ends | Region & Aligned & (~Clint | ClintReg) & (~Sig | SigOk);
  assign Pmp1     = Load ? in_w_perm1[0] : in_w_perm1[1];
  assign Pmp2     = Load ? in_w_perm2[0] : in_w_perm2[1];
  assign SailOk   = ~Fault1 & MapOk & Pmp1 & (~Crosses | Pmp2) & (~Split | ~Fault2 & (Ram2 | Rom2 & Load));
  // In two pages, and one of them holds peripherals.  Wally refuses that.  Sail makes two accesses, and each half may be one that a peripheral takes.
  assign Odd      = Split & (Region | Region2);
  // Wally's devices, with the sizes that they take
  assign Device   = Adr >= 64'h02000000 & Adr <= 64'h0200FFFF                          // CLINT, any size
                  | Adr >= 64'h0C000000 & Adr <= 64'h0FFFFFFF & MemSize == 2'b10       // PLIC
                  | Adr >= 64'h10000000 & Adr <= 64'h10000007 & MemSize == 2'b00       // UART
                  | Adr >= 64'h10020000 & Adr <= 64'h100200FF & MemSize == 2'b10       // PWM
                  | Adr >= 64'h10040000 & Adr <= 64'h10040FFF & MemSize == 2'b10       // SPI
                  | Adr >= 64'h10060000 & Adr <= 64'h100600FF & MemSize == 2'b10;      // GPIO

  always_comb begin
    class_ok: assert (Class == (Instr[6:0] == 7'b0000011 & Instr[14:12] != 3'b111 | Instr[6:0] == 7'b0100011 & ~Instr[14]));
    if (Class) begin
      no_exception: assert (~Except);
      if (Ok1) parts: assert (out_w_more == Split);
      if (Two & Ok2) parts2: assert (~out2_w_more & (out_w_mask & out2_w_mask) == '0);
      if (~Odd) sail_map: assert (Ok == SailOk);
      wally_map:    assert (DataFault == ~(~Fault1 & ((Ram | Rom & Load) & ~Ends | Device & Aligned) & Pmp1 & (~Crosses | Pmp2) & (~Split | ~Fault2 & (Ram2 | Rom2 & Load))));
      if (Odd) odd: assert (DataFault);
      // Outside the peripherals, both take or refuse the same accesses
      if (~(Region & Aligned) & ~Odd) same_fault: assert (Ok == ~DataFault);
      if (~Ok) begin
        if (~Odd & DataFault) cause: assert (Cause == (DataPage ? (Store ? 15 : 13) : (Store ? 7 : 5)));
        // Of a store in two pages, Sail writes the first part before it translates the second page.  Wally writes nothing.  The ISA allows both.
        if (~Odd) no_write: assert (Mask == (Split & Store & FirstOK ? StoreMask & 16'h00FF : 16'b0));
        if (Split & Store & FirstOK & ~Odd) part_data: assert (((Write ^ StoreData) & WriteBits & 128'hFFFFFFFFFFFFFFFF) == '0);
      end
      // An access that leaves the RAM or the boot ROM: Sail reports its first byte, and Wally the first one that is outside
      if (~Ok & DataFault & ~Odd) tval: assert (Tval == (Ends & Pmp1 ? MemAdr : DataFaultAdr));
      if (Ends & Pmp1 & DataFault & ~(Rom & Store)) tval_end: assert (DataFaultAdr == Line2 & DataFaultAdr > MemAdr);
      if (Ok & Ran & ~Odd) begin
        st_mask:    assert (Mask == (Store ? StoreMask : 16'b0));
        if (Store) st_data: assert ((Write & WriteBits) == (StoreData & WriteBits));
      end
      if ((~Ok | Ran) & ~Odd) same: assert (Same);              // no CSR and no device changes
      if (Ram & Ok & ~Odd) ram: assert (Ran & ~DataFault);
    end
    cov_load:   cover (Class & Ok & Load & Ram & RdWrite & MemSize == 2'b00 & RdVal[63]);
    cov_eight:  cover (Class & Ok & Store & Ram & Crosses & Adr[0] & MemSize == 2'b11);       // eight pieces in two blocks
    cov_two:    cover (Class & Ok & Load & Rom & Adr[1:0] == 2'b10 & MemSize == 2'b10 & RdWrite);
    cov_second: cover (Class & ~Ok & Store & Ram & Pmp1 & ~Pmp2 & Crosses & ~Ends);
    cov_end:    cover (Class & ~Ok & Load & Ram & Ends & Pmp1 & Adr[2:0] == 3'd1);
    cov_mprv:   cover (Class & ~Ok & Ram & Priv == 2'b11 & DataPriv == 2'b00 & Aligned);
    cov_mis_io: cover (Class & ~Ok & DataFault & ~Aligned & Region & Pmp1);
    // Pages
    cov_paged:  cover (Class & Ok & Load & Paged & Priv == 2'b00 & Ram & RdWrite & MemAdr[63:12] != Adr[63:12] & Crosses & ~Split);
    cov_split3: cover (Class & Ok & Store & Split & Priv == 2'b01 & MemSize == 2'b11 & MemAdr[2:0] == 3'd5 & Adr2[63:12] != Adr[63:12] + 52'd1);
    cov_split7: cover (Class & Ok & Load & Split & MemSize == 2'b11 & MemAdr[2:0] == 3'd1 & Rom2 & RdWrite);
    cov_page1:  cover (Class & ~Ok & Load & DataPage & Split & Fault2 & ~in_w_fault2[1]);
    cov_page2:  cover (Class & ~Ok & Store & DataPage & Split & ~Fault1 & Mask != '0 & Priv == 2'b00);
    cov_walk2:  cover (Class & ~Ok & Load & ~DataPage & Split & FirstOK & Fault2);
    cov_odd:    cover (Class & Ok & Odd);
    // The known kinds of difference in the peripherals
    cov_wally_fault: cover (Class & Ok & DataFault);
    cov_clint_fault: cover (Class & ~Ok & ~DataFault & Clint);
    cov_sig_fault:   cover (Class & ~Ok & ~DataFault & Sig);
  end
  always_comb if (Class & Reg != 5'd0) begin
    if (Ok & Ran & ~Odd) eq_reg:   assert (XNew == ((RdWrite & Rd == Reg) ? RdVal : XIn[Reg]));
    if (~Ok | Store)    keep_reg: assert (XNew == XIn[Reg]);
  end
endmodule
