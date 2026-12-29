# Proof that the rv64gc specification matches Sail

<!-- SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1 -->

The core proof in `../coreall` compares the RTL with `rv64gc_spec.sv`, `rv64gc_priv.sv`, `rv64gc_fpspec.sv` and `pmp_model.sv`, which were written by hand.
This directory compares those files with the SystemVerilog that Sail exports from the official RISC-V model, configured by `config/rv64gc/act/sail.json`.
It says nothing about the RTL, except for `fdecode`.
The method is that of `../../rv32imc/sail`, whose README explains it.

## What is compared

Every check is combinational, so one query covers every instruction word, register value and CSR state that the assumptions allow.

| Part | What the assertions say |
|---|---|
| `config` | `sail.json` and `config.vh` have the same extensions, devices, memory regions and parameters, except for the differences listed below |
| `enabled` | `table.sail` equals Sail's `currentlyEnabled` for every extension in every state |
| `decode` | For every word, 16 or 32 bits, which one is legal and which instruction it is, the floating-point words with every `frm` and `FS` included |
| `fdecode` | The RTL's `fctrl.sv` calls exactly those floating-point words illegal that Sail does, for each `frm` and with `mstatus.FS` on or off |
| `reset` | Sail's `reset()` gives the state in which `../coreall` starts, and it satisfies the invariant of `step` |
| `jump` | JAL, JALR, branches, FENCE, FENCE.I, PAUSE, NTL: registers and next PC from any even PC |
| `arith` | Integer instructions in 40 classes: result, and no other state changes. For the units of `../units` it compares the choice of unit |
| `fp` | Floating-point instructions other than loads and stores: the registers that `fpdec` says are read and written, where the result goes, that all other registers keep their values, `fflags`, `FS`, and that a reserved dynamic `frm` is illegal. What the arithmetic computes is not compared; see below |
| `fpaccess` | FLH, FLW, FLD, FSH, FSW, FSD: like `access`, with NaN boxing, and `FS` dirty after a load |
| `pmp` | `pmp_model.sv` gives the answer of the official `pmpCheck` for every configuration, address, size, kind of access and privilege, and that is one answer for each 64-byte block |
| `fetch` | The instruction that is fetched, access faults and page faults of either half, and the address in `mtval`, with translation on or off |
| `access` | Loads and stores of all widths and alignments, also in two pages: register, bytes written, faults, their order, and the address in `mtval` |
| `atomic` | LR, SC and AMOs: register, bytes written, faults, and the reservation |
| `cbo` | CBO.ZERO, CLEAN, FLUSH and INVAL: which are allowed, faults, and the block that is cleared |
| `prefetch` | Prefetches change nothing and never trap |
| `chain` | Which of the 4096 CSR addresses exist and may be read or written, with `is_CSR_accessible` in one piece |
| `step` | One call of `try_step`: every CSR read and write, the choice and priority of traps and interrupts, delegation, cause, `tval`, `epc`, target, privilege, ECALL, EBREAK, MRET, SRET, WFI, SFENCE.VMA and Svinval, counters, Sstc, `menvcfg` and `senvcfg`, and the reservation. It also proves the invariant that joins the steps into a run |

## Running it

```bash
./check.sh <sail-riscv 0.17.1 checkout> <output directory> [jobs]
```

The tools are those of `../../README.md`. `ONLY="jump step"` runs some parts, `SPEC=<directory>` takes another version of the specification than `../coreall`, and
`MUTANTS=1` also checks that changes to the specification are caught. `check.sh` follows the contract in `../../README.md`: `--steps` prints the names
of all results, and a run fails if one of them is missing, comes twice, or is not in the list. A part has three: the proof, the covers, and the certificate.
At its end the run prints a line `ONE SOLVER` for each assertion that has no certificate, and so rests on Bitwuzla only. Such an assertion makes the certificate step fail.

`SECOND=1` is another run, with steps of its own: Yices proves the assertions of the eight large parts again. An assertion that takes longer than `SECOND_LIMIT` seconds, 3600 by default, makes its step fail as unfinished.

### Certificates

`enabled`, `decode`, `fdecode`, `jump`, `arith`, `pmp` and `chain` have one certificate for the whole part. The other parts are too large for that, because Sail computes the size
and the offsets of an access as 128-bit integers. They get one for each assertion:

1. `bound.py` replaces each wide multiplication, division, remainder and shift by a small one, which gives any value at all if an operand is not small. The new circuit can do whatever the old one can, so what holds in it holds in the old one.
   Each different cell has an assertion that the new one gives the result of the old one if "any value" is that result, and these assertions have certificates too.
2. `check_bound.py` compares the new circuit with the old one, and uses nothing of `bound.py`: Yosys reads both, all other cells are the same, and each new cell reads the right wires and gives the old value or a free one on 400 inputs.
3. Yosys turns the circuit into gates. `step` is done in five groups of assertions, for lack of memory. `eq_all` follows from the assertions about its fields, for any two states.
4. `certificates.py` writes one CNF for each assertion, with all assumptions. CaDiCaL proves it, and `cake_lpr` checks the proof.

## Assumptions

| Where | Assumption | Who proves it |
|---|---|---|
| all | `misa` has its reset value, `mstatus.SXL` = `UXL` = 2, the privilege is M, S or U, MPP is not 2, absent fields of `menvcfg`, `senvcfg` and `mseccfg` are 0, and `mstatus.SD`, which Sail stores, agrees with FS | `reset` for the first state, `step` for every next one (`inv_out`, `inv_spec`) |
| `fetch`, `access`, `atomic`, `cbo` | The page tables give one answer for each of the two 64-byte blocks of an access: an address with the same low 12 bits, a page fault, or an access fault. Sail and the specification get the same answer | `../mmu/walk_equiv.sv`: `walk_spec.sv` is Sail's `translateAddr`, and its answer has this form. `../coreall` has to show that its `FetchT1`, `FetchT2`, `DataT1` and `DataT2` are answers of `walk_spec` |
| `access`, `atomic`, `cbo` | If both blocks are in one page, both get the answer of that page (`one_page`) | `walk_spec` uses only bits 63:12 of the address, so it holds while the page tables stay as they are. If they change without SFENCE.VMA, the two answers can differ. That case is not compared; see the next table |
| all with memory | The page of each access has the memory type PMA. `menvcfg.PBMTE` is free (`cov_pbmte`), and `step` allows a write that sets it | Nobody proves it. `../coreall` ends its run at a lookup that finds a page with another type (`TypeLost`), so it claims nothing from there on |
| all | The PC is even | `step` |
| `decode`, `fdecode` | `vtype.vsew` is not reserved | `reset`. Only vector instructions write it, and `decode` proves that none is legal |
| `access`, `atomic`, `cbo`, `prefetch` | The word has the opcode of the part, and was fetched | It selects the case: `decode` and `fetch` have the others |
| `fetch`, `access`, `atomic`, `cbo` | The two PMP answers are those for the two 64-byte blocks of the access and for its privilege, and W is never without R | `pmp` |
| `pmp` | The entries have legal values: no W without R, no NA4, reserved bits 0 | `step` proves that every write keeps them so |
| `atomic` | A reservation is a doubleword of the RAM | `res_ram` in the same proof, for LR; nothing else makes one |
| `cbo` | `CBIE` is not the reserved value 2 | `step` |
| `fetch`, `access` | The hart is number 0, and the host interface of the simulator is off | `reset`; no instruction can change them |
| `step` | The fetch and the data access end as the specification says, and other instructions retire with its next PC | `fetch`, `access`, `atomic`, `cbo`, `arith`, `jump`, `prefetch` |
| `step` | A legal floating-point instruction raises arbitrary flags, none for a load or store, and makes `FS` dirty if `fpdec` says that it writes an f register. Without `rv64gc_fpspec.sv`: such an instruction comes only with `FS` = 0 | `fp` and `fpaccess`. Without that file the specification ends its run there |
| `fp` | The specification's inputs FpResult, FpIntVal and FpFlags are what a second run of Sail gives, with the same instruction, `frm` and values of the registers that `fpdec` says are read. All else in that run is arbitrary | It is the definition of F, so nothing has to show it here. That the FPU computes F is for `../fpu`: the arithmetic, the check that an operand is NaN-boxed, and the NaN boxing of the result |
| `fp` | A function of SoftFloat gives the same results in both runs | `sf_args`, `no_call` and the assertions of the export, proved without this assumption (`calls.log`): each run calls at most one, both call the same one, and with the same arguments |
| `chain` | The privilege that is passed to `is_CSR_accessible` is the current one | Every caller in the official model passes `cur_privilege` |
| `step` | A waiting hart holds a WFI | `wait_out` in the same proof |

A compressed instruction is compared through its expansion by the RTL's `decompress.sv`; `../units` proves that the expansion does the same as Sail's own.

## What you have to trust

Everything that `../../rv32imc/sail/README.md` lists, and:

1. **`exceptions.py`.** Sail 0.20.3 loses some exceptions in the SystemVerilog that it writes. The script gives each module the OR of all of them, which can only make a proof fail.
   It also repairs two errors that give wrong values: an output taken from the middle of the function instead of its end, and a wrong vector length after an assignment to part of a vector. For these the repair has to be right; the proofs failed without it.
   A fourth error, a wrong condition for the last case of a `match` after two nested patterns, is avoided in `extract.py` by a `match` inside a `match`. The option `paths` of the script adds assertions that the
   conditions of joining paths exclude each other, which finds errors of that kind.
2. **The hand-written Sail**: `table.sail` (proved by `enabled`), `inputs.sail`, `data.sail`, `step.sail`, `top.sail`, `jump.sail`, `access.sail`, `fetch.sail`, `fp.sail` with the stand-in for the functions of SoftFloat, which `extract.py` writes, and `memory.sail`, in which memory is two arbitrary doublewords, the page tables and the PMP two answers each, and the reservation what Sail's C++ emulator keeps. That CBO.ZERO writes zeros is read from the official text by `extract.py`, because the export cannot hold 512 bits.
3. **The changes to the official text in `extract.py` and `decode.py`.** Their headers list every one. What they drop fails an assertion if it is reached.
4. **The two calls of `access`.** Sail divides an access to two pages with a loop of two steps. The export holds one step, chosen by an input, and `access_equiv.sv` joins two calls:
   the second starts from the same registers and gets the data of the first. Two steps in one export were too large.
5. **`certificates.py` and Yosys** for the eight large parts: that the gates do what the circuit does, that each CNF says what the assertion says, and that no assertion is lost. `check.sh` compares the names of the assertions with those that have a certificate.
6. **Bitwuzla alone** for the assertions that a run lists as `ONE SOLVER`. There is none now. The covers need no second solver to be sound: an error there could only hide that a proof is empty.

## Where Wally and Sail make different choices

These are the only differences. All are legal.

| Case | Specification | Sail | Why both are legal |
|---|---|---|---|
| `mtvec`, `stvec` written with mode 2 or 3 | Mode becomes 0 or 1 | Keeps the old mode | WARL: any legal value |
| `mcause`, `scause` written with an unsupported code | Bits 62:5 become 0 | Keeps the old value | WLRL: only supported codes are guaranteed |
| `mhpmevent` | 64 bits | 56 bits | WARL; the events are the platform's choice |
| `mip.STIP` while `menvcfg.STCE` = 1 | A write does not change the stored bit | It does, which shows once STCE is 0 again | With STCE the bit is read-only and comes from `stimecmp`; the ISA does not say what remains |
| `pmpcfg` written with W = 1, R = 0 | Clears W | Clears W and X | The combination is reserved, and the fields are WARL |
| `pmpcfg` written with NA4 | Keeps the old A | A becomes OFF | NA4 is not selectable with this grain; WARL |
| WFI in user mode | May wait for a limited time, then traps | Traps at once | "Implementation-specific, bounded time limit", which may be 0 |
| Reservation lost at a trap | `LoseResv`: a trap may end it | Keeps it | An SC may always fail |
| An access that leaves the RAM or the boot ROM at its end | `tval` has the first address outside | `tval` has the first address of the access | The ISA asks for the portion that faulted. Sail checks a memory region for the whole access |
| A store to two pages, and the second one faults | Writes nothing | Writes the part in the first page | Supervisor chapter, Sv32: "a portion of a misaligned store that passes the exception check may become visible, even if another portion fails the exception check" |
| A load or store that crosses a 64-byte line inside one page | Translates each line for itself, so after a change of the page table without SFENCE.VMA the two answers can differ | Translates the page once | Supervisor chapter, SFENCE.VMA: "an implementation may use any translation for an address that was valid at any time since the most recent SFENCE.VMA that subsumes that address". RVWMO: a misaligned access "may be decomposed into a set of component memory operations of any granularity". The assumption `one_page` leaves this case out |
| An access to two pages, and one of them holds peripherals | Access fault | Makes two accesses, and faults only if a device refuses its part | Physical memory attributes are the platform's |
| CBO.CLEAN, FLUSH, INVAL of peripherals and of the boot ROM | Access fault | Does nothing | Physical memory attributes are the platform's |
| Peripherals, 0x02000000-0x11FFFFFF | See below | See below | As above |
| Boot ROM, 0x1000-0x1FFF | Executable | Readable, not executable | As above |

### The memory map, and two effects of `sail.json`

Both take the same accesses to 0x80000000-0x87FFFFFF, and both refuse everything outside the ranges in the table.
Wally faults where no device is, or the device does not take the size; Sail's whole IO region takes every aligned access, except in its own two devices:

- **The CLINT has 0xC0000 bytes in `sail.json` and 0x10000 in `config.vh`.** Sail refuses every address in 0x02000000-0x020BFFFF that is not `msip`, `mtimecmp` or `mtime` in a size it knows.
  Wally's CLINT takes every aligned access to 0x02000000-0x0200FFFF, and Wally refuses 0x02010000-0x020BFFFF.
- **An interrupt generator at 0x0C000000, inside Wally's PLIC.** Sail takes only words at offsets 0 and 4 there, refuses a store to offset 4 with a reserved bit, and refuses 0x0C000008-0x0C00001F. Wally takes these as PLIC registers.

A test that touches these addresses can end differently on the two. `access_equiv.sv` states exactly which accesses each one takes (`sail_map`, `wally_map`).

## Not covered

- The walk of the page tables, and the A and D bits that it writes: `../mmu` compares them with Sail. Pages with a memory type other than PMA: `../coreall` ends its run at the first lookup of one (`TypeLost`)
- What a floating-point instruction computes, and with that which flags it raises and the NaN boxing of its operands and result
- The values that peripheral registers return, and what `mhpmcounter3`-`31` count
- When the core takes an interrupt: Sail takes it at once, and `../coreall` states when the core may
