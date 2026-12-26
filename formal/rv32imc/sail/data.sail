// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Stand-in for every other legal instruction that is not in the export: arithmetic, jumps, M and FENCE.  jump_equiv.sv,
// arith_equiv.sv and ../units prove that these write only x1-x31 and nextPC, and retire.  What they write to x1-x31 is left out here.
register w_other : bool
register w_next  : xlenbits
union clause instruction = W_OTHER : bits(32)
mapping clause encdec = W_OTHER(w) <-> w when w_other
function clause execute W_OTHER(_) = { nextPC = w_next; RETIRE_SUCCESS }
union clause instruction = W_COTHER : bits(16)
mapping clause encdec_compressed = W_COTHER(h) <-> h when w_other
function clause execute W_COTHER(_) = ExecuteAs(W_OTHER(zeros()))

// Stand-ins for loads and stores.  They trap as an input says, or retire.  access_equiv.sv compares the outcome of the
// official loads and stores with the specification; this gives only the step after that outcome.
register w_misaligned : bool
register w_access     : bool
register w_data_adr   : xlenbits

// The guards are not trusted: decode_equiv.sv proves which words are illegal, and step_equiv.sv would fail if a guard disagreed
union clause instruction = W_DATA : (bits(17), bits(3), bits(5), bits(1))
mapping clause encdec = W_DATA(high, size, low, store) <-> high @ size @ low @ 0b0 @ store @ 0b00011
  when size[1 .. 0] != 0b11 & (size[2] == 0b0 | (store == 0b0 & size[1] == 0b0))
function clause execute W_DATA(_, _, _, store) =
  if w_misaligned then trap(exception_context(if store == 0b1 then E_SAMO_Addr_Align() else E_Load_Addr_Align(), w_data_adr))
  else if w_access then trap(exception_context(if store == 0b1 then E_SAMO_Access_Fault() else E_Load_Access_Fault(), w_data_adr))
  else RETIRE_SUCCESS

union clause instruction = W_CDATA : (bits(1), bits(11), bits(1))
mapping clause encdec_compressed = W_CDATA(store, other, stack) <-> store @ 0b10 @ other @ stack @ 0b0
  when store == 0b1 | stack == 0b0 | other[9 .. 5] != 0b00000   // C.LWSP needs rd != 0
function clause execute W_CDATA(store, _, _) = ExecuteAs(W_DATA(zeros(), 0b010, zeros(), store))
