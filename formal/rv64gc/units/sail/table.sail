// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Which extensions are enabled.  extract.py puts this in place of the official currentlyEnabled, whose recursion yosys-slang takes
// exponential time to read.  Not trusted: enabled_equiv.sv proves it equal to the official function for each extension listed here.
// The proof fails if any other extension is asked for.
function fp_on() -> bool =
  misa[F] == 0b1 & mstatus[FS] != 0b00 & (if inVirtualPrivilege() then vsstatus[FS] != 0b00 else true)

function currentlyEnabled(ext : extension) -> bool =
  match ext {
    Ext_M     => misa[M] == 0b1,
    Ext_Zmmul => true,
    Ext_C     => misa[C] == 0b1,
    Ext_Zca   => misa[C] == 0b1,
    Ext_Zcb   => misa[C] == 0b1,
    Ext_B     => misa[B] == 0b1,
    Ext_Zba   => true,
    Ext_Zbb   => true,
    Ext_Zbc   => true,
    Ext_Zbs   => true,
    Ext_Zbkb  => true,
    Ext_Zbkc  => true,
    Ext_Zbkx  => true,
    Ext_Zknd  => true,
    Ext_Zkne  => true,
    Ext_Zknh  => true,
    Ext_Zicond => true,
    Ext_Zihintntl => true,
    Ext_Zicsr => true,             // asked for only by the official clause of F
    Ext_Zfh   => fp_on(),          // and this one by that of Zfhmin
    Ext_F     => fp_on(),
    Ext_Zfhmin  => fp_on(),
    Ext_Zfbfmin => false,
    Ext_D     => misa[D] == 0b1 & fp_on(),
    Ext_Zcd   => misa[C] == 0b1 & misa[D] == 0b1 & fp_on(),
    _         => { assert(false); false },
  }
