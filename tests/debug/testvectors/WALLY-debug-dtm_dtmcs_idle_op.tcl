######################################################################
# WALLY-debug-dtm_dtmcs_idle_op
# Rule dtm_dtmcs_idle_op: "idle: a hint to the debugger of the
#   minimum number of cycles a debugger should spend in
#   Run-Test/Idle after every DMI scan to avoid a busy return code
#   (dmistat of 3)."
# Reads dtmcs.idle (Wally's value; Spike's is 0), then does
# back-to-back dmi writes and reads at the default TCK with exactly
# that many Run-Test/Idle cycles between scans: no capture may return
# busy, the reads must return the written data, and dmistat must read
# 0 at the end.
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
dtm_rti $WALLY_IDLE
dmi_scan $DM_DATA0 0x11112222 2
dmi_scan $DM_DATA1 0x33334444 2
dtm_check 0x3 0
dmi_scan $DM_DATA0 0 1
dtm_check 0x3 0
dmi_scan $DM_DATA1 0 1
dtm_check 0x1ffffffffff [dmi_val $DM_DATA0 0x11112222 0]
dmi_scan 0 0 0
dtm_check 0x1ffffffffff [dmi_val $DM_DATA1 0x33334444 0]
dtm_ir $IR_DTMCS
dtm_dr 32 0
dtm_check 0xc00 0
dtm_rti 1
dtm_restore_dmi
halt_hart
finish_test $objdump_file [expr {3 - $ISA32}]
