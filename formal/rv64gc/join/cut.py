#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
"""Write a copy of a model in which each output can be cut off.

Usage: cut.py <cache_model.sv or tlb_on_model.sv> <module> <copy> <output>...

For an output X the copy has X = CutX ? free value : the model's value, and an assumption cut_X that CutX is 0.  order.sh knows this assumption only for
the last cycle, so X is arbitrary in the present cycle.  Yosys cannot move logic across such a switch.
"""

import re
import sys

source, module, copy, *names = sys.argv[1:]
text = open(source).read()
head = re.search(rf"^module {module}\b.*?^\);", text, re.S | re.M)
end = text.index("\nendmodule", head.end())
body = text[head.end() : end]
added = ["", "  // added by cut.py"]
for x in names:
    port = re.search(rf"^ *output +logic +(\[[^\]]*\])? *{x}\b", head.group(), re.M) or re.search(rf"^ *output +logic +(\[[^\]]*\])?[^\n]*\b{x}\b", head.group(), re.M)
    if not port:
        sys.exit(f"cut.py: {module} has no output {x}")
    if not re.search(rf"\b{x}\b", body):
        sys.exit(f"cut.py: {x} is not used in {module}")
    body = re.sub(rf"\.{x}\b(?!\s*\()", f".{x}(Real{x})", body)  # .X alone means .X(X)
    body = re.sub(rf"(?<![.\w]){x}\b", f"Real{x}", body)
    added += [
        f"  logic {port.group(1) or ''} Real{x}, Free{x};",
        f"  logic Cut{x};",
        f"  assign {x} = Cut{x} ? Free{x} : Real{x};",
        f"  always_comb cut_{x}: assume (~Cut{x});",
    ]
first = [x for x in added if x.startswith("  logic")]
rest = [x for x in added if not x.startswith("  logic")]
open(copy, "w").write(text[: head.end()] + "\n" + "\n".join(first) + body + "\n".join(rest) + text[end:])
