######################################################################
# WALLY-debug-dtm_dtmcs_idle_enc
# Rule dtm_dtmcs_idle_enc: "idle 0: It is not necessary to enter
#   Run-Test/Idle at all. 1: Enter Run-Test/Idle and leave it
#   immediately. 2: Enter Run-Test/Idle and stay there for 1 cycle
#   before leaving. And so on."
# Wally's dtmcs.idle is 1 (Spike's is 0, so the value is checked
# against Wally's). In that encoding, 1 means Update-DR, Run-Test/Idle,
# Select-DR-Scan: the testbench's "rti 1". Scans spaced exactly that way
# must not return busy, at the default TCK (about 10 clk cycles) and at
# TCK = 4 clk cycles, the fastest TCK the value is meant for.
######################################################################
log_output "${BUILD_DIR}/log/${TEST_NAME}.log"
debug_level 3
init
poll off
source testvectors/lib/rules.tcl
source testvectors/lib/dtm.tcl
tv_rule
set objdump_file "${BUILD_DIR}/${TEST_NAME}.elf.objdump"
dtm_ir $IR_DTMCS
dtm_dr 32 0
dtm_check 0x7000 [expr {$WALLY_IDLE << 12}]
dtm_ir $IR_DMI
foreach tck {52 20} {
    dtm_tck $tck
    dtm_rti $WALLY_IDLE
    dmi_scan $DM_DATA0 0xcafe0001 2
    dmi_scan $DM_DATA0 0 1
    dtm_check 0x3 0
    dmi_scan 0 0 0
    dtm_check 0x1ffffffffff [dmi_val $DM_DATA0 0xcafe0001 0]
}
dtm_tck 52
dtm_rti 1
dtm_restore_dmi
halt_hart
finish_test $objdump_file [expr {3 - $ISA32}]
