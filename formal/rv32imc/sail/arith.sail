// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Decode and execute an integer or M instruction or FENCE, with the next PC that try_step sets for each size of instruction.
// extract.py replaces the decoder by copies of its single clauses, tried in order.

val wally_arith : (bits(32), bool) -> bool
function wally_arith(w, compressed) = {
  nextPC = if compressed then PC + 2 else PC + 4;
  match execute(encdec(w)) {
    Retire_Success() => true,
    _                => false,
  }
}
