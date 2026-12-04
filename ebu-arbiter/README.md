# ebu-arbiter

An N-agent arbiter for an AHB-Lite master port (fixed priority, round-robin, weighted round-robin), plus self-checking RISC-V tests for the control and atomics paths of the CORE-V Wally core.

## The problem

Several agents (instruction fetch, load/store, accelerators, DMA ports) share one memory bus. Two questions:

1. **Can the bus carry the load?** With arrival rate λᵢ and service time sᵢ per agent, the bus is stable only if ρ = Σ λᵢ·sᵢ < 1.
2. **How long can one agent wait?** The arbiter decides. Round-robin waits at most N−1 other transactions plus the one in flight. Weighted round-robin waits at most the sum of the other agents' weights plus the one in flight. Choosing weights roughly proportional to each agent's ρᵢ is a starting rule, not a proof.

Limit: round-robin and weighted round-robin give shares and a wait bound, not deadlines. Hard real-time streams may still need priority or QoS on top.

```
IFU, LSU, +agents --req--> [ N-agent arbiter ] --gnt--> bus FSM + muxes --> AHB-Lite --> memory
                              ^ mode, weights
```

## Contents

| Path | What it is |
|---|---|
| `rtl/ebu_arb_n.sv` | The arbiter. `req[N-1:0]`, `busy`, `start` in; one-hot `gnt` out. Grant is frozen while `busy`. |
| `tb/tb_ebu_arb_n.sv` | Self-checking testbench: directed sequences for each mode plus random stress with assertions. |
| `tests/rho32.s` | ρ = λ·s control test. Forward and backward branches, data-dependent path, six workers. |
| `tests/ctl32.s` | LR/SC, AMOs, all six branch types, `jal`/`jalr`, and range limits (about 4 KB branch, about 70 KB `jal`). Self-checking. |
| `tests/link.ld` | Linker script, reset vector `0x80000000`. |
| `scripts/run_wally_test.sh` | Builds one test and runs it on Wally in Questa. |

## Status

| Piece | Status |
|---|---|
| `rho32` on Wally (`rv32i`) | Ran on Wally; reached `tohost`. The program does not compare `rho_out` or `path_out` itself. |
| `rho32` expected values | Checked in a small interpreter (not Wally): all six workers give the values in the file header. |
| `ctl32` | Assembles and links (LLVM); passes in the interpreter, and injected bugs make it fail at the expected test. **Not run on Wally.** |
| `ebu_arb_n.sv` and testbench | Written. **Never compiled or simulated.** Algorithm checked against a Python model only. |
| Integration into Wally's EBU | **Not done.** The existing arbiter's interface was read from `src/ebu/ebufsmarb.sv`; see Integration notes. |
| ASAP7 synthesis | Not started. |
| DFT (scan insertion, coverage) | Not started. |
| Multi-hart atomics | Not tested. One hart cannot break an LR/SC reservation. |

## Run

```bash
# arbiter testbench (Questa)
vlog -sv rtl/ebu_arb_n.sv tb/tb_ebu_arb_n.sv
vsim -c tb_ebu_arb_n -do "run -all; quit"

# tests on Wally (needs a cvw checkout)
export CVW=/path/to/cvw
./scripts/run_wally_test.sh rho32 rv32i 2        # worker 2: rho = 1.2, overload path
./scripts/run_wally_test.sh ctl32 rv32gc         # A extension needs rv32gc
GUI=1 ./scripts/run_wally_test.sh ctl32 rv32gc   # then open the waveform
```

`tohost` convention for `ctl32` (riscv-tests style): `1` is pass, `(n<<1)|1` is test `n` failed (numbers in the file header). cvw's own `CLAUDE.md` documents the same convention (`1` = pass, `(exit code << 1) | 1` = fail), and `wsim` prints a SUCCESS or FAIL summary. If a run fails to start, `sed -n 488,498p $WALLY/testbench/testbench.sv` is the range that has helped.

Generated files (`.elf`, `.bin`, `.memfile`, `.objdump.*`) land in `$WALLY/tests` and are not part of this repo.

## Integration notes

Read from `src/ebu/ebufsmarb.sv` in this fork (header: "Arbitrates the AHB bus between the IFU and LSU, LSU first"):

- Ports: `HCLK`, `HRESETn`, `HREADY`, `LSUReq`, `IFUReq` in; `IFUSave`, `IFURestore`, `IFUDisable`, `IFUSelect`, `LSUDisable`, `LSUSelect` out.
- A two-state FSM (`IDLE`, `ARBITRATE`). It enters `ARBITRATE` when both agents request, the LSU wins, and it stays there until `HREADY` is high and the two are no longer both requesting. The file notes that the LSU never drops its request inside a burst, which is how a burst stays whole.
- The IFU's address phase is saved on entry and restored on exit. `LSUDisable` squashes a repeat LSU request after the IFU's turn.
- There are no `gnt`, `busy` or `start` signals. `req` corresponds to `LSUReq` and `IFUReq`, and the grant to `LSUSelect` and `IFUSelect`. `HREADY` and the FSM state play the role of `busy` and `start`, so `ebu_arb_n` needs a thin adapter, or its contract needs restating, before it can replace this module.
- Error responses: `HRESP` is an input of `ebu.sv` commented "Presently ignored". Flush: the bus FSMs (`busfsm.sv`, `buscachefsm.sv`) take a pipeline `Flush` that prevents a transaction from starting and returns the FSM to `ADR_PHASE`. Neither is an input of the arbiter.
- Fixed priority matches this module with the LSU at index 0 and the IFU at index 1.

## Not included

Wally source, PDK files, and simulator output. Check cvw's license before copying any of its files here; keep edits to Wally as patches.

## Review notes

RTL review: _pending_

DFT review: _pending_
