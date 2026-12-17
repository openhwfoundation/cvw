######################################################################
# WALLY-debug-dmicdc-lostop
#
# Wally-specific: a core reset that starts during a DMI scan raises
# dmicdc's Busy between Capture-DR and Update-DR. That scan's capture
# said not-busy, so its access was accepted and must be carried out:
# dmicdc holds it and replays it once the reset sequence is over, with
# Busy high until it completes. Flagging it as busy at the next capture
# instead would not help: a debugger takes busy to mean "this scan was
# ignored, the previous access is still running", and would never
# resend the lost one.
# The reset is pulsed at a range of shift bits: too early and the
# reset sequence is over by Update-DR, too late and Busy has not risen
# yet. The long Run-Test/Idle lets the sequence finish before the next
# capture, which is when a dropped access looks like a success.
# The check is the testbench's dmicdc monitor (debugger.sv, check a):
# it fails the test if a capture reports not-busy while an accepted
# access never completed. Core reset can't be done on Spike, so no DMI
# response here is compared to it.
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
dtm_rti 64
for {set k 20} {$k <= 40} {incr k} {
    dtm_ir $IR_DMI
    dtm_sysreset_scan $k 2
    dmi_scan $DM_DMCONTROL 0x00000001 2   ;# write dmactive; reset lands mid-shift
    dmi_scan 0 0 0                        ;# capture its status (monitor check a)
    dtmcs_write [expr {1 << 16}]          ;# dmireset, in case it was still busy
    dtm_cdc_wait
    dtm_restore_dmi
    dmi_wr $DM_DMCONTROL 0x00000001       ;# the core reset cleared dmactive
}
dtm_rti 1

# The DM still works.
dmi_rd $DM_DMCONTROL
tv_check $DM_DMCONTROL 0xffffffff 0x00000001
halt_hart
finish_test $objdump_file $SZ
