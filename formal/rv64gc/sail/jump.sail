// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Decode and execute JAL, JALR, a branch, a fence or a hint, with the next PC that try_step sets for each size of instruction.
// extract.py replaces the decoder by copies of its single clauses, tried in order.

function w_decode(bv : bits(32)) -> instruction = encdec(bv)

val wally_jump : (bits(32), bool) -> bool
function wally_jump(w, compressed) = {
  nextPC = if compressed then PC + 2 else PC + 4;
  match execute(w_decode(w)) {
    Retire_Success() => true,
    _                => false,
  }
}
