// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Decode and execute one instruction, as the Sail step function does when there are no traps or interrupts.
// Trusted, with ../../../rv32e/sail/begin.sail.  compressed selects the official 16-bit decoder; otherwise w is a
// 32-bit instruction that the RTL made from a 16-bit one, so the next instruction is 2 bytes on in both cases.

mapping clause encdec = ILLEGAL(s) <-> s
function clause execute ILLEGAL(_) = Illegal_Instruction()
mapping clause encdec_compressed = C_ILLEGAL(s) <-> s
function clause execute C_ILLEGAL(_) = Illegal_Instruction()

register trap_value : xlenbits

val wally_step : (bool, bits(32)) -> bits(3)

function wally_step(compressed, w) = {
  mem_load   = false;
  mem_store  = false;
  trap_value = zeros();
  nextPC     = PC + 2;
  let first : ExecutionResult = if compressed then execute(encdec_compressed(w[15 .. 0])) else execute(encdec(w));
  let result : ExecutionResult = match first {
    ExecuteAs(other) => execute(other),
    _                => first,
  };
  match result {
    Illegal_Instruction() => 0b000,
    Retire_Success()      => 0b001,
    Trap(_, exc, _)       => {
      trap_value = exc.excinfo;
      match exc.trap {
        E_Breakpoint(Brk_Software) => 0b010,
        E_Load_Addr_Align()        => 0b011,
        E_SAMO_Addr_Align()        => 0b100,
        _                          => 0b111,
      }
    },
    _                     => 0b111,
  }
}
