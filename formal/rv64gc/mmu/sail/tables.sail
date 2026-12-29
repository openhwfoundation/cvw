// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// The page tables that a walk sees: for each level an arbitrary entry, or a fault of the read, and a possible fault of the write.
// pmp_equiv.sv and pma_equiv.sv are about when these reads and writes fault.

register w_pte     : vector(5, bits(64))        // the entry that the read of this level returns
register w_error   : bits(5)                    // the read of this level faults
register w_wrerror : bool                       // the write faults

// What the walk did
register w_reads   : bits(5)                    // levels that it read
register w_address : vector(5, bits(64))        // and their addresses
register w_wrote   : bool
register w_wraddress : bits(64)
register w_wrdata  : bits(64)
register w_filled  : bool                       // an entry for the TLB
register w_fillpte : bits(64)
register w_filllevel : bits(3)

function w_read_pte(level : range(0, 4), Physaddr(address) : physaddr) -> MemoryOpResult(bits(64)) = {
  w_reads[level] = bitone;
  w_address[level] = sail_zero_extend(address, 64);
  if w_error[level] == bitone then Err(Physaddr(address), E_Load_Access_Fault()) else Ok(w_pte[level])
}

function w_write_pte(Physaddr(address) : physaddr, entry : bits(64)) -> MemoryOpResult(bool) = {
  w_wrote = true;
  w_wraddress = sail_zero_extend(address, 64);
  w_wrdata = entry;
  if w_wrerror then Err(Physaddr(address), E_SAMO_Access_Fault()) else Ok(true)
}

function w_fill(entry : bits(64), _ : physaddr, _ : page_based_mem_type, level : range(0, 4), _ : bool, _ : TranslationStage) -> unit = {
  w_filled = true;
  w_fillpte = entry;
  w_filllevel = to_bits(3, level);
}
