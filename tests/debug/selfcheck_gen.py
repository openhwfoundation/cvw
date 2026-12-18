#!/usr/bin/env python3
#
# selfcheck_gen.py
# Turns Spike's signature (+signature-granularity=4: one 32-bit hex word
# per line) into the selfcheck_expected table that include/selfcheck.h
# assembles into pass 2 of a self-checking debug test.
#
# Usage: selfcheck_gen.py <test>.signature.output > <test>.expected.S
#
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

import sys

with open(sys.argv[1]) as f:
    words = [line.strip() for line in f if line.strip()]
if not words:
    sys.exit(f"{sys.argv[1]}: empty signature")
print(f"// Spike's signature for {sys.argv[1]}, {len(words)} words")
for w in words:
    print(f"   .word 0x{int(w, 16):08x}")
