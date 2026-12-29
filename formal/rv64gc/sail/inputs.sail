// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Inputs of the step: how other instructions end.  Other proofs of this directory compare these ends with the official text.

register w_other      : bool        // the word is another legal instruction, which only retires here
register w_next       : xlenbits    // and the program continues at this address
register w_data       : bool        // the word is a load, a store or an atomic instruction
register w_store      : bool        // its faults are those of a store
register w_access     : bool        // it, or a cache-block operation, ends in an access fault
register w_dpage      : bool        // or in a page fault instead
register w_data_adr   : xlenbits    // at this address
register w_discard    : bool        // a cache-block operation is an invalidate without a flush
register w_fp_flags   : bits(5)     // a floating-point instruction raises these flags
register w_fp_arith   : bool        // it is not a load or a store
register w_fp_writes  : bool        // it writes an f register

function w_cbo_end() -> ExecutionResult =
  if w_access then trap(exception_context(if w_dpage then E_SAMO_Page_Fault() else E_SAMO_Access_Fault(), w_data_adr)) else RETIRE_SUCCESS
