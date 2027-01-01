######################################################################
# WALLY-debug-dmicdc-tlr-hold
#
# Wally-specific: entering Test-Logic-Reset starts one isolate/clear
# sequence of the DMI clock-domain crossing. Staying in TLR must not
# start another each time one finishes.
#
# The check is the testbench's dmicdc monitor (debugger.sv, check b):
# it fails the test on any sequence started without a new trigger
# (TLR entry or dtmhardreset). A restart can't be seen from TDO any
# more: a TLR sequence is deliberate, so it isn't reported as busy, and
# an access made during one is held and launched afterwards.
#
# Each pass holds TLR for n TCK, then goes straight to dmi (TLR left
# the IR at IDCODE) and reads dmstatus. The NOP after it must return
# op = 0 and dmstatus data: an access right after a long TLR completes.
# n is swept over 26 consecutive values from 50 (one sequence takes
# about 25 TCK at dtm_tck 20), so the exit lands in every part of a
# restarted sequence if there is one.
#
# Spike doesn't care how long TLR lasts; the check uses spec values:
# dmstatus.version = 3 and authenticated = 1, both constant in Wally.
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

# A dmi capture: op in [1:0], data in [33:2]. dmstatus bits 7 and 3:0.
set OK_MASK  [expr {(0x8f << 2) | 0x3}]
set OK_VALUE [expr {(0x83 << 2) | 0x0}]

dmi_wr $DM_DMCONTROL 0x00000001
for {set n 50} {$n < 76} {incr n} {
    dtm_tlr $n
    dtm_rti 0                             ;# reach the read as soon as possible
    dtm_ir $IR_DMI
    dmi_scan $DM_DMSTATUS 0 1             ;# first DMI access after TLR
    dtm_rti 8                             ;# give the read time to finish
    dmi_scan 0 0 0
    dtm_check $OK_MASK $OK_VALUE          ;# the read was done, not refused
    dtmcs_write [expr {1 << 16}]          ;# dmireset, in case it was refused
}
dtm_rti 1

# The DM is still usable (TLR doesn't reset it).
dtm_restore_dmi
dmi_rd $DM_DMCONTROL
tv_check $DM_DMCONTROL 0xffffffff 0x00000001
halt_hart
finish_test $objdump_file $SZ
