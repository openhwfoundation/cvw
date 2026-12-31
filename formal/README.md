# Formal proofs

Each directory here proves something about one Wally configuration, for all programs and all timing instead of selected tests.
There are two so far, `rv32e` and `rv32imc`.

## What is proved

Both proofs compare the RTL of the core with instructions extracted from the official Sail RISC-V model, for programs of any length and with any bus and stall timing, between one reset and the next.
Neither covers the uncore, instructions that the program itself has stored, synthesis, or any other configuration.
The README of each directory has the exact statement, what has to be trusted, and what is not covered.

- **[rv32e](rv32e/README.md):** the same instructions in the same order, the same registers and memory after each one, and one correct bus transfer for each load or store, on memory that is accessible at every address and has no side effects. The configuration has no traps, so the proof says nothing after a program executes an illegal instruction, ECALL or EBREAK, or makes a misaligned access or jump.
- **[rv32imc](rv32imc/README.md):** the same for the I, M and C instructions, and also traps, interrupts at any time, machine and user mode, and the CSRs. The multiplier, divider and decompressor are included. A second, weaker statement is about the same core with `EXTERNAL_STALL_SUPPORTED` = 1, which has one known problem.

## Running

```bash
formal/install-tools.sh ~/formal-tools          # once; no root needed, x86-64 Linux only
formal-wally rv32e --tools ~/formal-tools       # one configuration
formal-wally --tools ~/formal-tools             # every configuration
```

`--jobs` sets the number of parallel jobs, and `FORMAL_TOOLS` can take the place of `--tools`.
With `MUTANTS=1`, on a machine that was busy with other work, `rv32e` took 34 minutes with 3 jobs and `rv32imc` 9 hours with 4 jobs. An earlier run of `rv32imc` with 10 jobs and without the mutants took about 45 minutes.
The tools take 2.6 GB.
`formal-wally` prints PASS or FAIL for each step and exits with an error if any step fails.
A missing tool, or a step that gives no result, is a failure.
`MUTANTS` is the only variable of your environment that changes what a run does. The scripts below have other settings, for work on one part by hand, and `formal-wally` and every `check.sh` clear them.

The installer pins OSS CAD Suite 2026-11-16 (Yosys with yosys-slang, SymbiYosys, yosys-smtbmc, Bitwuzla, Yices and cvc5), Sail 0.20.3 with its z3, CaDiCaL 2.1.3, `cake_lpr` at commit 2f20b14, and sail-riscv 0.17.1, both its source and its released simulator.

## Reading the report

The report is `formal/work/report.md` unless `--report` names another file.
Check these in it:

- The result of every step. "Proof checked by cake_lpr" means that CaDiCaL solved the step a second time and `cake_lpr` accepted its proof.
- Whether the planted bugs were checked too, which needs `MUTANTS=1`.
- The RTL commit, and whether `src`, `config` or `formal` differ from it.
- The assumptions. Every one in the elaborated designs is listed, with the designs that have it. One that `assumptions.txt` does not expect is a failure, also if it is inside `src/`. A change in what an expected one says fails too, but not a change in the signals that it uses.
- The tool versions.

The logs of each step are in `formal/<config>/work`.

## Adding a configuration

Add a directory `formal/<config>` with a `README.md`, which says what is proved, trusted and not covered, and a `check.sh`:

- `check.sh --steps` prints the name of every step, one per line, without colons.
- `check.sh <sail-riscv checkout> <output directory> <jobs>` runs every step from source, with the tools on `PATH`, and never uses results of an earlier run.
- It sources `common/clean_env.sh` before anything else, so that no variable in the caller's environment can choose what is proved.
- For each step it prints one line: `PASS <step>`, `CHECKED <step>` if `cake_lpr` accepted a proof of it, or `FAIL <step>: <reason>`.
- For each assumption in the elaborated designs it prints `ASSUME <file>:<line>: <text>`, and it fails if `assumptions.txt` does not list it. `common/assumptions.py` does both.
- It has the stock simulator validate every Sail configuration that it uses, because Sail's export does not.
- It exits 0 only if every step passed.

`formal-wally` finds the directory by its `check.sh`.
`common/` has what any configuration can use: `certify.sh` solves a k-induction proof again with CaDiCaL and checks it with `cake_lpr`, `induct.py` writes the CNF for it, `assumptions.py` finds the assumptions in the elaborated designs, `sby.sh` runs SymbiYosys and reports its results, `clean_env.sh` clears the environment, and `sail_sv.py` repairs the SystemVerilog that Sail generates.

## Patches

No RTL is changed.
All the patches are to the Sail side.
Scripts apply them to copies in the output directory, not to the sail-riscv checkout.

| Where | Change | Why |
|---|---|---|
| `common/sail_sv.py` | Replaces the generated arithmetic right shift, used by `sra` and `srai` | Sail 0.20.3 generates one that always shifts in ones when the operand width is not resolved. Reported as [sail#1898](https://github.com/rems-project/sail/issues/1898). |
| `common/sail_sv.py` | `enum [n:0]` becomes `enum logic [n:0]` | The SystemVerilog standard requires it. Reported as [sail#1899](https://github.com/rems-project/sail/issues/1899). |
| `common/sail_sv.py` | Removes `$finish` and turns the `$fatal` checks into assertions | The proof then also shows that no Sail assertion fails. |
| `common/sail_sv.py` | Truncates a sum or difference whose width is computed | Sail 0.20.3 leaves the carry in the unused upper bits, where it can change a later comparison. Reported as [sail#1902](https://github.com/rems-project/sail/issues/1902). |
| `common/sail_sv.py` | `bit` becomes `logic` | Not a bug. A `bit` without a driver is 0, and the proof needs every Boolean of the starting state to be arbitrary. |
| `rv32e/sail/extract.py` | Binds subtraction to the compiler's `sub_bits` | sail-riscv's prelude binds it to `sub_vec`, which the SystemVerilog backend does not have. Reported as [sail-riscv#2235](https://github.com/riscv/sail-riscv/issues/2235). |
| `rv32e/sail/extract.py` | Leaves out assembly, CSR and unused clauses, and builds ten instruction classes separately | Export time grows exponentially with the number of decode clauses. `rv32e/sail/decode.sh` proves that no other instruction decodes. |
| `rv32e/sail/begin.sail`, `step.sail` | Small hand-written stand-ins for Sail's memory path and step function | rv32e has no virtual memory, PMP, traps or interrupts. |

`rv32imc` uses the repairs in `common/sail_sv.py` too, and changes more of the Sail text to make traps, CSRs and the memory map exportable.
[rv32imc/README.md](rv32imc/README.md) lists where, under *What you have to trust*.

The shift, `enum` and truncation patches can go once a Sail release fixes those issues.
The `sub_vec` change can go once a sail-riscv release fixes its issue.
