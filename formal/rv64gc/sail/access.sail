// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// The outcome of an instruction word that accesses memory, and of a fetch

function w_exception(ctx : ExceptionContext) -> unit = {
  w_cause = exceptionType_bits(ctx.trap);
  w_tval = ctx.excinfo;
}

function w_start() -> unit = {
  w_ram = false;
  w_zero = false;
  w_mask = zeros();
  w_write = zeros();
}

private function w_decode(bv : word) -> instruction = encdec(bv)

// Whether the instruction retires.  Otherwise it is illegal, with cause 2, or ends in an exception.
val wally_access : bits(32) -> bool
function wally_access(w) = {
  w_start();
  match execute(w_decode(w)) {
    Retire_Success()      => true,
    Trap(_, ctx, _)       => { w_exception(ctx); false },
    Illegal_Instruction() => { w_exception(exception_context(E_Illegal_Instr(), zeros())); false },
    _                     => { assert(false); false },
  }
}
val wally_atomic : bits(32) -> bool
function wally_atomic(w) = wally_access(w)
val wally_cbo : bits(32) -> bool
function wally_cbo(w) = wally_access(w)
val wally_prefetch : bits(32) -> bool
function wally_prefetch(w) = wally_access(w)
val wally_fpaccess : bits(32) -> bool
function wally_fpaccess(w) = wally_access(w)
