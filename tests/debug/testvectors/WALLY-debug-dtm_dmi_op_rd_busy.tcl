######################################################################
# WALLY-debug-dtm_dmi_op_rd_busy
# Rule dtm_dmi_op_rd_busy: "3 (busy): A DMI operation was
#   attempted while a prior DMI operation was still in progress.
#   The data scanned into dmi in this access will be ignored."
# data0 is written with A. Then, with TCK 5 times faster than clk and
# no Run-Test/Idle, a read of data1 is followed at once by a write of
# B to data0 (dmi_make_sticky). That scan's Capture-DR comes 2 TCK
# after the read's Update-DR, so it must capture busy (op 3), and B
# must be ignored: after dmireset, data0 still reads A.
# Spike answers at once and does write B, so the checks use the spec
# values, and data0 is rewritten on both at the end.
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
dmi_scan $DM_DATA0 0x44444444 2
dmi_scan $DM_DATA1 0x55555555 2
dmi_make_sticky $DM_DATA1 $DM_DATA0 0xbbbbbbbb 2
dtmcs_write [expr {1 << 16}]
dtm_ir $IR_DMI
dmi_scan $DM_DATA0 0 1
dmi_scan 0 0 0
dtm_check 0x1ffffffffff [dmi_val $DM_DATA0 0x44444444 0]
dtm_restore_dmi
dmi_wr $DM_DATA0 0
dtm_restore_dmi
halt_hart
finish_test $objdump_file [expr {3 - $ISA32}]
