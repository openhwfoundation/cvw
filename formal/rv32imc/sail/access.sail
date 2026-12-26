// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// The outcome of an instruction word that is a load or store, and of a fetch

function w_exception(ctx : ExceptionContext) -> unit = {
  w_cause = exceptionType_bits(ctx.trap);
  w_tval = ctx.excinfo;
}

// Returns whether the load or store retires
val wally_access : bits(32) -> bool
function wally_access(w) = {
  w_ram = false;
  match execute(encdec(w)) {
    Retire_Success() => true,
    Trap(_, ctx, _)  => { w_exception(ctx); false },
    _                => { assert(false); false },
  }
}

// Returns whether the fetch succeeds, the instruction, and whether it is a compressed one
register w_instr : bits(32)
register w_rvc   : bool
val wally_fetch : unit -> bool
function wally_fetch() = {
  w_rvc = false;
  match fetch() {
    F_Error(ctx) => { w_exception(ctx); false },
    F_RVC(h)     => { w_instr = zero_extend(h); w_rvc = true; true },
    F_Base(w)    => { w_instr = w; true },
    _            => { assert(false); false },
  }
}
