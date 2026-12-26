///////////////////////////////////////////
// sail_equiv.sv
//
// Purpose: Prove that rv32e_spec agrees with the SystemVerilog that Sail generates for one instruction class
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwgroup/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// Combinational: every instruction word, PC, register file and memory word is covered by one SAT query.
// sail_state is written by wrap.py around the generated sail_toplevel.

module sail_equiv #(parameter string CLASS = "jump") (
  input logic [31:0] Instr
);

  typedef enum logic [3:0] {NONE, JUMP, IMM, SHIFTIMM, ADDSUB, SLT, LOGIC, SHIFT, LOAD, STORE, FENCE} class_t;
  localparam class_t THIS = CLASS == "jump"  ? JUMP  : CLASS == "imm"   ? IMM   : CLASS == "shiftimm" ? SHIFTIMM :
                            CLASS == "addsub"? ADDSUB: CLASS == "slt"   ? SLT   : CLASS == "logic"    ? LOGIC :
                            CLASS == "shift" ? SHIFT : CLASS == "load"  ? LOAD  : CLASS == "store"    ? STORE :
                            CLASS == "fence" ? FENCE : NONE;

  logic        Ok, SailLoad, SailStore;
  logic [31:0] PC, SailNextPC, LoadWord, SailAdr, SailWData;
  logic [2:0]  SailBytes;
  logic [31:0] XIn[16], XOut[16], XExp[16];
  class_t      Class;

  sail_state sail(.Instr, .Ok, .PC, .NextPC(SailNextPC), .XIn, .XOut, .LoadWord,
                  .Load(SailLoad), .Store(SailStore), .Adr(SailAdr), .Bytes(SailBytes), .WData(SailWData));

  logic        Defined, Taken, RdWrite, UsesRs1, UsesRs2, Load, Store;
  logic [31:0] NextPC, RdVal, MemAdr, StoreWord, Rs1Val, Rs2Val;
  logic [4:0]  Rd;
  logic [1:0]  MemSize;
  logic [3:0]  StoreStrb;

  assign Rs1Val = Instr[18:15] == 0 ? '0 : XIn[Instr[18:15]];
  assign Rs2Val = Instr[23:20] == 0 ? '0 : XIn[Instr[23:20]];
  rv32e_spec spec(.*);

  always_comb
    case (Instr[6:0])
      7'b0110111, 7'b0010111, 7'b1101111, 7'b1100111, 7'b1100011: Class = JUMP;
      7'b0010011: Class = Instr[13:12] == 2'b01 ? SHIFTIMM : IMM;
      7'b0110011: case (Instr[14:12])
                    3'b000:         Class = ADDSUB;
                    3'b010, 3'b011: Class = SLT;
                    3'b001, 3'b101: Class = SHIFT;
                    default:        Class = LOGIC;
                  endcase
      7'b0000011: Class = LOAD;
      7'b0100011: Class = STORE;
      7'b0001111: Class = FENCE;
      default:    Class = NONE;
    endcase

  always_comb
    for (int i = 0; i < 16; i++) XExp[i] = (RdWrite & Rd == i) ? RdVal : XIn[i];

  // the store as the bytes that Sail writes
  logic [31:0] SailStoreWord, StrbMask;
  logic [3:0]  SailStrb;
  assign SailStrb      = (SailBytes[0] ? 4'b0001 : SailBytes[1] ? 4'b0011 : 4'b1111) << SailAdr[1:0];
  assign SailStoreWord = SailWData << {SailAdr[1:0], 3'b000};
  assign StrbMask      = {{8{StoreStrb[3]}}, {8{StoreStrb[2]}}, {8{StoreStrb[1]}}, {8{StoreStrb[0]}}};

  // The only assumption.  rv32e_refine starts at an aligned PC, and Defined keeps it aligned.
  always_comb pc_aligned: assume (PC[1:0] == 2'b00);

  always_comb begin
    eq_class:   assert (~Defined | Class != NONE);          // the classes cover the specification
    eq_only:    assert (~Ok | Class == THIS);               // Sail retires a word only in its own class
    eq_defined: assert (Class != THIS | Ok == Defined);     // Sail retires exactly the words that are Defined
    if (Class == THIS & Defined) begin
      eq_pc:    assert (SailNextPC == NextPC);
      eq_mem:   assert (SailLoad == Load & SailStore == Store);
      if (Load | Store) begin
        eq_adr:   assert (SailAdr == MemAdr);
        eq_bytes: assert (SailBytes == (3'd1 << MemSize));
      end
      if (Store) begin
        eq_strb:  assert (SailStrb == StoreStrb);
        eq_wdata: assert (((SailStoreWord ^ StoreWord) & StrbMask) == '0);
      end
    end
    cov_ok:     cover (Ok & Defined);
    cov_undef:  cover (Class == THIS & ~Defined);
    if (THIS != STORE & THIS != FENCE) cov_reg: cover (Ok & XOut[1] != XIn[1]);
  end

  for (genvar i = 1; i < 16; i++) begin : regs
    always_comb eq_reg: assert (Class != THIS | ~Defined | XOut[i] == XExp[i]);
  end
endmodule
