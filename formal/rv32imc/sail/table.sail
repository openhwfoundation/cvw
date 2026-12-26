// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Which extensions are enabled.  extract.py puts this in place of the official currentlyEnabled, whose 150 clauses the export would
// repeat hundreds of times.  Not trusted: enabled_equiv.sv proves it equal to the official function in every state.
function currentlyEnabled(ext : extension) -> bool =
  match ext {
    Ext_M        => misa[M] == 0b1,
    Ext_U        => misa[U] == 0b1,
    Ext_Zmmul    => true,
    Ext_C        => misa[C] == 0b1,
    Ext_Zca      => misa[C] == 0b1,
    Ext_Zicsr    => true,
    Ext_Zicntr   => true,
    Ext_Zihpm    => true,
    Ext_Ziccamoa => true,
    Ext_Ziccif   => true,
    Ext_Ziccrse  => true,
    Ext_Zvl32b   => true,          // the vector length alone decides these; there are no vector instructions
    Ext_Zvl64b   => true,
    Ext_Zvl128b  => true,
    Ext_Zvl256b  => true,
    _            => false,
  }
