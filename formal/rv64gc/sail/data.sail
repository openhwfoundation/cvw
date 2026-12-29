// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Stand-ins for the legal instructions that are not in the export.  What they write to x1-x31 is left out here.
// decode_equiv.sv proves which words they are.  jump_equiv.sv, arith_equiv.sv and ../units prove that arithmetic, jumps, fences and
// hints retire and write only x1-x31 and nextPC; access_equiv.sv and atomic_equiv.sv prove how loads, stores and atomics end.
union clause instruction = W_OTHER : bits(32)
mapping clause encdec = W_OTHER(w) <-> w when w_other
// What fp_equiv.sv and fpaccess_equiv.sv show of a floating-point instruction: the official functions for the flags and for FS
function w_fp_end() -> unit = {
  if w_fp_arith then accrue_fflags(w_fp_flags);
  if w_fp_writes then dirty_fd_context_if_present();
}
function clause execute W_OTHER(_) = { w_fp_end(); nextPC = w_next; RETIRE_SUCCESS }
union clause instruction = W_COTHER : bits(16)
mapping clause encdec_compressed = W_COTHER(h) <-> h when w_other
function clause execute W_COTHER(_) = ExecuteAs(W_OTHER(zeros()))

union clause instruction = W_DATA : bits(32)
mapping clause encdec = W_DATA(w) <-> w when w_data
function clause execute W_DATA(_) =
  if w_access then trap(exception_context(if w_store then (if w_dpage then E_SAMO_Page_Fault() else E_SAMO_Access_Fault()) else if w_dpage then E_Load_Page_Fault() else E_Load_Access_Fault(), w_data_adr))
  else { w_fp_end(); RETIRE_SUCCESS }
union clause instruction = W_CDATA : bits(16)
mapping clause encdec_compressed = W_CDATA(h) <-> h when w_data
function clause execute W_CDATA(_) = ExecuteAs(W_DATA(zeros()))
