"""product.py: the product of the FMA is one $mul of the two significands, unsigned and in full width

usage: product.py <words.json> <top>
SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
"""

import json
import sys

mod = json.load(open(sys.argv[1]))["modules"][sys.argv[2]]
nets = {n: x["bits"] for n, x in mod["netnames"].items()}
x, y, p = (nets["fpu.fma.mult." + n] for n in ("Xm", "Ym", "Pm"))
cells = [c for c in mod["cells"].values() if set(map(str, p)) & {str(b) for n, way in c["port_directions"].items() if way == "output" for b in c["connections"][n]}]
assert len(cells) == 1 and cells[0]["type"] == "$mul"
con, par = cells[0]["connections"], cells[0]["parameters"]
assert con["Y"] == p and [con["A"], con["B"]] in ([x, y], [y, x])
assert int(par["A_SIGNED"], 2) == int(par["B_SIGNED"], 2) == 0
print(f"{len(x)} x {len(y)} -> {len(p)} bits")
