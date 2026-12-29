// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Decode and execute one floating-point instruction.  True if it retires.

mapping clause encdec = ILLEGAL(s) <-> s
function clause execute ILLEGAL(_) = Illegal_Instruction()

val fp_step : bits(32) -> bool
function fp_step(w) = {
  rs1_idx = w[19 .. 15];
  rs2_idx = w[24 .. 20];
  fd_we   = false;
  fd_val  = zeros();
  xd_we   = false;
  xd_val  = zeros();
  accrued = zeros();
  st_we   = false;
  st_val  = zeros();
  match execute(encdec(w)) {
    Retire_Success() => true,
    _                => false,
  }
}
