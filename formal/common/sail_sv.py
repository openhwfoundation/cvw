# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
"""Repairs of the SystemVerilog that Sail 0.20.3 generates, shared by the wrap.py of each proof.

repair(text) makes these changes:
  - "enum [n:0]" becomes "enum logic [n:0]", as the SystemVerilog standard requires
  - the final $finish goes
  - "if (c); else $fatal" becomes "assert (c)", so that the proof also shows that no Sail assertion fails
  - arithmetic right shift copies the sign bit.  Sail generates one that always shifts in ones.
  - a sum or difference of vectors whose width is computed is truncated to that width.  Sail forgets this, so its carry
    could stay in the unused upper bits and change a later comparison.
  - bit becomes logic.  A bit without a driver is 0, so every Boolean register would be false instead of arbitrary, and the
    proof would leave out the other states.  Only sail_have_exception stays a bit: Sail leaves it without a driver in a
    function that throws nothing, and means 0.
"""

import re
import sys

# A sail_bits is a bitvector with its width
HELPERS = """
function automatic sail_bits arith_shiftright(sail_bits a, logic [127:0] n);
   logic [127:0] mask, extended;
   mask = ~({128{1'b1}} << a.sb_size);
   extended = a.sb_bits[a.sb_size - 9'd1] ? a.sb_bits | ~mask : a.sb_bits;
   return '{a.sb_size, (n >= 128 ? {128{extended[127]}} : (extended >> n) | ({128{extended[127]}} & ~({128{1'b1}} >> n))) & mask};
endfunction
"""


def truncate(match: re.Match[str]) -> str:
    size, value = match.groups()
    if re.match(rf"{size}\.sb_bits [-+] ", value):
        return f"'{{{size}.sb_size, ({value}) & ~({{128{{1'b1}}}} << {size}.sb_size)}};"
    if value.startswith("(~(128'hFF") or value.endswith("& mask") or re.fullmatch(r"\w+\.sb_bits [&|^] \w+\.sb_bits", value):
        return match.group(0)  # truncated already, or as wide as its operands
    sys.exit(f"sail_sv.py: unexpected operation {match.group(0)}")


def repair(text: str, helpers: str = "") -> str:
    """Return the generated file with the changes above.  The helper functions go before the first module."""
    text = text.replace("typedef enum [", "typedef enum logic [")
    text = text.replace("        $finish;\n", "")
    text = re.sub(r"\bbit\b(?! sail_have_exception)", "logic", text)
    text = re.sub(r"sail_return_1 = '\{value_0\.sb_size, .* >>> signed'\((\w+)\)\)\};", r"sail_return_1 = arith_shiftright(value_0, \1);", text)
    if ">>>" in text:
        sys.exit("sail_sv.py: unexpected arithmetic shift in the generated file")
    text = re.sub(r"'\{(\w+)\.sb_size, (.*)\};", truncate, text)
    text = re.sub(r"if \((.*)\); else \$fatal\(SAIL_UNIT\);", r"assert (\1);", text)
    include = '`include "sail_modules.sv"\n'
    if text.count(include) != 1:
        sys.exit("sail_sv.py: no place for the helper functions")
    return text.replace(include, include + HELPERS + helpers)
