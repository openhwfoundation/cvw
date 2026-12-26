// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// One fetch, load or store through the official fetch(), LOAD, STORE, PMA check and CLINT.  Trusted: the memory below.

// Memory is one arbitrary aligned word at w_base.  Reading elsewhere fails, so the proof shows that accesses stay in this word.
register w_base  : bits(32)
register w_data  : bits(32)
// What happened
register w_ram   : bool               // memory rather than the CLINT was accessed
register w_adr   : bits(32)
register w_write : bits(32)
register w_size : range(0, 4) = 0
register w_cause : exc_code
register w_tval  : xlenbits

function w_read_ram forall 'n, 0 < 'n <= max_mem_access . (Physaddr(addr) : physaddr, width : int('n)) -> bits(8 * 'n) = {
  w_ram = true;
  let offset = addr[31 .. 0] - w_base;
  assert(unsigned(addr) < 2 ^ 32 & unsigned(offset) + width <= 4);
  if      width == 1 then sail_zero_extend((w_data >> (offset[1 .. 0] @ 0b000))[7 .. 0], 8 * width)
  else if width == 2 then sail_zero_extend((w_data >> (offset[1 .. 0] @ 0b000))[15 .. 0], 8 * width)
  else { assert(width == 4); sail_zero_extend(w_data, 8 * width) }
}

function w_write_ram forall 'n, 0 < 'n <= max_mem_access . (Physaddr(addr) : physaddr, width : int('n), data : bits(8 * 'n)) -> bool = {
  assert(unsigned(addr) < 2 ^ 32 & width <= 4);
  w_ram = true;
  w_adr = addr[31 .. 0];
  w_size = width;
  w_write = sail_zero_extend(data, 32);
  true
}
