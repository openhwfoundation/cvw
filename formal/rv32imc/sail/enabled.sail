// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// For enabled_equiv.sv: the official currentlyEnabled, and table.sail under another name after it

val wally_enabled : extension -> bool
function wally_enabled(ext) = currentlyEnabled(ext) == w_table(ext)
