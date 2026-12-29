// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// One 32-bit floating-point instruction other than a load or a store: the official decoder and execute.  False: it is illegal.

private function w_decode(bv : word) -> instruction = encdec(bv)

val wally_fp : bits(32) -> bool
function wally_fp(w) = {
  nextPC = PC + 4;
  w_sf_called = false;
  w_sf_name = zeros();
  w_sf_args = zeros();
  match execute(w_decode(w)) {
    Retire_Success()      => true,
    Illegal_Instruction() => false,
    _                     => { assert(false); false },
  }
}
