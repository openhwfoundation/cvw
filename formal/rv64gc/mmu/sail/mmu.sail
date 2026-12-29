// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// The functions that the proofs of this directory export.  They only call the official ones, and translate codes to Sail's types.

function w_size(code : bits(3)) -> {1, 2, 4, 8, 64} =
  match code {
    0b000 => 1,
    0b001 => 2,
    0b010 => 4,
    0b011 => 8,
    _     => 64,
  }

function w_priv(code : bits(2)) -> Privilege =
  match code {
    0b00 => User,
    0b01 => Supervisor,
    0b11 => Machine,
    _    => { assert(false); Machine },
  }

function w_amo(code : bits(4)) -> amoop =
  match code {
    0b0000 => AMOSWAP,
    0b0001 => AMOADD,
    0b0010 => AMOXOR,
    0b0011 => AMOAND,
    0b0100 => AMOOR,
    0b0101 => AMOMIN,
    0b0110 => AMOMAX,
    0b0111 => AMOMINU,
    0b1000 => AMOMAXU,
    _      => { assert(false); AMOSWAP },
  }

// Kinds of access.  Neither aq and rl nor the kind of cache-block operation changes any check.
function w_access(kind : bits(4), op : bits(4)) -> MemoryAccessType(mem_payload) =
  match kind {
    0x0 => InstructionFetch(),
    0x1 => Load(Data),
    0x2 => Store(Data),
    0x3 => LoadReserved(false, false, Data),
    0x4 => StoreConditional(false, false, Data),
    0x5 => Atomic(w_amo(op), false, false, Data, Data),
    0x6 => CacheAccess(CB_manage(CBO_FLUSH)),
    0x7 => CacheAccess(CB_zero()),
    0x8 => Load(PageTableEntry),
    0x9 => Store(PageTableEntry),
    _   => { assert(false); InstructionFetch() },
  }

// 0 if there is no exception; otherwise 1 and its cause
function w_result(e : option(ExceptionType)) -> bits(8) =
  match e {
    None()  => 0x00,
    Some(e) => 0b1 @ sail_zero_extend(exceptionType_bits(e), 7),
  }

val wally_pmp : (bits(64), bits(3), bits(4), bits(4), bits(2)) -> bits(8)
function wally_pmp(addr, size, kind, op, priv) =
  w_result(pmpCheck(Physaddr(addr), w_size(size), w_access(kind, op), w_priv(priv)))

// One write to pmpcfg0 (sel 0x10), pmpcfg2 (0x12) or pmpaddr<sel>, and then a read of the same register
val wally_pmpcsr : (bits(5), bits(64), bool) -> bits(64)
function wally_pmpcsr(sel, value, write) =
  match sel {
    0b10000 => { if write then pmpWriteCfgReg(0, value); pmpReadCfgReg(0) },
    0b10010 => { if write then pmpWriteCfgReg(2, value); pmpReadCfgReg(2) },
    0b0 @ n : bits(4) => { if write then pmpWriteAddrReg(unsigned(n), value); pmpReadAddrReg(unsigned(n)) },
    _ => { assert(false); zeros() },
  }

// 00 is the memory type of the PMA, 01 is NC, 10 is IO
function w_pbmt(code : bits(2)) -> page_based_mem_type =
  match code {
    0b00 => PBMT_PMA,
    0b01 => PBMT_NC,
    0b10 => PBMT_IO,
    _    => { assert(false); PBMT_PMA },
  }

// The cause of a page fault for this access, then the result of pmaCheck with whether a region holds the access, and whether that is cacheable, read-idempotent and write-idempotent
val wally_pma : (bits(64), bits(3), bits(4), bits(4), bits(2)) -> bits(20)
function wally_pma(addr, size, kind, op, pbmt) = {
  let 'n = w_size(size);
  let access = w_access(kind, op);
  let reserved = kind == 0x3 | kind == 0x4 | kind == 0x5;
  let attributes : bits(4) = match matching_pma_region(pma_regions, Physaddr(addr), n) {
    None()    => 0b0000,
    Some(reg) => {
      let pma = override_PMA(reg.attributes, w_pbmt(pbmt));
      [bitone, bool_to_bit(pma.cacheable), bool_to_bit(pma.read_idempotent), bool_to_bit(pma.write_idempotent)]
    },
  };
  w_result(Some(translationException(access, PTW_No_Permission()))) @ attributes @ (match pmaCheck(Physaddr(addr), n, access, w_pbmt(pbmt), reserved) {
    Ok(_)  => 0x00,
    Err(e) => w_result(Some(e)),
  })
}

// translateAddr: the result as above, the memory type and the physical address
val wally_translate : (bits(64), bits(4), bits(4), bits(2)) -> bits(74)
function wally_translate(addr, kind, op, priv) = {
  w_reads = zeros();
  w_wrote = false;
  w_filled = false;
  match translateAddr(Virtaddr(addr), w_access(kind, op), w_priv(priv)) {
    Ok(Physaddr(paddr), pbmt, _) => 0x00 @ page_based_mem_type_backwards(pbmt) @ sail_zero_extend(paddr, 64),
    Err(e, _)                    => w_result(Some(e.trap)) @ 0b00 @ zeros(64),
  }
}
