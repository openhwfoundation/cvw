#!/usr/bin/env bash
# enabled.sh: prove that sail/table.sail gives the same answer as the official currentlyEnabled for every extension
# usage: enabled.sh <sail-riscv 0.17.1 checkout> <output directory>
# The export and the property are those of ../../rv32imc/sail, with the rv64gc configuration and this directory's table.
# The proof is by induction on the recursion of the official function, which ends (Sail has a termination measure for it): for every
# extension, the right side of the official clause, with the table in place of its recursive calls, is the entry of the table.
# It follows the enabled.sh of ../units, which does this for the extensions that its table lists.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -uo pipefail
export PYTHONDONTWRITEBYTECODE=1
mmu=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$mmu/../../.." && pwd)
here=$root/formal/rv32imc/sail
model=$(realpath "$1")/model
out=$(realpath -m "$2")
mkdir -p "$out"
failed=0
. "$here/lib.sh"
python3 "$here/config.py" "$root/config/rv64gc/act/sail.json" "$out/sail.json" > "$out/config.log" || exit 1
python3 "$here/extract.py" "$model" "$out/project" enabled "$out/sail.json" > "$out/extract.log" 2>&1 || { report 1 "enabled export" "$out/extract.log"; exit 1; }
python3 - "$mmu/sail/table.sail" "$out/project" "$model" << 'EOF' || { report 1 "enabled clauses" "this script"; exit 1; }
import pathlib, re, sys
text, project, model = (pathlib.Path(sys.argv[1]).read_text(), pathlib.Path(sys.argv[2]), pathlib.Path(sys.argv[3]))
if text.count("function currentlyEnabled(") != 1:
    sys.exit("enabled.sh: unexpected text in table.sail")
(project / "wally/table.sail").write_text(text.replace("function currentlyEnabled(", "function w_table("))
# the official clauses, from the unchanged model
clauses = {}
for path in model.rglob("*.sail"):
    source = re.sub(r"//[^\n]*", "", path.read_text())
    for name, body in re.findall(r"(?m)^function clause currentlyEnabled\((Ext_\w+)\) *=([^\n]*\n(?:[ \t]+[^\n]*\n)*)", source):
        if name in clauses:
            sys.exit(f"enabled.sh: two clauses for {name}")
        clauses[name] = body.strip()
listed = re.findall(r"(?m)^    (Ext_\w+) *=>", text)
every = re.findall(r"(?m)^enum clause extension = (Ext_\w+)", (model / "core/extensions.sail").read_text())
if set(listed) - set(every) or set(clauses) != set(every):
    sys.exit(f"enabled.sh: extensions without a clause: {set(every) ^ set(clauses)}, unknown: {set(listed) - set(every)}")
cases = ",\n".join(f"    {name} => ({clauses[name].replace('currentlyEnabled(', 'w_table(')}) == w_table({name})" for name in every)
(project / "wally/enabled.sail").write_text("val wally_enabled : extension -> bool\nfunction wally_enabled(ext) =\n  match ext {\n" + cases + ",\n  }\n")
print(f"{len(every)} extensions")
EOF
export_sv enabled "$out/project" wally_enabled || { report 1 "enabled export" "$out/enabled/sail.log"; exit 1; }
if grep -qE "module currentlyEnabled( |\(|#)|currentlyEnabled inst" "$out/enabled/spec.sv"; then report 1 "enabled: the clauses still call currentlyEnabled" "$out/enabled/spec.sv"; exit 1; fi
build enabled enabled_equiv "$here/enabled_equiv.sv" || { report 1 "enabled build" "$out/enabled/build.out"; exit 1; }
prove enabled
certificate enabled
exit $failed
