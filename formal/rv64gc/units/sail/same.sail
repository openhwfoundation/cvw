// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Compare the instruction that a 16-bit word h stands for with the 32-bit instruction w that the RTL made from it.  Trusted.
// This is for loads, stores, jumps and other instructions that Sail defines with ExecuteAs.  Equal instructions have equal effects.
// The result is 0 if the decoder does not accept h, 1 if both are the same instruction, and 2 if they are not.

mapping clause encdec = ILLEGAL(s) <-> s
function clause execute ILLEGAL(_) = Illegal_Instruction()
mapping clause encdec_compressed = C_ILLEGAL(s) <-> s
function clause execute C_ILLEGAL(_) = Illegal_Instruction()

function same_instruction(a : instruction, b : instruction) -> bool =
  match a {
    // the cases, from extract.py
    _ => false,
  }

val wally_step : (bits(16), bits(32)) -> bits(2)

function wally_step(h, w) =
  match execute(encdec_compressed(h)) {
    Illegal_Instruction() => 0b00,
    ExecuteAs(other)      => if same_instruction(other, encdec(w)) then 0b01 else 0b10,
    _                     => 0b10,
  }
