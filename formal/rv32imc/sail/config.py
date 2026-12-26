#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
"""Prepare the Sail configuration for the SystemVerilog export.

Usage: config.py <config/rv32imc/act/sail.json> <output.json>

Two changes:
  - num_triggers is 1 instead of 0, because the backend cannot make a vector with no elements.  The export still has no
    triggers: Sdtrig is off, and the proof shows that no trigger code is reached
  - each element of memory.regions is copied to wally.region0, wally.region1, ..., because yosys-slang cannot read a list
"""

import json
import pathlib
import re
import sys

text = pathlib.Path(sys.argv[1]).read_text()
text = re.sub(r'("(?:\\.|[^"\\])*")|//[^\n]*', lambda m: m.group(1) or "", text)  # comments are not JSON
text, count = re.subn(r'"num_triggers"\s*:\s*0\b', '"num_triggers": 1', text)
if count != 1:
    sys.exit("config.py: num_triggers is not 0")
config = json.loads(text, strict=False)
config["wally"] = {f"region{i}": region for i, region in enumerate(config["memory"]["regions"])}
pathlib.Path(sys.argv[2]).write_text(json.dumps(config, indent=1))
print(f"config.py: {len(config['wally'])} memory regions")
