// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Stands in for the sys module of sail-riscv, which models hardware that rv32e does not have.
// Trusted: this file is the only hand-written part of the Sail side, with step.sail.

scattered union instruction

// Outcomes that the RV32E instructions can produce
union ExecutionResult = {
  Retire_Success                : unit,
  Illegal_Instruction           : unit,
  Trap                          : (Privilege, ExceptionContext, xlenbits),
  Ext_ControlAddr_Check_Failure : ext_control_addr_error,
}

let RETIRE_SUCCESS : ExecutionResult = Retire_Success()

function trap(exc : ExceptionContext) -> ExecutionResult = Trap(Machine, exc, PC)

val execute : instruction -> ExecutionResult
scattered function execute

val assembly : instruction <-> string
scattered mapping assembly

val encdec : instruction <-> bits(32)
scattered mapping encdec

union clause instruction = ILLEGAL : word

// Memory: one aligned access.  The aligned word at the address is an input; the access is recorded for the caller.
register mem_rword : bits(32)
register mem_load  : bool
register mem_store : bool
register mem_adr   : xlenbits
register mem_bytes : bits(3)
register mem_wdata : bits(32)

val vmem_read : forall 'width, is_mem_width('width).
  (regidx, xlenbits, int('width), MemoryAccessType(mem_payload), bool, bool, bool)
  -> result(bits(8 * 'width), ExecutionResult)

function vmem_read(rs, offset, width, _access, _aq, _rl, _res) = {
  let adr = X(rs) + offset;
  mem_load = true;
  mem_adr  = adr;
  match width {
    1 => {
      mem_bytes = 0b001;
      match adr[1 .. 0] {
        0b00 => Ok(mem_rword[7 .. 0]),
        0b01 => Ok(mem_rword[15 .. 8]),
        0b10 => Ok(mem_rword[23 .. 16]),
        0b11 => Ok(mem_rword[31 .. 24]),
      }
    },
    2 => {
      mem_bytes = 0b010;
      match adr[1 .. 0] {
        0b00 => Ok(mem_rword[15 .. 0]),
        0b10 => Ok(mem_rword[31 .. 16]),
        _    => Err(trap(exception_context(E_Load_Addr_Align(), adr))),
      }
    },
    4 => {
      mem_bytes = 0b100;
      match adr[1 .. 0] {
        0b00 => Ok(mem_rword),
        _    => Err(trap(exception_context(E_Load_Addr_Align(), adr))),
      }
    },
    _ => Err(Illegal_Instruction()),
  }
}

val vmem_write : forall 'width, is_mem_width('width).
  (regidx, xlenbits, int('width), bits(8 * 'width), MemoryAccessType(mem_payload), bool, bool, bool)
  -> result(bool, ExecutionResult)

function vmem_write(rs, offset, width, data, _access, _aq, _rl, _res) = {
  let adr = X(rs) + offset;
  mem_store = true;
  mem_adr   = adr;
  match width {
    1 => { mem_bytes = 0b001; mem_wdata = zero_extend(data); Ok(true) },
    2 => {
      mem_bytes = 0b010;
      mem_wdata = zero_extend(data);
      if adr[0] == bitzero then Ok(true) else Err(trap(exception_context(E_SAMO_Addr_Align(), adr)))
    },
    4 => {
      mem_bytes = 0b100;
      mem_wdata = data;
      if adr[1 .. 0] == 0b00 then Ok(true) else Err(trap(exception_context(E_SAMO_Addr_Align(), adr)))
    },
    _ => Err(Illegal_Instruction()),
  }
}
