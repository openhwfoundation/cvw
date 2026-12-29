// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Stands in for sys/insts_begin.sail of sail-riscv, whose types name the whole privileged architecture.
// Trusted.  The declarations are those of the official file, without the outcomes that these instructions do not have.

scattered union instruction

union ExecutionResult = {
  Retire_Success                : unit,
  ExecuteAs                     : instruction,
  Illegal_Instruction           : unit,
  Trap                          : (Privilege, ExceptionContext, xlenbits),
  Ext_ControlAddr_Check_Failure : ext_control_addr_error,
}

let RETIRE_SUCCESS : ExecutionResult = Retire_Success()

val execute : instruction -> ExecutionResult
scattered function execute

val assembly : instruction <-> string
scattered mapping assembly

val encdec : instruction <-> bits(32)
scattered mapping encdec

union clause instruction = ILLEGAL : word
