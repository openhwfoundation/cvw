// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Decode and execute one 32-bit instruction.  The result is false if no clause of the class accepts the word.

mapping clause encdec = ILLEGAL(s) <-> s
function clause execute ILLEGAL(_) = Illegal_Instruction()

val wally_step : bits(32) -> bool

function wally_step(w) =
  match execute(encdec(w)) {
    Retire_Success() => true,
    _                => false,
  }
