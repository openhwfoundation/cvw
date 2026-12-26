// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Decode and execute one instruction word, as the Sail step function does when there are no traps or interrupts.

mapping clause encdec = ILLEGAL(s) <-> s
function clause execute ILLEGAL(_) = Illegal_Instruction()

val wally_step : bits(32) -> bool

function wally_step(w) = {
  mem_load  = false;
  mem_store = false;
  nextPC    = PC + 4;
  match execute(encdec(w)) {
    Retire_Success() => true,
    _                => false,
  }
}
