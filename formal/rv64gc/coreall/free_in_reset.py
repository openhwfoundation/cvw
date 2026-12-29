#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
"""Copy a model and give each of its outputs any value while reset is 1.

Usage: free_in_reset.py <model.sv> <copy.sv> <number of outputs>

The proofs of the models do not compare every output with the RTL in a cycle with reset = 1, so no claim may depend on such a value.
Inside the copy, Kept_X is the output X of the model. The state of the model is not changed.
"""

import re
import sys

text = open(sys.argv[1]).read()
if len(re.findall(r"^module ", text, re.M)) != 1:
    sys.exit("free_in_reset.py: the file does not have exactly one module")
start = re.search(r"^module .*?\) *;", text, re.S | re.M).end()
head, body = text[:start], text[start:]
extra, count = "", 0
for width, names in re.findall(r"output +logic +(\[[^\]]*\] *)?([\w, \n]+?)(?=,\s*(?:input|output|//)|\s*\)|\s*//)", head):
    for name in re.findall(r"\w+", names):
        body = re.sub(rf"\.{name}\b(?!\s*\()", f".{name}({name})", body)  # .X stands for .X(X)
        body = re.sub(rf"(?<!\.)\b{name}\b", f"Kept_{name}", body)
        extra += f"  logic {width}Kept_{name}, Free_{name};\n  any #($bits({name})) free_{name}(Free_{name});\n"
        extra += f"  assign {name} = reset ? Free_{name} : Kept_{name};\n"
        count += 1
if count != int(sys.argv[3]):
    sys.exit(f"free_in_reset.py: {count} outputs in place of {sys.argv[3]}")
open(sys.argv[2], "w").write(head + "\n" + extra + body)
