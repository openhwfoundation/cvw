######################################################################
# WALLY-debug-dmicdc-inflight
#
# Wally-specific: a core reset shortly after a DMI access is launched
# can isolate the DM side before the access reaches the DM, or before
# its response crosses back. The reset sequence then clears the
# crossing. The access was accepted (its Capture-DR said not-busy), so
# the DTM must still carry it out: dmicdc holds it and replays it when
# the sequence is over, with Busy high until it completes. Reporting
# busy afterwards would not do: a debugger takes busy to mean "this
# scan was ignored, the previous access is still running", and never
# resends that previous access.
#
# Each pass launches a dmstatus read, then pulses the core reset c clk
# cycles later (TCK stopped meanwhile), lets the reset sequence
# finish, and captures with a NOP. c is swept across the window
# between the launch and the response. With TCK stopped, the response
# can't cross back before the reset, so every pass is replayed.
#
# The check is the testbench's dmicdc monitor (debugger.sv, check a):
# it fails the test if a capture reports not-busy while an accepted
# access never completed. The NOP's own value can't tell a replayed
# read from a lost one: the replay reaches a Debug Module that has just
# been reset (dmactive = 0), whose reads may fail and return 0 ("Any
# accesses to the module may fail", dmcontrol.dmactive), the same as
# the data scanned in. So the NOP only has to show op = 0 or op = 3.
# Spike is not reset, so nothing here is compared to it.
######################################################################
log_output "${BUILD_DIR}/log/${TEST_NAME}.log"
debug_level 3
init
poll off
source testvectors/lib/rules.tcl
source testvectors/lib/dtm.tcl
tv_rule
dtm_tck 20
set objdump_file "${BUILD_DIR}/${TEST_NAME}.elf.objdump"
set SZ [expr {3 - $ISA32}]

dmi_wr $DM_DMCONTROL 0x00000001
for {set c 0} {$c <= 12} {incr c} {
    dtm_ir $IR_DMI
    dtm_sysreset_after $c 8
    dmi_scan $DM_DMSTATUS 0 1             ;# read; core reset c clk after launch
    dtm_cdc_wait                          ;# let the reset sequence finish
    dmi_scan 0 0 0
    dtm_check 0x3 0x0                     ;# done (the monitor checks it really was) ...
    dtm_alt 0x3 0x3                       ;# ... or still busy
    dtmcs_write [expr {1 << 16}]          ;# dmireset, in case it was busy
    dtm_restore_dmi
    dmi_wr $DM_DMCONTROL 0x00000001       ;# the core reset cleared dmactive
}

dmi_rd $DM_DMCONTROL
tv_check $DM_DMCONTROL 0xffffffff 0x00000001
halt_hart
finish_test $objdump_file $SZ
