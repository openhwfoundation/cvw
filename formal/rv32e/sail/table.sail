// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Which extensions rv32e.json enables: none.  Not trusted: ../../rv32imc/sail/enabled_equiv.sv proves it equal to the official
// function in every state.
function currentlyEnabled(ext : extension) -> bool =
  match ext {
    Ext_Zvl32b   => true,          // the vector length alone decides these; there are no vector instructions
    Ext_Zvl64b   => true,
    Ext_Zvl128b  => true,
    _            => false,
  }
