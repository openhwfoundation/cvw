// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Whether the fetch succeeds, the instruction, and whether it is a compressed one
register w_instr : bits(32)
register w_rvc   : bool

val wally_fetch : unit -> bool
function wally_fetch() = {
  w_ram = false;
  w_rvc = false;
  match fetch() {
    F_Error(ctx) => { w_cause = exceptionType_bits(ctx.trap); w_tval = ctx.excinfo; false },
    F_RVC(h)     => { w_instr = zero_extend(h); w_rvc = true; true },
    F_Base(w)    => { w_instr = w; true },
    _            => { assert(false); false },
  }
}
