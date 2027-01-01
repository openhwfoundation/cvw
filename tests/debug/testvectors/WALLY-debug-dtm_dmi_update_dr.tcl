######################################################################
# WALLY-debug-dtm_dmi_update_dr
# Rule dtm_dmi_update_dr: "In Update-DR, the DTM starts the
#   operation specified in op unless the current status reported
#   in op is sticky."
# 1) No sticky status: a write and a read are each started by their
#    own Update-DR; the read returns the value just written.
# 2) Sticky status: after a capture reports busy (dmi_make_sticky), a
#    write of C to data1 is scanned in while the status is still
#    sticky. Its Update-DR must not start it: after dmireset, data1
#    still holds B.
# Spike has no sticky busy here and does write C, so part 2 uses the
# spec values, and data1 is rewritten on both at the end.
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
dmi_scan $DM_DATA0 0xfeedface 2
dmi_scan $DM_DATA0 0 1
dtm_check 0x3
dmi_scan 0 0 0
dtm_check 0x1ffffffffff

dmi_scan $DM_DATA1 0xbbbb0001 2
dmi_make_sticky $DM_DATA0
dmi_scan $DM_DATA1 0xcccc0002 2
dtm_check 0x3 3
dtmcs_write [expr {1 << 16}]
dtm_ir $IR_DMI
dmi_scan $DM_DATA1 0 1
dmi_scan 0 0 0
dtm_check 0x1ffffffffff [dmi_val $DM_DATA1 0xbbbb0001 0]
dtm_restore_dmi
dmi_wr $DM_DATA1 0
dtm_restore_dmi
halt_hart
finish_test $objdump_file [expr {3 - $ISA32}]
