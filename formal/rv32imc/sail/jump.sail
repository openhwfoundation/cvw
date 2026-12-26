// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Decode and execute LUI, AUIPC, JAL, JALR or a branch, with the next PC that try_step sets for each size of instruction

val wally_jump : (bits(32), bool) -> bool
function wally_jump(w, compressed) = {
  nextPC = if compressed then PC + 2 else PC + 4;
  match execute(encdec(w)) {
    Retire_Success() => true,
    _                => false,
  }
}
