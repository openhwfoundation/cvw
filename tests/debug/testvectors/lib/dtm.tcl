######################################################################
# dtm.tcl: raw JTAG scans for the DTM rule tests
#
# Source after rules.tcl. These helpers scan Spike's JTAG DTM directly
# with OpenOCD irscan/drscan and echo directives that tv_from_log.py
# turns into raw-scan vector lines, in order with the DMI lines:
#
#   TV_IR <width> <tdi>             IR scan (OpenOCD can't return the
#                                   IR's TDO, so there is no Spike value)
#   TV_DR <width> <tdi> <tdo>       DR scan; tdo is what Spike shifted out
#   TV_TLR [<n>]                    Test-Logic-Reset (TMS high for n TCK,
#                                   default 5), then idle
#   TV_TRST                         Pulse the TRST pin (testbench only;
#                                   Spike is taken through Test-Logic-Reset)
#   TV_SYSRESET [<0|1>]             Pulse SoC reset_ext, or assert (1) /
#                                   release (0) it (testbench only; Spike
#                                   is not reset)
#   TV_SYSRESET_SCAN <bit> <len>    Pulse reset_ext for len TCK, starting
#                                   at shift bit <bit> of the next raw
#                                   scan (testbench only)
#   TV_SYSRESET_AFTER <clks> <len>  After the next raw scan's Update and
#                                   one idle cycle, wait clks clk cycles,
#                                   then pulse reset_ext for len clk
#                                   cycles (testbench only)
#   TV_CDCWAIT                      Clock TCK and wait on clk for a
#                                   ResetCtrl sequence (testbench only)
#   TV_TCK <ns>                     TCK half-period for the raw scans
#                                   that follow (testbench only)
#   TV_RTI <n>                      Run-Test/Idle cycles before each raw
#                                   scan that follows; 0 = go straight
#                                   from Update to Select-DR (testbench
#                                   only; Spike runs with --dmi-rti=0)
#   TV_SCAN_CHECK <mask> [<value>]  compare the mask bits of the last
#                                   TV_IR/TV_DR's TDO; with value, expect
#                                   value's bits (the spec value, where
#                                   Spike differs or can't be scanned)
#   TV_SCAN_ALT <mask> <value>      also accept this outcome for the
#                                   last checked scan
#
# Raw scans are compared only when checked. A DMI access after a raw
# IR scan reselects dmi on both sides (OpenOCD tracks its IR; the
# testbench debugger does the same).
######################################################################

set DTM_TAP riscv.cpu
set IR_BYPASS0 0x00
set IR_IDCODE 0x01
set IR_DTMCS 0x10
set IR_DMI 0x11
set IR_BYPASS 0x1f

# Wally's IDCODE (config P.JEDEC, src/debug/data_reg.sv): version 1,
# part 0x002a, manufacturer 0x602 (OpenHW Group, JEP106 bank 13 id 0x02).
set WALLY_IDCODE 0x1002ac05
# Wally's dtmcs after reset: errinfo=4, idle=1, dmistat=0, abits=7,
# version=1.
set WALLY_DTMCS 0x00101071
# dtmcs.idle: one Run-Test/Idle cycle after each DMI scan is enough
# when TCK is at least 4 times slower than clk (the default TCK is
# about 10 times slower).
set WALLY_IDLE [expr {($WALLY_DTMCS >> 12) & 7}]

proc dtm_ir {ir} {
    global DTM_TAP
    irscan $DTM_TAP $ir
    echo [format "TV_IR 5 0x%02x" $ir]
}

# DR scan of width bits (<= 64); returns the value shifted out.
proc dtm_dr {width tdi} {
    global DTM_TAP
    set tdo [drscan $DTM_TAP $width [format 0x%x $tdi]]
    set tdo [expr {"0x$tdo"}]
    echo [format "TV_DR %d 0x%x 0x%x" $width $tdi $tdo]
    return $tdo
}

# A DR scan that OpenOCD refuses to do (it won't drscan a TAP that it
# believes is in BYPASS, as after Test-Logic-Reset). The testbench still
# scans; the caller must follow with dtm_check and a full spec value.
proc dtm_dr_unscanned {width tdi} {
    echo [format "TV_DR %d 0x%x 0x0" $width $tdi]
}

proc dtm_tlr {{n 5}} {
    pathmove RESET IDLE
    if {$n == 5} { echo "TV_TLR" } else { echo "TV_TLR $n" }
}

# Pulse TRST. Spike has no TRST pin that OpenOCD can drive here, so
# its side takes Test-Logic-Reset, which is the TAP state TRST forces.
proc dtm_trst {} {
    pathmove RESET IDLE
    echo "TV_TRST"
}

# Mid-test core (system) reset. Spike is not reset; post-reset
# checks must use a spec value (dtm_check / tv_check with a value).
proc dtm_sysreset {{hold ""}} {
    if {$hold eq ""} {
        echo "TV_SYSRESET"
    } else {
        echo "TV_SYSRESET $hold"
    }
}

proc dtm_cdc_wait {} { echo "TV_CDCWAIT" }

# Core reset in the middle of the next raw scan's shift (testbench
# only; Spike is not reset).
proc dtm_sysreset_scan {bit len} { echo "TV_SYSRESET_SCAN $bit $len" }

# Core reset clks clk cycles after the next raw scan's access is
# launched (testbench only; Spike is not reset).
proc dtm_sysreset_after {clks len} { echo "TV_SYSRESET_AFTER $clks $len" }

proc dtm_tck {ns} { echo "TV_TCK $ns" }
proc dtm_rti {n} { echo "TV_RTI $n" }

proc dtm_check {mask args} {
    if {[llength $args] == 0} {
        echo [format "TV_SCAN_CHECK 0x%x" $mask]
    } else {
        echo [format "TV_SCAN_CHECK 0x%x 0x%x" $mask [lindex $args 0]]
    }
}

proc dtm_alt {mask value} {
    echo [format "TV_SCAN_ALT 0x%x 0x%x" $mask $value]
}

# dmi register value: address, data, op
proc dmi_val {addr data op} {
    return [expr {($addr << 34) | (($data & 0xffffffff) << 2) | $op}]
}
proc dmi_op {v} { return [expr {$v & 3}] }
proc dmi_data {v} { return [expr {($v >> 2) & 0xffffffff}] }
proc dmi_addr {v} { return [expr {($v >> 34) & 0x7f}] }

# Raw dmi scan (IR must be dmi); returns the value shifted out.
proc dmi_scan {addr data op} {
    return [dtm_dr 41 [dmi_val $addr $data $op]]
}

# Write dtmcs (selects dtmcs, scans, leaves IR = dtmcs); returns the
# dtmcs value captured before the write.
proc dtmcs_write {value} {
    global IR_DTMCS
    dtm_ir $IR_DTMCS
    return [dtm_dr 32 $value]
}

# Back to dmi before the DMI helpers run (they would reselect anyway).
proc dtm_restore_dmi {} {
    global IR_DMI
    dtm_ir $IR_DMI
}

# An IR scan that OpenOCD can't do (its irscan always uses the
# configured irlen of 5 and returns no TDO). The testbench still scans;
# the caller must follow with dtm_check and a spec value, then put both
# sides back in step with dtm_ir.
proc dtm_ir_unscanned {width tdi} {
    echo [format "TV_IR %d 0x%x" $width $tdi]
}

# Leave the DTM with a sticky busy error, deterministically. With TCK 5
# times faster than clk and no Run-Test/Idle, the Capture-DR of the
# scan after a dmi read comes 2 TCK (under half a clk cycle) after the
# read's Update-DR, long before the read can reach the DM. That capture
# must report busy (op 3), set the sticky error, and ignore the access
# scanned in by the same scan ({addr tdi op}, a nop by default). Leaves
# IR = dmi and the default TCK and Run-Test/Idle. Spike answers at once,
# so the check uses the spec value.
proc dmi_make_sticky {raddr {addr 0} {tdi 0} {op 0}} {
    global IR_DMI
    dtm_ir $IR_DMI
    dtm_tck 1
    dtm_rti 0
    dmi_scan $raddr 0 1
    dmi_scan $addr $tdi $op
    dtm_check 0x3 3
    dtm_tck 52
    dtm_rti 1
}

# Have the DTM accept a dmi access ({addr data op}) and hold it without
# letting it reach the DM, then keep it held (testbench only). A core
# reset asserted during the scan's shift, after its Capture-DR reported
# not-busy, isolates the crossing before Update-DR, so dmicdc accepts the
# access and holds it until the reset sequence is over. The core reset is
# then asserted again and left on: release it with "dtm_sysreset 0", and
# the access is launched (or, after dtmhardreset, forgotten).
proc dmi_hold_in_reset {addr data op} {
    global IR_DMI
    dtm_ir $IR_DMI
    dtm_tck 20
    dtm_sysreset_scan 30 100
    dmi_scan $addr $data $op
    dtm_sysreset 1
    dtm_tck 52
}
