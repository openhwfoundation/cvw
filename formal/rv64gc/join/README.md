# How the rv64gc proofs fit together

Each rv64gc proof assumes something: rules for the inputs of its part of the RTL, or a model in the place of another part.
This directory lists every such assumption with the theorem that proves it, and checks the list against the designs that the solvers got.

## Files

| File | What it is |
| --- | --- |
| `ledger.txt` | one entry for each assumption, each model and each other file: what it says, its class, who proves it, how the two were compared |
| `dirs.txt` | where the outputs and the sources of the other proofs are; `../check.sh` writes it |
| `collect.py` | reads all assumptions and assertions from the built `.smt2` files and compares them with the ledger |
| `order.txt`, `order.sh`, `order.py`, `cut.py` | no two proofs assume each other within one cycle. `cut.py` makes a copy of a model whose outputs can be arbitrary in the present cycle |
| `models.sh`, `mul_refine.sv`, `free_outputs.sv`, `free.py`, `bpred_zero.sv` | the small models of the core proof: `mul.sv` keeps its product as `mul_model.sv` does, the outputs of the unit and predictor models are free, and `BPRedirectD` is 0 |
| `translation.sh` | three changes of the RTL that break the claims of `../coreall/translation.svh`: the translations that the core gives its specification are for the address, the CSRs and the fences of the instruction that retires |
| `spec_on.sh`, `spec_on.sv` | two copies of a specification beside each other, for what `../sail` assumes: a page has one answer, the second translation counts only for an access that crosses a line, and nothing depends on bits 63:56 of `mhpmevent` |
| `stands.txt`, `stands.py` | the first part of the ledger: every module that stands for RTL, its users, the steps that run it beside the RTL, and the conditions. The script finds the modules in the build files |
| `outputs.txt`, `outputs.py` | the proof of each model fixes every output of it in every cycle, but for the conditions listed |
| `any.py` | a module that gives any value has no output that is less free |
| `pmp_on.sh`, `pmp_on.sv` | the two models of the PMP checker beside `pmpchecker.sv` |
| `small.sh`, `small.sv`, `uses.sv`, `operators.py` | small stand-ins and Yosys maps beside what they stand for, and the units assume a register operand only for instructions that use it in the core's specification |
| `in_reset.sh` | the walk proofs hold with any outputs of the models while reset is 1, where nothing compares them (`../coreall` and `../why` prove this for themselves), and `pmp_any.sv` remembers nothing wrong from such a cycle |
| `glue.py` | the lines of a harness that stand for wires or registers of the RTL, and rules that no theorem has: no data access starts on a miss or a fault, without translation the core stops only for `Withdrawn` and `SpillLost`, a translation keeps bits 11:0 of the address, and the specification inside the core is always in a state that `../sail` allows before a step |
| `alias.sh` | an uncached store to the RAM needs a page with a memory type, where the core proof has stopped |
| `certificate.py` | proves each claim of the steps above again with CaDiCaL and lets `cake_lpr` check that proof. For questions about one cycle it reads the same text that z3 gets |
| `same.py` | a model or specification is the same file in all proofs that read it |
| `inputs.py` | lists each input of the RTL that a harness ties to a constant or computes. It is for a reader: `check.sh` does not run it, and it passes no judgment |
| `own_writes.sh` | stops a build made from another part's `build.ys` if it would write outside of its own directory |
| `check.sh` | runs all of these |

## Run

```bash
./check.sh <sail-riscv checkout> <output directory> <jobs>      # the first argument is not used
python3 collect.py dirs.txt ledger.txt                          # only the ledger, in seconds
python3 collect.py dirs.txt                                     # list all assumptions
```

After a change in another proof: change `dirs.txt` if its output has moved, and run `collect.py`.
It fails if a new assumption has no entry, if an entry has no assumption any more, if a theorem in the ledger is no longer an assertion, or if a build reads a file that is not in the ledger.
It prints `OLD` for each design that is older than a source file. The comparison is then about an old design, so run it again after the next run of that proof.

## What the checks do not show

- A step `certificate <name>` is about the same design as the step `<name>`, taken from the `.il` file that Yosys writes just before the `.smt2` file. It trusts Yosys, `../../common/induct.py` and `certificate.py`, not a solver. Only `uf.v` has none: there z3 and Bitwuzla both have to agree, because a SAT solver cannot compare multipliers of 304 bits or dividers of 128 bits.
- `collect.py` sees that a theorem of that name exists, not that it says enough. The line with `~` in the ledger says how the two were compared. Only the entries with "solver" are checked by a solver.
- `check.sh` does not run the other proofs. A theorem counts only if the `check.sh` of its own directory has passed.
- `order.py` takes the edges from the ledger, so it is as good as the lines with `<`. For parts of a design that need less than all assumptions in the same cycle, `order.sh` proves that.
- The core proof (`../coreall`), `../why` (the reasons of the exclusions) and the MMU proofs use the cache models, and each proves the requirements for its own use. `order.py` follows these uses separately. The claims of `../why` are about the cycle in which an exclusion comes, where the requirements can fail. `order.sh` proves that a good program keeps them in every cycle, and that no reason depends on an answer that could be wrong then.
- `PAPER` in the ledger marks a composition in words. The largest one is `walk_answers`: each link from the page tables to the translation that the core uses is a theorem, and no theorem has all of them.
- That ACL2 and yosys-slang read the RTL of the FPU alike is checked in `../reading`, not here.
- Searches for examples, mutants and small versions of a design are left out (`SKIP` in `collect.py`).

## Assumptions between the MMU proofs

They are in `../mmu/walk_rules.sv`: one module for each rule, assumed in one proof and asserted in the other, so the two texts cannot differ.
