######################################################################
# WALLY-debug-dtm_dtmcs_dmistat_op
# Rule dtm_dtmcs_dmistat_op: "dmistat: Read-only alias of op."
# 1) After a successful dmi read, dmi.op and dtmcs.dmistat read 0.
# 2) After a capture reports busy (dmi_make_sticky), dmistat reads 3,
#    the same as dmi.op. After dmireset both read 0 again.
# 3) Read-only: writing ones to the dmistat bits changes neither
#    dmistat nor dmi.op, whether they read 3 or 0.
######################################################################
log_output "${BUILD_DIR}/log/${TEST_NAME}.log"
debug_level 3
init
poll off
source testvectors/lib/rules.tcl
source testvectors/lib/dtm.tcl
tv_rule
set objdump_file "${BUILD_DIR}/${TEST_NAME}.elf.objdump"
dtm_ir $IR_DMI
dmi_scan $DM_DATA0 0x600df00d 2
dmi_scan $DM_DATA0 0 1
dmi_scan 0 0 0
dtm_check 0x3 0
dtm_ir $IR_DTMCS
dtm_dr 32 0
dtm_check 0xc00 0

dmi_make_sticky $DM_DATA0
dtm_ir $IR_DTMCS
dtm_dr 32 0
dtm_check 0xc00 0xc00
dtm_dr 32 0xc00
dtm_dr 32 0
dtm_check 0xc00 0xc00
dtm_ir $IR_DMI
dmi_scan 0 0 0
dtm_check 0x3 3

dtmcs_write [expr {1 << 16}]
dtm_dr 32 0
dtm_check 0xc00 0
dtm_dr 32 0xc00
dtm_dr 32 0
dtm_check 0xc00 0
dtm_ir $IR_DMI
dmi_scan 0 0 0
dtm_check 0x3 0
dtm_restore_dmi
halt_hart
finish_test $objdump_file [expr {3 - $ISA32}]
