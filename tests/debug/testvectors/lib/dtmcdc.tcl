######################################################################
# dtmcdc.tcl: helpers for DTM rule checks that need a DMI access in
# flight
#
# Source after rules.tcl and dtm.tcl. Some DTM rules ("forget about any
# outstanding DMI transactions", "does not affect outstanding DMI
# transactions", "The data scanned into dmi in this access will be
# ignored") only mean something while an access is still crossing from
# TCK to clk. These helpers make TCK much faster than clk so that it is.
# Spike's DTM finishes every access at Update-DR, so every
# timing-dependent check carries its spec value.
#
# Directives (testbench only; Spike and OpenOCD ignore them):
#   TV_TRST      pulse the testbench's active-low TRST pin with TMS high,
#                then go to Run-Test/Idle. OpenOCD's view of it is a
#                Test-Logic-Reset (pathmove), which is what TRST does to
#                Spike's TAP as far as the debugger can see.
# The system clock never changes. TCK gets fast through a small
# TV_TCK half-period (whole ns; 1 is the fastest).
######################################################################

# "fast": TCK half-period 1 ns against the 5 ns clk half-period, so TCK
# runs 5 times faster than clk and a DMI access stays in flight for
# tens of TCK cycles. A dtmcs write, Test-Logic-Reset, TRST or the next
# dmi scan then lands inside the crossing.
proc cdc_fast {} {
    global CDC_SETTLE
    dtm_tck 1
    set CDC_SETTLE 200
}

# Back to the testbench default TCK before the DMI helpers run. First
# wait out the crossing and write dmireset (unchecked; harmless on a
# correct DTM), so that a sticky busy left by a failed check doesn't
# also break the DMI helpers that end the test (which would turn a
# FAIL into a watchdog HANG). Leaves IR = dtmcs.
proc cdc_normal {} {
    global CDC_SETTLE
    dtm_settle
    dtmcs_write [expr {1 << 16}]
    set CDC_SETTLE 50
    dtm_tck 52
    dtm_rti 1
}

# Run-Test/Idle cycles that are enough for any access, reset or clear
# to cross both ways (200 TCK cycles is 40 clk cycles at fast).
# dtm_settle makes every raw scan after it wait that long, until the
# next dtm_rti.
set CDC_SETTLE 50
proc dtm_settle {} {
    global CDC_SETTLE
    dtm_rti $CDC_SETTLE
}

# Scan dtmcs (IR must be dtmcs) and expect its reset value. With
# busyok, a busy dmistat (3) is accepted too: the spec doesn't say when
# a reset becomes visible, and the access that the reset forgot may
# still be draining through the crossing. Returns the scan.
proc dtmcs_expect_reset {{busyok 0}} {
    global WALLY_DTMCS
    set v [dtm_dr 32 0]
    dtm_check 0xffffffff $WALLY_DTMCS
    if {$busyok} { dtm_alt 0xffffffff [expr {$WALLY_DTMCS | 0xc00}] }
    return $v
}

# Scan dmi with nop (IR must be dmi) and expect its reset value
# (address 0, data 0, op 0). A late response that lands after the
# reset shows up here as nonzero data or op.
proc dmi_expect_reset {} {
    dmi_scan 0 0 0
    dtm_check 0x1ffffffffff 0
}

# Collect the result of a read with a nop scan (IR must be dmi):
# address, data, op 0. With alt, also accept that data.
proc dmi_expect_read {addr data {alt ""}} {
    dmi_scan 0 0 0
    dtm_check 0x1ffffffffff [dmi_val $addr $data 0]
    if {$alt ne ""} { dtm_alt 0x1ffffffffff [dmi_val $addr $alt 0] }
}

# A settled round trip (IR must be dmi): write data to addr, read it
# back, collect. Every scan waits out the crossing first, so busy is
# never allowed. Catches stuck busy, lost or phantom requests and
# responses that arrive one access late. Two DMI launches.
proc dmi_roundtrip {addr data} {
    dtm_settle
    dmi_scan $addr $data 2
    dmi_scan $addr 0 1
    dtm_check 0x3 0
    dmi_expect_read $addr $data
    dtm_rti 0
}

# A settled read whose result must be data (or alt) (IR must be dmi).
# One DMI launch.
proc dmi_settled_read {addr data {alt ""}} {
    dtm_settle
    dmi_scan $addr 0 1
    dtm_check 0x3 0
    dmi_expect_read $addr $data $alt
    dtm_rti 0
}

# Pulse TRST. Spike has no TRST pin that OpenOCD can drive here, so
# its side takes Test-Logic-Reset, which is the TAP state TRST forces.
proc dtm_trst {} {
    pathmove RESET IDLE
    echo "TV_TRST"
}
