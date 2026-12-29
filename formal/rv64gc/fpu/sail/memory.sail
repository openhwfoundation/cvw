// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Loads and stores: the access succeeds, and mem has the bytes at its address.  Addresses and faults are the core's subject.  Trusted.
$include <result.sail>
val internal_error : forall ('a : Type). (string, int, string) -> 'a
function internal_error(_, _, _) = { assert(false); exit() }
let flen_bytes : int(8) = 8
mapping width_enc : word_width <-> bits(2) = { 1 <-> 0b00, 2 <-> 0b01, 4 <-> 0b10, 8 <-> 0b11 }
function float_load_store_width_supported(width : word_width) -> bool = width >= 2
enum any_data = { Data }
union access = { Load : any_data, Store : any_data }
val vmem_read : forall 'n, 'n in {1, 2, 4, 8}. (regidx, xlenbits, int('n), access, bool, bool, bool) -> result(bits(8 * 'n), ExecutionResult)
// The widths are written out: the SystemVerilog backend gives a slice of variable width the size of the whole value
function vmem_read(_r, _o, width, _a, _1, _2, _3) =
  if width == 1 then Ok(mem[7 .. 0] : bits(8))
  else if width == 2 then Ok(mem[15 .. 0] : bits(16))
  else if width == 4 then Ok(mem[31 .. 0] : bits(32))
  else Ok(mem)
val vmem_write : forall 'n, 'n in {1, 2, 4, 8}. (regidx, xlenbits, int('n), bits(8 * 'n), access, bool, bool, bool) -> result(bool, ExecutionResult)
function vmem_write(_r, _o, _width, data, _a, _1, _2, _3) = { st_we = true; st_val = zero_extend(data); Ok(true) }
