// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Stand-ins below the official fetch(), loads, stores, atomics and cache-block operations.  Trusted, with extract.py.

// Memory is two arbitrary doublewords, at w_base and at w_base2.  Reading elsewhere fails, so the proof shows that accesses stay in them.
register w_base  : bits(64)
register w_base2 : bits(64)           // the next one, or the first one of another page
register w_mem   : bits(128)
// What happened
register w_ram   : bool               // memory rather than the CLINT or the interrupt generator was accessed
register w_mask  : bits(16)           // the bytes of the two doublewords that were written
register w_write : bits(128)
register w_zero  : bool               // the 64 bytes at w_adr were cleared
register w_adr   : bits(64)
register w_cause : exc_code
register w_tval  : xlenbits

// Where the first byte is in the two doublewords.  Only bytes that follow each other in memory may be accessed together.
function w_place(addr : bits(64), width : int) -> bits(4) = {
  let first = (addr & ~(zero_extend(0x7))) == w_base;
  assert(first | (addr & ~(zero_extend(0x7))) == w_base2);
  assert(width > 0 & unsigned(addr[2 .. 0]) + width <= 8 | (first & unsigned(addr[2 .. 0]) + width <= 16 & w_base2 == w_base + 8));
  (if first then 0b0 else 0b1) @ addr[2 .. 0]
}

function w_read_ram forall 'n, 0 < 'n <= max_mem_access . (Physaddr(addr) : physaddr, width : int('n)) -> bits(8 * 'n) = {
  w_ram = true;
  let data : bits(64) = truncate(w_mem >> (w_place(sail_zero_extend(addr, 64), width) @ 0b000), 64);
  if      width == 1 then sail_zero_extend(data[7 .. 0], 8 * width)
  else if width == 2 then sail_zero_extend(data[15 .. 0], 8 * width)
  else if width == 3 then sail_zero_extend(data[23 .. 0], 8 * width)      // odd widths: a part of an access that is divided at a page
  else if width == 4 then sail_zero_extend(data[31 .. 0], 8 * width)
  else if width == 5 then sail_zero_extend(data[39 .. 0], 8 * width)
  else if width == 6 then sail_zero_extend(data[47 .. 0], 8 * width)
  else if width == 7 then sail_zero_extend(data[55 .. 0], 8 * width)
  else { assert(width == 8); sail_zero_extend(data, 8 * width) }
}

function w_write_ram forall 'n, 0 < 'n <= max_mem_access . (Physaddr(addr) : physaddr, width : int('n), data : bits(8 * 'n)) -> bool = {
  w_ram = true;
  assert(width <= 8);
  let place = w_place(sail_zero_extend(addr, 64), width);
  let bytes : bits(16) = (if width == 1 then 0x0001 else if width == 2 then 0x0003 else if width == 3 then 0x0007 else if width == 4 then 0x000F
    else if width == 5 then 0x001F else if width == 6 then 0x003F else if width == 7 then 0x007F else 0x00FF) << place;
  let value : bits(128) = sail_zero_extend(data, 128) << (place @ 0b000);
  assert((w_mask & bytes) == zeros());          // no byte is written twice
  w_mask = w_mask | bytes;
  w_write = w_write | value;                    // only the bytes of the mask count, and the others of value are 0
  true
}

// CBO.ZERO.  The data has 512 bits, but the export keeps only 128 of a vector of variable length, so it cannot be compared here.
// extract.py checks that the official clause writes zeros().
function w_clear forall 'n, 0 < 'n <= max_mem_access . (Physaddr(addr) : physaddr, width : int('n), data : bits(8 * 'n)) -> bool = {
  assert(width == 64 & not(w_zero));
  w_ram = true;
  w_zero = true;
  w_adr = addr;
  true
}

// An access that is divided at a page: the call makes the second part, with the data of the first
register w_second : bool
register w_part   : bits(64)
register w_more   : bool              // there is a second part

// The PMP: one answer {X, W, R} for each of two 64-byte blocks.  pmp_equiv.sv proves that the official pmpCheck has such answers.
register w_line1 : bits(50)
register w_perm1 : bits(3)
register w_line2 : bits(50)
register w_perm2 : bits(3)
register w_priv  : Privilege          // the privilege of the access that the specification gives
register w_any   : bool               // an answer for an access that is not in one block; the result must not depend on it

// The page tables: one answer for each of two 64-byte blocks of virtual addresses, in w_line1 and w_line2 or a fault.
// ../mmu/walk_equiv.sv proves that the official walk returns an address or one of these faults.
register w_vline1 : bits(58)
register w_vline2 : bits(58)
register w_fault1 : bits(2)           // {page fault, access fault of the walk}
register w_fault2 : bits(2)

// The reservation, as c_emulator/riscv_model_impl.cpp has it, with the configured set of 8 bytes
register w_res_valid : bool
register w_res       : bits(64)
