# Debug tests

Each test has two parts:
- an assembly program (`rv64/<test>.S`, `rv32/<test>.S`) that the hart runs;
- an OpenOCD Tcl script (`testvectors/<test>.tcl`) that plays the debugger.

Spike provides the expected results, in two ways:
- The script runs against Spike, and the JTAG/DMI traffic is recorded as a testvector file. The testbench's debugger (`testbench/common/debugger.sv`) then replays that file against Wally and compares the responses.
- The program is self-checking, like the ACT tests. It ends at `tohost_exit` (`include/selfcheck.h`), which compares its signature (`begin_signature` to `end_signature`) with Spike's signature for the same test, compiled into the ELF as `selfcheck_expected`. It writes `tohost` = 1 if every word matches; otherwise the exit code (`tohost >> 1`) is the number of the first mismatching word, counted from 1, or the test's own nonzero `a0`.

A test passes on Wally if it writes `tohost` = 1 and every DMI response matches the testvector file.

### Writing a test

End the program by jumping to `tohost_exit` with `a0 = 0`, and include the self-check after the signature, at the end of the file:

```asm
#include "../include/selfcheck.h"
```

Don't define `tohost_exit` in the test. The Sdext tests (`WALLY-debug-Sdext_*`, `dcsr_*`, `dpc_*`) get the self-check through `SDEXT_END` in `include/sdext.h`. A test that checks only DMI responses can leave its signature empty (`end_signature` right after `begin_signature`): the table is then empty and the self-check passes, while the testbench still fails the test on any DMI mismatch. As with ACT, the testbench doesn't check that a test self-checks; it reads only `tohost` and the debugger's mismatch count.

## Generating testvectors on Spike

```bash
source $WALLY/setup.sh
cd $WALLY/tests/debug
make all64 all32                     # every test
make build/testvectors/<test>.tv     # one rv64 test (build32/ for rv32)
```

For each test, `debugtestgen.py`:
1. starts Spike on the test's ELF, with a DM configured like Wally's:
   `--dm-progsize=0 --dm-no-hasel --dm-no-halt-groups --dm-no-impebreak --dm-datacount=2`;
2. runs OpenOCD with the test's Tcl script on Spike's remote-bitbang port.

`tv_from_log.py` then turns OpenOCD's log (`build/log/<test>.log`) into `build/testvectors/<test>.tv`.

Because the expected signature is part of the ELF, the Makefile builds each test in two passes (`GEN_TV` in the Makefile):
1. The ELF is built with an all-zero `selfcheck_expected` table and run on Spike as above. Spike writes `build/<test>.signature.output`; the self-check fails on Spike, which is expected.
2. `selfcheck_gen.py` turns the signature into `build/<test>.expected.S`, and the ELF is rebuilt with it (`-DSELFCHECK_EXPECTED`). Every symbol must keep its address (`nm` is compared), so the table sits in its own `.selfcheck` section at the end of memory (`link.ld`). The test runs on Spike again and must now pass. The testvector file comes from this run.

If Spike already passes in the first run (the ELF already has the right table, as when only the `.tv` is regenerated), the second pass is skipped. An ELF is rebuilt when its `.S`, a header in `include/` or `link.ld` changes.

To watch a single test on Spike (for example, while writing a script), run:

```bash
./debugtestgen.py -s build/<test>.elf -t testvectors/<test>.tcl -i 64
```

Then read `build/log/<test>.log`.

`make -j` works. `WALLY-debug-catch-replay` is timing-sensitive, though, and can hang under load. A run that takes longer than 10 minutes fails instead of hanging. Serial generation of every test takes under a minute.

## Running on Wally

The tests run on the `debug64` and `debug32` configurations. On a fresh checkout, generate them first with `make deriv`.

```bash
tests/debug/run_rule_tests.sh [-s questa|verilator] [-x 64|32] 'WALLY-debug-*'
```

For each test, this regenerates the vectors, builds the memfile, and runs `wsim`. It prints one line per test: PASS, FAIL, GENFAIL (vector generation failed, including a self-check that fails on Spike), HANG or ERROR. A self-check failure on Wally shows as `tohost = <n> (test exit code <k>)`: word `k` of the signature differs from Spike's. Logs are written to `build*/rulelogs/`. A single test can also be run directly:

```bash
wsim debug64 tests/debug/build/<test>.elf --debug tests/debug/build/testvectors/<test>.tv
```

## Per-rule tests

Tests named `WALLY-debug-<rule>` check one normative rule of the Debug specification each. `<rule>` is the rule name from the Debug normative-rule tags:
- `dm_*`: riscv/riscv-isa-manual#3483 (Debug Module);
- `Sdext_*`: riscv/riscv-isa-manual#3484 (Sdext);
- `dtm_*`: riscv/riscv-isa-manual#3485 (JTAG DTM).

The shared Tcl helpers are in `testvectors/lib/`. `rules.tcl` describes the directives (`tv_rule`, `tv_check`, `poll_until`).

A per-rule test compares only the responses the rule is about. Its testvector file starts with `#pragma strict`, which also turns off the testbench's `knownExceptions` waivers. Raw JTAG scans (`ir`/`dr`/`tlr` lines, from `lib/dtm.tcl`) test the DTM itself.

### Where Spike differs from the spec

Spike's DM and DTM don't follow the spec everywhere. Where they don't, a test checks the spec value instead of Spike's response, and the testvector file shows the difference on the line above the check:

```
# spec value @10: Spike returned + 80000001
```

To list every such case after generating the vectors:

```bash
grep -h "# spec value" build*/testvectors/*.tv | sort | uniq -c
```

These differences are filed as riscv-software-src/riscv-isa-sim issues 2511-2525 and 2527. The reproducer is in [davidharrishmc/spike-repros](https://github.com/davidharrishmc/spike-repros/tree/main/spike-debug-spec).
