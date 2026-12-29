// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Decode and execute one 16-bit word h, or the 32-bit instruction w that the RTL made from it.  Trusted.
// The result is 0 for a word that the decoder does not accept, 1 for an instruction that retires, and 2 for anything else.

mapping clause encdec = ILLEGAL(s) <-> s
function clause execute ILLEGAL(_) = Illegal_Instruction()
mapping clause encdec_compressed = C_ILLEGAL(s) <-> s
function clause execute C_ILLEGAL(_) = Illegal_Instruction()

val wally_step : (bool, bits(16), bits(32)) -> bits(2)

function wally_step(compressed, h, w) = {
  let first : ExecutionResult = if compressed then execute(encdec_compressed(h)) else execute(encdec(w));
  let result : ExecutionResult = match first {
    ExecuteAs(other) => execute(other),
    _                => first,
  };
  match result {
    Illegal_Instruction() => 0b00,
    Retire_Success()      => 0b01,
    _                     => 0b10,
  }
}
