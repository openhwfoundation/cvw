// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Stands in for the parts of sail-riscv around the floating-point instructions: registers, CSRs and extension checks.
// Trusted, with registers.sail and step.sail.

type xlen : Int = 64
type flen : Int = 64
let xlen : int(64) = 64
let flen : int(64) = 64
type xlenbits = bits(xlen)
type flenbits = bits(flen)

newtype regidx = Regidx : bits(5)
newtype fregidx = Fregidx : bits(5)
mapping encdec_reg : regidx <-> bits(5) = { Regidx(r) <-> r }
mapping encdec_freg : fregidx <-> bits(5) = { Fregidx(r) <-> r }

// rv64gc has F, D, Zfh and Zfa.  Other extensions are not asked about by the clauses that extract.py keeps.
enum extension = { Ext_F, Ext_D, Ext_Zfh, Ext_Zfhmin, Ext_Zfa, Ext_Zvfh, Ext_Zfbfmin }
function currentlyEnabled(_e : extension) -> bool = true
function hartSupports(_e : extension) -> bool = true
function haveSingleFPU() -> bool = true
function haveDoubleFPU() -> bool = true
function haveHalfFPU() -> bool = true
// Only Zdinx on RV32 has reserved odd registers
val validDoubleRegs : forall 'n, 'n > 0. vector('n, fregidx) -> bool
function validDoubleRegs(_regs) = true

union ExecutionResult = { Retire_Success : unit, Illegal_Instruction : unit }
let RETIRE_SUCCESS : ExecutionResult = Retire_Success()

// The operands, one for each source register field, and the bytes that a load reads.  These are inputs.
register frs1 : flenbits
register frs2 : flenbits
register xrs1 : xlenbits
register mem  : bits(64)
register rs1_idx : bits(5)
register rs2_idx : bits(5)

// What the instruction did.  These are outputs.
register fd_we    : bool
register fd_val   : flenbits
register xd_we    : bool
register xd_val   : xlenbits
register accrued  : bits(5)
register st_we    : bool
register st_val   : bits(64)

// Loads and stores name their width
type word_width = {1, 2, 4, 8}

scattered union instruction
val execute : instruction -> ExecutionResult
scattered function execute
val encdec : instruction <-> bits(32)
scattered mapping encdec
union clause instruction = ILLEGAL : bits(32)
