#!/bin/bash
# Build one test from tests/ and run it on Wally in Questa.
#   usage:  CVW=/path/to/cvw ./scripts/run_wally_test.sh <test> <wally-config> [worker]
#   e.g.:   CVW=~/cvw ./scripts/run_wally_test.sh rho32 rv32i 2
#           CVW=~/cvw ./scripts/run_wally_test.sh ctl32 rv32gc        (A extension needs rv32gc)
#   GUI=1 also opens the waveform run afterwards.
# Generated files (.elf, .bin, .memfile, .objdump.*) land in $WALLY/tests, as in the
# original flow, and are not part of this repo.
set -e
TEST=${1:?test name: rho32 or ctl32}
CONFIG=${2:?wally config: rv32i for rho32, rv32gc for ctl32}
WORKER=${3:-0}
: "${CVW:?set CVW to your cvw checkout}"
REPO=$(cd "$(dirname "$0")/.." && pwd)

cd "$CVW"
source ./setup.sh
cd "$WALLY/tests"

cp "$REPO/tests/$TEST.s" "$TEST.s"
cp "$REPO/tests/link.ld" "$TEST.ld"

# A extension assembled in, no compressed instructions, no linker relaxation
riscv64-unknown-elf-gcc -march=rv32ia -mabi=ilp32 -nostdlib -nostartfiles -mno-relax \
    -Wa,--defsym,WORKER=$WORKER -T "$TEST.ld" -o "$TEST.elf" "$TEST.s"

make -s -f "$WALLY/testbench/Makefile" WALLY="$WALLY" "$WALLY/tests/$TEST.elf.objdump.addr"
riscv64-unknown-elf-objcopy -O binary "$TEST.elf" "$TEST.bin"
python3 -c "d=open('$TEST.bin','rb').read();d+=b'\0'*(-len(d)%4);open('$TEST.elf.memfile','w').write(''.join('%08x\n'%int.from_bytes(d[i:i+4],'little') for i in range(0,len(d),4)))"
ls "$TEST".elf.*
echo "---- symbols ----"
riscv64-unknown-elf-nm "$TEST.elf" | sort

wsim "$CONFIG" "$WALLY/tests/$TEST.elf" --sim questa 2>&1 | tail -25

if [ -n "$GUI" ]; then
  # then in Questa: delete wave * ; find signals -r /testbench/*PCF*
  wsim "$CONFIG" "$WALLY/tests/$TEST.elf" --sim questa --gui
fi
# if a run fails: sed -n 488,498p $WALLY/testbench/testbench.sv
