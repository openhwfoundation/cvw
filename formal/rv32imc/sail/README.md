# Proof that the rv32imc privileged specification matches Sail

The core proof in `../core` compares the RTL with `rv32imc_spec.sv` and `rv32imc_priv.sv`.
Those files were transcribed by hand from the official Sail RISC-V model.
This directory proves them equal to the SystemVerilog that Sail exports from the model itself, configured by `config/rv32imc/act/sail.json`.
It says nothing about the RTL directly; `../README.md` says what it proves together with `../core` and `../units`.

The transcription was found to be right in every part compared here.

## What is proved

Every check is combinational, so one solver query covers every instruction word, register value and CSR state that the assumptions below allow.

| Part | What the assertions say |
|---|---|
| `decode` | For all 2^32 words, the specification calls a word illegal exactly when no clause of Sail's decoder accepts it. The multiply, divide, remainder, CSR, load and store classes agree. No clause of an extension that `extract.py` leaves out ever matches. |
| `jump` | LUI, AUIPC, JAL, JALR and the branches, from any even PC and to targets at 2 mod 4 |
| `arith` | The integer instructions and FENCE, with all of x1–x31. For these and for multiply, divide and remainder, that the next PC is right and that no CSR or other state changes |
| `muldiv` | The specification picks the right half of the product, the quotient or the remainder. This compares it with `../units/mdu_result.sv`, not with Sail; `../units` links that file to Sail. |
| `step` | One call of Sail's `try_step`: which CSRs exist, access rights, the value read and the value written for every CSR, `minstret` and `mcountinhibit`; cause, `mtval`, `mepc`, target and privilege of every trap; ECALL, EBREAK, MRET; which interrupt is taken; WFI waiting, waking and timing out. This holds for every instruction. |
| `reset` | After Sail's `reset()`, the state is the one that `../core` starts from: machine mode, and 0 in x1–x31 and the CSRs. It satisfies the invariant that `step` needs. `step` proves that every step keeps it, also where Wally and Sail make different legal choices. |
| `access` | Loads and stores: register result, store address, byte strobes and data, misaligned addresses, access faults and the memory map |
| `fetch` | Instruction fetch from any even address, compressed or not, and the address that a fetch fault reports |
| `chain` | Which of the 4096 CSR addresses exist, with Sail's `is_CSR_accessible` in one piece |
| `enabled` | `table.sail` equals Sail's `currentlyEnabled` for every extension in every state |

## Running it

`../check.sh` runs this part with the others. To run it alone, with the tools of `../../install-tools.sh` on `PATH`:

```bash
./check.sh <sail-riscv 0.17.1 checkout>/model <output directory>
```

It prints PASS or FAIL for each proof and its covers, and CHECKED for a certificate that `cake_lpr` accepted, and exits 0 only if all pass.
`ONLY="jump step"` runs some parts, and `MUTANTS=1` also checks that changes to the specification are caught.

Times on a shared 16-core machine (2026-12-26), one part at a time, with the certificates. `step` needs about 8 GB.

| Part | Sail's export | Everything |
|---|---|---|
| `decode` | 2.2 min | 2.6 min |
| `enabled` | 1 min | 1.5 min |
| `jump` | 1 min | 1.2 min |
| `arith` | 1 min | 3.8 min |
| `muldiv` | none | 5 s |
| `reset` | none | 2.2 min |
| `step` | 1.3 min | 24 min |
| `access` | 2.4 min | 6.3 min |
| `fetch` | 2.1 min | 2.9 min |
| `chain` | 1.9 min | 2.3 min |

## How it works

- `extract.py` and `decode.py` copy the model and make it small enough to export. Their headers list every change.
- `wrap.py` repairs the SystemVerilog that Sail writes. Its header lists every change.
- `*_equiv.sv` hold the theorems.
- Bitwuzla proves each one, with a task of `sail.sby` for each part. Then CaDiCaL solves it again, and the verified checker `cake_lpr` checks CaDiCaL's proof. The designs have no state, so one formula is the whole theorem.
- In `arith`, the results of Sail's 128-bit multiply and divide are replaced by arbitrary values. Nothing compared there depends on them, and this can only make a proof fail.
- The decoder has more than 400 clauses, and the time of Sail's export grows exponentially with them. So each clause becomes a decoder of its own, and the first that matches wins, as in Sail.
- Functions that only other extensions use are replaced by `assert(false)`. That is not trusted: the proof fails if one is reached.

## Assumptions

| Where | Assumption | Why it holds |
|---|---|---|
| `step` | The invariant `OkIn`, an even PC, no trigger register written, `minstretcfg` 0 | `reset` checks the first state; `inv_out` proves that every step keeps it, and `inv_spec` that the specification's own result satisfies it |
| `step` | A waiting hart holds a WFI, and `nextPC` is the address after it | `wait_out` proves it when the wait starts and while it lasts |
| `step` | An instruction without a clause in the export (arithmetic, jumps, M, FENCE) is legal, retires, and sets the next PC of the specification | `decode` proves the first; `arith` and `jump` the others, for the 32-bit instruction; `../units` that a compressed one does the same as its expansion |
| `step` | The fetch and the data access end as the specification says | `fetch` and `access` compare both with Sail. Where the memory maps differ, the outcome is Wally's. |
| `decode`, `jump`, `arith`, `access`, `fetch`, `chain` | `misa` is 0x40101104, the PC is even, the privilege is M or U, and `mstatus`, `menvcfg` and `mcounteren` have only the bits of this configuration | Part of the same invariant |
| `decode` | The top bit of `vtype.vsew` is 0 | `reset` checks it. Only vector instructions write it, and `decode` proves that none matches. |
| `access` | The word is a legal 32-bit load or store | It selects the case; `decode` proves which words those are |
| `access`, `fetch` | The one word of memory is the one addressed | It holds for an arbitrary address, so for each one. Reading outside it fails an assertion. |
| `enabled` | The extension is one of the enumeration | The encoding has unused values |

## What you have to trust

1. **Everything that `../../rv32e/README.md` lists for the tools**: yosys-slang, Yosys, and Sail 0.20.3's SystemVerilog backend with the corrections there.
2. **For each part, `cake_lpr` and the translation to CNF** by Yosys and `../../common/induct.py`. The solvers need not be trusted, except Bitwuzla for the covers. `reset` is not a solver proof; see item 8.
3. **Two of those corrections matter most here.** Without the truncation of sums, a fetch at 0x419FFFFC seems to be inside a memory region. Without arbitrary Booleans, a proof would silently skip compressed instructions and faults.
4. **The changes in `wrap.py`:** registers start arbitrary instead of with Sail's initial value, global constants are computed by Yosys, and each module is read once and then connected.
5. **The hand-written Sail:**
   - `step.sail`: `fetch()` returns an input, and `transform_exception_context` asserts that there is no hypervisor extension and does nothing
   - `data.sail`: a load or store traps as an input says, or retires. Every other instruction without a clause in the export retires.
   - `memory.sail`: memory is one arbitrary word
   - `top.sail`, `jump.sail`, `arith.sail`, `access.sail`: they call the official functions
6. **Changes to official text in `extract.py`:** the list of memory regions is unrolled, an access is not split (an assertion checks that it would not be), `translateAddr` keeps only the case without translation (asserted), large functions are divided, the LR/SC reservation is an input, and messages and event reports are dropped.
7. **Two changes to the configuration in `config.py`**, which the stock simulator still accepts: `num_triggers` is 1 instead of 0, because Sail cannot export an empty vector, and the memory regions are copied to separate names. The host interface (HTIF) is off.
8. **For `reset`, Sail's interpreter** instead of the export. It is one run, of a function without inputs.

## Where Wally and Sail make different legal choices

The proofs show that the two differ only in the cases below. Section names are those of the RISC-V Privileged ISA manual.

| Case | Specification | Sail | Why both are legal |
|---|---|---|---|
| `mtvec` written with mode 2 or 3 | Mode becomes 0 or 1 | Keeps the old mode | WARL: an implementation may "return any legal value" that depends on the value written and the state |
| `mcause` written with a code that Sail does not support | Bits 30:5 become 0 | Keeps the old value | The Exception Code is WLRL, "only guaranteed to hold supported exception codes" |
| WFI without a pending interrupt | `TakeInt` and `Timeout` are inputs, and `../core` fixes the time | Waits until an interrupt is pending, or a limit is reached | "Implementations are permitted to resume execution for any reason" |
| `mstatus.TW` | As above | 200 steps | The time limit is "implementation-specific" |
| Peripheral addresses | See below | See below | Each platform defines its own physical memory attributes |

`mhpmcounter3`–`6` are compared for reads, writes and access rights. What they count is the platform's choice: Sail has no events here.

`KeepInc` of `rv32imc_priv.sv`, which describes a known problem of the RTL, is 0 here. So Sail agrees with the strict behavior, which `../core/README.md` calls the ISA's, and not with the RTL. The mutant `known_minstret` turns it on, and the proof then fails.

### The memory map

Both take the same accesses to 0x80000000–0x807FFFFF, and both refuse everything outside 0x1000–0x1FFF, 0x02000000–0x11FFFFFF and that memory.
Sail also has a boot ROM that can be read at 0x1000–0x1FFF.
From 0x02000000 to 0x11FFFFFF the two platforms have different devices, so each accepts some accesses that the other refuses. `sail_map` proves exactly which ones Sail accepts:

- 0x02000000–0x020BFFFF is Sail's CLINT, which takes only words, and only at 0x02000000, 0x02004000, 0x02004004, 0x0200BFF8 and 0x0200BFFC
- 0x0C000000–0x0C00001F is Sail's interrupt generator, which takes only words at 0x0C000000 and 0x0C000004. It refuses a store to the second one that sets a reserved bit.
- Every other address in the range takes every size

## Not covered

- What multiply, divide and remainder write to `rd`; `../units` proves that
- That a compressed instruction does the same as its expansion; `../units` proves that. `access`, `jump` and `arith` use the expansion.
- The values that peripheral registers return
- Whether Sail's choice of interrupt or trap comes at the same time as the core's; `../core` states when the core may take one
